// End-to-end test: starts `wrangler dev --local`, then plays a Mac and several phones against it.
// Run with `pnpm test` (node --test). Uses only Node built-ins plus the `ws` client.

import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { createHash, generateKeyPairSync, sign } from "node:crypto";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import WebSocket from "ws";

const SERVER_DIR = join(dirname(fileURLToPath(import.meta.url)), "..");
const PORT = 8700 + Math.floor(Math.random() * 200);
const HTTP = `http://127.0.0.1:${PORT}`;
const WS = `ws://127.0.0.1:${PORT}`;
const MiB = 1024 * 1024;
const ROOM_TTL_MS = 3000;

// ---------------------------------------------------------------------------------------------
// Crypto helpers: what the Swift side has to do, in Node.

const b64url = (buf) => Buffer.from(buf).toString("base64url");

function base32Lower(bytes) {
  const alphabet = "abcdefghijklmnopqrstuvwxyz234567";
  let bits = "";
  for (const b of bytes) bits += b.toString(2).padStart(8, "0");
  let out = "";
  for (let i = 0; i < bits.length; i += 5) out += alphabet[parseInt(bits.slice(i, i + 5).padEnd(5, "0"), 2)];
  return out;
}

function makeHostKey() {
  const { publicKey, privateKey } = generateKeyPairSync("ed25519");
  const pk = publicKey.export({ format: "der", type: "spki" }).subarray(-32); // raw 32-byte key
  const hostId = base32Lower(createHash("sha256").update(pk).digest()).slice(0, 26);
  return { pk, privateKey, hostId };
}

/** /v1/host query: pk, ts, sig over "otoni-relay-host|<hostId>|<ts>" ("otoni-relay-turn|…" for TURN). */
function hostQuery(key, { hostId = key.hostId, ts = Date.now(), signer = key, purpose = "host" } = {}) {
  const sig = sign(null, Buffer.from(`otoni-relay-${purpose}|${hostId}|${ts}`), signer.privateKey);
  return `pk=${b64url(key.pk)}&ts=${ts}&sig=${b64url(sig)}`;
}
const turnQuery = (key, opts) => hostQuery(key, { ...opts, purpose: "turn" });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/** ticket = b64url(JSON{hostId,deviceId,exp}) + "." + b64url(sig over the b64url string). */
function mintTicket(key, { hostId = key.hostId, deviceId = "phone-1", exp = Date.now() + 30 * 86400_000 } = {}) {
  const payload = b64url(JSON.stringify({ hostId, deviceId, exp }));
  return `${payload}.${b64url(sign(null, Buffer.from(payload), key.privateKey))}`;
}

// ---------------------------------------------------------------------------------------------
// WebSocket helpers.

/** Opens a socket; resolves {ws} on success or {status, body} if the upgrade is refused. */
function open(target) {
  const { url, headers } = typeof target === "string" ? { url: target } : target;
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(url, { headers });
    const inbox = [];
    const waiters = [];
    ws.on("message", (data, isBinary) => {
      const msg = isBinary ? data : data.toString();
      const i = waiters.findIndex((w) => w.pred(msg));
      if (i >= 0) waiters.splice(i, 1)[0].resolve(msg);
      else inbox.push(msg);
    });
    ws.closed = new Promise((r) => ws.on("close", (code, reason) => r({ code, reason: reason.toString() })));
    /** Next message matching pred (JSON-parsed if parse=true). */
    ws.next = (pred = () => true, ms = 5000) => {
      const i = inbox.findIndex(pred);
      if (i >= 0) return Promise.resolve(inbox.splice(i, 1)[0]);
      return new Promise((res, rej) => {
        const w = { pred, resolve: (m) => (clearTimeout(t), res(m)) };
        const t = setTimeout(() => {
          waiters.splice(waiters.indexOf(w), 1);
          rej(new Error("timed out waiting for message"));
        }, ms);
        waiters.push(w);
      });
    };
    ws.nextJson = async (t, extra = () => true) =>
      JSON.parse(await ws.next((m) => typeof m === "string" && JSON.parse(m).t === t && extra(JSON.parse(m))));
    ws.on("open", () => resolve({ ws }));
    ws.on("unexpected-response", (_req, res) => {
      let body = "";
      res.on("data", (c) => (body += c));
      res.on("end", () => resolve({ status: res.statusCode, body: body ? JSON.parse(body) : null }));
    });
    ws.on("error", (e) => reject(e));
  });
}

async function openOk(url) {
  const r = await open(url);
  assert.ok(r.ws, `expected connection, got ${r.status} ${JSON.stringify(r.body)}`);
  return r.ws;
}

async function expectRejected(url, status, errorPart) {
  const r = await open(url);
  if (r.ws) r.ws.close();
  assert.equal(r.status, status, `expected ${status}, got ${r.status ?? "open"} ${JSON.stringify(r.body)}`);
  if (errorPart) assert.match(r.body.error, new RegExp(errorPart));
}

const hostUrl = (key, opts) => `${WS}/v1/host/${opts?.path ?? key.hostId}?${hostQuery(key, opts)}`;
const phoneRequest = (hostId, ticket) => ({
  url: `${WS}/v1/connect/${hostId}`, headers: { Authorization: `Ticket ${ticket}` },
});

/** Connects a phone and returns it plus the cid the Mac saw in "open". */
async function connectPhone(host, key, deviceId) {
  const phone = await openOk(phoneRequest(key.hostId, mintTicket(key, { deviceId })));
  const opened = await host.nextJson("open", (m) => m.deviceId === deviceId);
  return { phone, cid: opened.cid };
}

// ---------------------------------------------------------------------------------------------
// wrangler dev lifecycle.

let wrangler;
let persistDir;

before(async () => {
  persistDir = mkdtempSync(join(tmpdir(), "otoni-relay-test-"));
  wrangler = spawn(
    join(SERVER_DIR, "node_modules/.bin/wrangler"),
    [
      "dev", "--local", "--ip", "127.0.0.1", "--port", String(PORT), "--persist-to", persistDir, "--show-interactive-dev-session=false",
      // Rooms are deleted 3 s (not 30 days) after their Mac was last seen, so cleanup can be tested.
      "--var", `ROOM_TTL_MS:${ROOM_TTL_MS}`,
    ],
    { cwd: SERVER_DIR, detached: true, stdio: ["ignore", "pipe", "pipe"], env: { ...process.env, WRANGLER_SEND_METRICS: "false" } },
  );
  let log = "";
  wrangler.stdout.on("data", (d) => (log += d));
  wrangler.stderr.on("data", (d) => (log += d));
  const deadline = Date.now() + 60_000;
  while (Date.now() < deadline) {
    try {
      const r = await fetch(`${HTTP}/`);
      if (r.status === 404) return;
    } catch {}
    await new Promise((r) => setTimeout(r, 250));
  }
  throw new Error(`wrangler dev did not start:\n${log}`);
});

after(() => {
  try {
    process.kill(-wrangler.pid, "SIGTERM");
  } catch {}
  rmSync(persistDir, { recursive: true, force: true });
});

// ---------------------------------------------------------------------------------------------
// Tests (run in order; they share one host).

const A = makeHostKey(); // the Mac under test
const B = makeHostKey(); // some other Mac / attacker key
let host;

test("host: unauthenticated or forged connections are rejected", async () => {
  await expectRejected(`${WS}/v1/host/${A.hostId}`, 401);
  await expectRejected(hostUrl(A, { signer: B }), 401, "bad signature");
  await expectRejected(hostUrl(B, { path: A.hostId, hostId: A.hostId }), 401, "does not match hostId");
  await expectRejected(hostUrl(A, { ts: Date.now() - 120_000 }), 401, "timestamp");
  await expectRejected(`${WS}/v1/host/NOT-A-HOST-ID?${hostQuery(A)}`, 404);
  const plain = await fetch(`${HTTP}/v1/host/${A.hostId}?${hostQuery(A)}`);
  assert.equal(plain.status, 426);
});

test("host: connects, ping is auto-answered, replayed URL is rejected", async () => {
  const url = hostUrl(A);
  host = await openOk(url);
  host.send('{"t":"ping"}');
  assert.deepEqual(await host.nextJson("pong"), { t: "pong" });
  await expectRejected(url, 401, "stale timestamp");
});

test("status: requires a valid ticket and reports online", async () => {
  const r0 = await fetch(`${HTTP}/v1/status/${A.hostId}`);
  assert.equal(r0.status, 401);
  const r1 = await fetch(`${HTTP}/v1/status/${A.hostId}`, { headers: { Authorization: `Ticket ${mintTicket(A)}` } });
  assert.equal(r1.status, 200);
  assert.equal(r1.headers.get("cache-control"), "private, no-store");
  assert.deepEqual(await r1.json(), { online: true });
  const r2 = await fetch(`${HTTP}/v1/status/${A.hostId}`, { headers: { Authorization: `Ticket ${mintTicket(B, { hostId: A.hostId })}` } });
  assert.equal(r2.status, 401);
});

test("valid tickets in query strings cannot authorize a phone", async () => {
  const ticket = mintTicket(A);
  await expectRejected(`${WS}/v1/connect/${A.hostId}?ticket=${ticket}`, 401);
  assert.equal((await fetch(`${HTTP}/v1/status/${A.hostId}?ticket=${ticket}`)).status, 401);
});

test("phone: bad tickets are rejected", async () => {
  await expectRejected(`${WS}/v1/connect/${A.hostId}`, 401, "malformed");
  await expectRejected(phoneRequest(A.hostId, "garbage.garbage"), 401);
  // Signed by the wrong key but claiming host A.
  await expectRejected(phoneRequest(A.hostId, mintTicket(B, { hostId: A.hostId })), 401, "bad ticket signature");
  // Valid ticket for host B, used on host A.
  await expectRejected(phoneRequest(A.hostId, mintTicket(B)), 401, "another host");
  await expectRejected(phoneRequest(A.hostId, mintTicket(A, { exp: Date.now() - 1000 })), 401, "expired");
  await expectRejected(phoneRequest(A.hostId, mintTicket(A, { exp: Date.now() + 90 * 86400_000 })), 401, "lifetime");
  // Tampered payload with the original signature.
  const [, sig] = mintTicket(A, { deviceId: "phone-1" }).split(".");
  const forged = `${b64url(JSON.stringify({ hostId: A.hostId, deviceId: "evil", exp: Date.now() + 86400_000 }))}.${sig}`;
  await expectRejected(phoneRequest(A.hostId, forged), 401, "bad ticket signature");
  // Valid ticket for a host that has never connected.
  await expectRejected(phoneRequest(B.hostId, mintTicket(B)), 401, "bad ticket signature");
});

test("framing: open/msg/close in both directions, phones are isolated", async () => {
  const p1 = await connectPhone(host, A, "phone-1");
  const p2 = await connectPhone(host, A, "phone-2");
  assert.notEqual(p1.cid, p2.cid);

  // phone -> Mac
  p1.phone.send('{"hello":"from phone 1"}');
  assert.deepEqual(await host.nextJson("msg"), { t: "msg", cid: p1.cid, d: '{"hello":"from phone 1"}' });

  // Mac -> phone, only the addressed phone gets it
  host.send(JSON.stringify({ t: "msg", cid: p2.cid, d: "for phone 2" }));
  host.send(JSON.stringify({ t: "msg", cid: p1.cid, d: "for phone 1" }));
  assert.equal(await p2.phone.next(), "for phone 2");
  assert.equal(await p1.phone.next(), "for phone 1");

  // A message for an unknown cid makes the relay answer with close.
  host.send(JSON.stringify({ t: "msg", cid: "nope", d: "x" }));
  assert.deepEqual(await host.nextJson("close", (m) => m.cid === "nope"), { t: "close", cid: "nope" });

  // Phone closes -> Mac gets close.
  p1.phone.close(1000);
  assert.deepEqual(await host.nextJson("close", (m) => m.cid === p1.cid), { t: "close", cid: p1.cid });

  // Mac closes -> phone socket closes.
  host.send(JSON.stringify({ t: "close", cid: p2.cid }));
  assert.equal((await p2.phone.closed).code, 1000);
});

test("limits: frames over 1 MiB close the phone, a 1 MiB frame passes", async () => {
  const p = await connectPhone(host, A, "big-sender");
  const exact = "x".repeat(MiB);
  p.phone.send(exact);
  const got = await host.nextJson("msg", (m) => m.cid === p.cid);
  assert.equal(got.d.length, MiB);

  p.phone.send("x".repeat(MiB + 1));
  assert.equal((await p.phone.closed).code, 1009);
  await host.nextJson("close", (m) => m.cid === p.cid);
});

test("limits: binary frames from a phone are refused", async () => {
  const p = await connectPhone(host, A, "binary-sender");
  p.phone.send(Buffer.from([1, 2, 3]));
  assert.equal((await p.phone.closed).code, 1003);
  await host.nextJson("close", (m) => m.cid === p.cid);
});

test("limits: a 5th phone is rejected", async () => {
  const phones = [];
  for (let i = 0; i < 4; i++) phones.push(await connectPhone(host, A, `multi-${i}`));
  await expectRejected(phoneRequest(A.hostId, mintTicket(A, { deviceId: "multi-4" })), 429, "too many phones");
  for (const p of phones) {
    p.phone.close();
    await host.nextJson("close", (m) => m.cid === p.cid);
  }
});

test("revoke: closes the device's sockets and blocks its tickets", async () => {
  const keep = await connectPhone(host, A, "keeper");
  const bad = await connectPhone(host, A, "stolen-phone");
  host.send(JSON.stringify({ t: "revoke", deviceId: "stolen-phone" }));
  assert.equal((await bad.phone.closed).code, 4003);
  await host.nextJson("close", (m) => m.cid === bad.cid);

  await expectRejected(phoneRequest(A.hostId, mintTicket(A, { deviceId: "stolen-phone" })), 403, "revoked");
  const st = await fetch(`${HTTP}/v1/status/${A.hostId}`, {
    headers: { Authorization: `Ticket ${mintTicket(A, { deviceId: "stolen-phone" })}` },
  });
  assert.equal(st.status, 403);

  // Other devices are unaffected.
  keep.phone.send("still here");
  assert.equal((await host.nextJson("msg", (m) => m.cid === keep.cid)).d, "still here");
  keep.phone.close();
  await host.nextJson("close", (m) => m.cid === keep.cid);
});

test("host: a newer connection replaces the old one and its phones", async () => {
  const p = await connectPhone(host, A, "phone-1");
  const newHost = await openOk(hostUrl(A, { ts: Date.now() + 1 }));
  assert.equal((await host.closed).code, 4000);
  assert.equal((await p.phone.closed).code, 4001);
  host = newHost;
  // The new host must not hear about the old session's phones.
  await assert.rejects(host.nextJson("close", () => true, 500));
});

test("host: disconnect closes phones; status and connect then report offline", async () => {
  const p1 = await connectPhone(host, A, "phone-1");
  const p2 = await connectPhone(host, A, "phone-2");
  host.close(1000);
  assert.equal((await p1.phone.closed).code, 4001);
  assert.equal((await p2.phone.closed).code, 4001);

  const st = await fetch(`${HTTP}/v1/status/${A.hostId}`, { headers: { Authorization: `Ticket ${mintTicket(A)}` } });
  assert.deepEqual(await st.json(), { online: false });
  await expectRejected(phoneRequest(A.hostId, mintTicket(A)), 503, "host offline");
});

test("limits: realistic relayed screen + voice traffic is not throttled", async () => {
  const K = makeHostKey();
  const h = await openOk(hostUrl(K));
  const p = await connectPhone(h, K, "streamer");
  const video = "v".repeat(24 * 1024); // ~0.7 MiB/s at 30 fps: above the real ~0.55 MiB/s
  const voice = "a".repeat(3 * 1024); // 40 ms of 16 kHz PCM, base64'd twice
  let gotOnPhone = 0;
  let gotOnHost = 0;
  const countPhone = () => gotOnPhone++;
  p.phone.on("message", countPhone);
  const countHost = (d) => { if (d.toString().includes('"cid"') && d.toString().includes(p.cid)) gotOnHost++; };
  h.on("message", countHost);
  // A keyframe-ish burst first, then 3 s of steady 30 fps video one way and 25 Hz voice + acks the other.
  for (let i = 0; i < 4; i++) h.send(JSON.stringify({ t: "msg", cid: p.cid, d: "k".repeat(MiB - 64) }));
  let sent = 0;
  for (let tick = 0; tick < 30; tick++) {
    for (let i = 0; i < 3; i++) h.send(JSON.stringify({ t: "msg", cid: p.cid, d: video }));
    for (let i = 0; i < 3; i++) p.phone.send('{"ack":1}');
    for (let i = 0; i < 3; i++) p.phone.send(voice);
    sent += 3;
    await sleep(100);
  }
  await sleep(500);
  assert.equal(gotOnPhone, 4 + sent);
  assert.equal(gotOnHost, 2 * sent);
  assert.equal(p.phone.readyState, WebSocket.OPEN);
  assert.equal(h.readyState, WebSocket.OPEN);
  h.close();
  await p.phone.closed;
});

test("limits: a phone over its message rate is closed with 4029", async () => {
  const K = makeHostKey();
  const h = await openOk(hostUrl(K));
  const p = await connectPhone(h, K, "chatty");
  for (let i = 0; i < 8000 && p.phone.readyState === WebSocket.OPEN; i++) p.phone.send("x");
  const closed = await p.phone.closed;
  assert.equal(closed.code, 4029);
  assert.match(closed.reason, /rate limit/);
  await h.nextJson("close", (m) => m.cid === p.cid);
  // The Mac and other phones are unaffected.
  const q = await connectPhone(h, K, "calm");
  q.phone.send("hi");
  assert.equal((await h.nextJson("msg", (m) => m.cid === q.cid)).d, "hi");
  h.close();
  await q.phone.closed;
});

test("limits: a phone over its byte rate is closed with 4029", async () => {
  const K = makeHostKey();
  const h = await openOk(hostUrl(K));
  const p = await connectPhone(h, K, "bulk");
  const frame = "x".repeat(MiB);
  for (let i = 0; i < 80 && p.phone.readyState === WebSocket.OPEN; i++) p.phone.send(frame);
  const closed = await p.phone.closed;
  assert.equal(closed.code, 4029);
  assert.match(closed.reason, /rate limit/);
  await h.nextJson("close", (m) => m.cid === p.cid, 15_000);
  h.close();
});

test("limits: a Mac flooding the relay is closed with 4029, and its phones with it", async () => {
  const K = makeHostKey();
  const h = await openOk(hostUrl(K));
  const p = await connectPhone(h, K, "bystander");
  const junk = JSON.stringify({ t: "msg", cid: "nope", d: "" });
  for (let i = 0; i < 30_000 && h.readyState === WebSocket.OPEN; i++) h.send(junk);
  const closed = await h.closed;
  assert.equal(closed.code, 4029);
  assert.match(closed.reason, /rate limit/);
  assert.equal((await p.phone.closed).code, 4001);
});

test("revoke: the deny list is capped; the oldest entry is evicted first", async () => {
  const K = makeHostKey();
  const h = await openOk(hostUrl(K));
  for (let i = 0; i <= 64; i++) h.send(JSON.stringify({ t: "revoke", deviceId: `rev-${i}` }));
  h.send(JSON.stringify({ t: "revoke", deviceId: "not a device id!" })); // ignored
  h.send('{"t":"ping"}');
  await h.nextJson("pong");
  await sleep(200);
  const status = async (deviceId) =>
    (await fetch(`${HTTP}/v1/status/${K.hostId}`, { headers: { Authorization: `Ticket ${mintTicket(K, { deviceId })}` } })).status;
  assert.equal(await status("rev-0"), 200); // evicted by the 65th revocation
  assert.equal(await status("rev-1"), 403);
  assert.equal(await status("rev-64"), 403);
  h.close();
  await h.closed;
});

test("cleanup: storage of a room whose Mac is gone is deleted after the TTL, never while connected", async () => {
  const C = makeHostKey(); // plain room
  const D = makeHostKey(); // room with a revocation that must outlive the TTL
  const status = async (key, deviceId = "phone-1") => {
    const r = await fetch(`${HTTP}/v1/status/${key.hostId}`, { headers: { Authorization: `Ticket ${mintTicket(key, { deviceId })}` } });
    return { status: r.status, body: await r.json() };
  };
  const c = await openOk(hostUrl(C));
  const d = await openOk(hostUrl(D));
  d.send(JSON.stringify({ t: "revoke", deviceId: "lost-phone" }));

  // Connected for longer than the TTL, with a cleanup alarm firing meanwhile (a ticket check
  // schedules one TTL out): nothing is deleted.
  assert.deepEqual(await status(C), { status: 200, body: { online: true } });
  await sleep(ROOM_TTL_MS + 2000);
  assert.deepEqual(await status(C), { status: 200, body: { online: true } });

  c.close();
  d.close();
  await sleep(ROOM_TTL_MS + 3000);

  // C's key is gone, so its tickets fail like those of a Mac that never connected.
  assert.deepEqual(await status(C), { status: 401, body: { error: "bad ticket signature" } });
  // D still has a live revocation (31 days), so it's kept: key and deny list intact.
  assert.deepEqual(await status(D), { status: 200, body: { online: false } });
  assert.equal((await status(D, "lost-phone")).status, 403);

  // C's Mac comes back and simply registers again.
  const c2 = await openOk(hostUrl(C));
  assert.deepEqual(await status(C), { status: 200, body: { online: true } });
  c2.close();
  await c2.closed;
});

test("turn: auth required; clear error when TURN secrets are missing", async () => {
  assert.equal((await fetch(`${HTTP}/v1/turn`, { method: "POST" })).status, 401);
  assert.equal((await fetch(`${HTTP}/v1/turn`)).status, 405);
  const forged = await fetch(`${HTTP}/v1/turn`, {
    method: "POST",
    headers: { Authorization: `Ticket ${mintTicket(B, { hostId: A.hostId })}` },
  });
  assert.equal(forged.status, 401);

  const T = makeHostKey();
  const tHost = await openOk(hostUrl(T));
  for (const r of [
    await fetch(`${HTTP}/v1/turn`, { method: "POST", headers: { Authorization: `Ticket ${mintTicket(T)}` } }),
    await fetch(`${HTTP}/v1/turn?${turnQuery(T, { ts: Date.now() + 1 })}`, { method: "POST" }),
  ]) {
    assert.equal(r.status, 503);
    assert.equal(r.headers.get("cache-control"), "private, no-store");
    assert.match((await r.json()).error, /TURN not configured/);
  }
  tHost.close();
});

test("turn: host signatures are domain-separated from /v1/host and can't be replayed", async () => {
  const T = makeHostKey();
  const base = Date.now();
  const tHost = await openOk(hostUrl(T, { ts: base }));
  const post = async (q) => {
    const r = await fetch(`${HTTP}/v1/turn?${q}`, { method: "POST" });
    return { status: r.status, error: (await r.json()).error };
  };

  // A /v1/host signature doesn't authorize TURN, and a TURN signature doesn't open a host socket.
  let r = await post(hostQuery(T, { ts: base + 5 }));
  assert.equal(r.status, 401);
  assert.match(r.error, /bad signature/);
  await expectRejected(`${WS}/v1/host/${T.hostId}?${turnQuery(T, { ts: base + 10 })}`, 401, "bad signature");

  // Valid TURN signature passes auth once; the same URL again is a replay.
  const q = turnQuery(T, { ts: base + 20 });
  assert.match((await post(q)).error, /TURN not configured/);
  r = await post(q);
  assert.equal(r.status, 401);
  assert.match(r.error, /stale timestamp/);

  // Not newer than the current host connection: rejected.
  const tHost2 = await openOk(hostUrl(T, { ts: base + 1000 }));
  r = await post(turnQuery(T, { ts: base + 500 }));
  assert.equal(r.status, 401);
  assert.match(r.error, /stale timestamp/);

  // A key whose Mac isn't connected gets nothing (identities are free to mint).
  r = await post(turnQuery(makeHostKey()));
  assert.equal(r.status, 401);
  assert.match(r.error, /host not connected/);
  tHost2.close();
});

test("rate limit: one IP making too many /v1 requests gets 429 (runs last)", async () => {
  let status = 0;
  for (let i = 0; i < 100 && status !== 429; i++) status = (await fetch(`${HTTP}/v1/status/${A.hostId}`)).status;
  assert.equal(status, 429);
});
