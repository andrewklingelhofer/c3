const { test } = require('node:test');
const assert = require('node:assert/strict');
const { spawn, execFileSync } = require('node:child_process');
const { mkdtempSync, rmSync } = require('node:fs');
const { tmpdir } = require('node:os');
const { join } = require('node:path');
const { createInterface } = require('node:readline');
const { parseInvite, route, newIdentity, handshake } = require('../protocol');
const { streams } = require('../streams.mjs');
const { shortcutCharacter, macInput } = require('../keys.mjs');

test('quality presets stay inside the v3 host limits', () => {
  for (const { request: r } of Object.values(streams)) {
    assert.ok(r.maxLongEdge >= 320 && r.maxLongEdge <= 2560);
    assert.ok(r.maxFramesPerSecond >= 1 && r.maxFramesPerSecond <= 60);
    assert.ok(r.window >= 1 && r.window <= 12);
    assert.ok(r.jpegQuality >= 0 && r.jpegQuality <= 1);
    if (r.codec === 'h264') assert.ok(r.bitrateKbps >= 1 && r.bitrateKbps <= 12000);
  }
  assert.equal(streams.maximum.request.adaptive, false);
  assert.equal(streams.maximum.request.bitrateKbps, 12000);
  assert.equal(streams.jpeg.request.codec, 'jpeg');
});

const key = 'A'.repeat(43);
const link = 'c3direct://pair?v=3&id=mac&n=Test+Mac&k=' + key + '&i=once&t=' + key + '&p=7420&a=10.0.0.1';

test('a shortcut with Shift sends the key, not the symbol it types', () => {
  const character = (key, code, shiftKey = true) => shortcutCharacter({ key, code, shiftKey });
  assert.equal(character('!', 'Digit1'), '1');
  assert.equal(character(')', 'Digit0'), '0');
  assert.equal(character('{', 'BracketLeft'), '[');
  assert.equal(character('_', 'Minus'), '-');
  assert.equal(character('A', 'KeyA'), 'a');
  assert.equal(character('1', 'Digit1', false), '1');
  // Letters follow the keyboard layout, not the key position.
  assert.equal(character('A', 'KeyQ'), 'a');
});

test('exact v3 fields, private addresses and fixed port only', () => {
  assert.equal(parseInvite(link).host.name, 'Test+Mac');
  for (const ip of ['127.0.0.1', '10.1.2.03', '172.32.0.0', '100.128.0.1', '192.169.1.1',
    '1.1.1.1', '::1', 'localhost', '10.0.0.1@evil', '10.0.0.1,', '10.0.0.1,'.repeat(16) + '10.0.0.1']) {
    assert.throws(() => parseInvite(link.replace('10.0.0.1', ip)));
  }
  for (const bad of [link + '&k=x', link + '&v=3', link.replace('7420', '80'), link.replace('v=3', 'v=2'),
    link.replace('pair?', 'pair/path?'), link.replace(key, 'bad')]) assert.throws(() => parseInvite(bad));
  assert.equal(route('100.64.0.1'), 'Tailscale');
  assert.equal(route('172.31.1.1'), 'LAN');
});

test('a foreign challenge cannot establish a session', () => {
  const host = { id: 'mac', key: newIdentity().key.x };
  const pending = handshake(newIdentity(), 'Windows', host);
  const challenge = { hostId: 'mac', nonce: key, proof: key };
  assert.throws(() => pending.answer(challenge), /Invalid host proof/);
  assert.throws(() => pending.answer({ ...challenge, hostId: 'other' }), /Invalid host proof/);
});

test('pair and reconnect with the real Swift host, exchange encrypted frames and input', {
  skip: process.platform !== 'darwin', timeout: 90000,
}, async t => {
  const dir = mkdtempSync(join(tmpdir(), 'c3-host-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const core = join(__dirname, '../../../Packages/OtoniKit/Sources/OtoniCore');
  const exe = join(dir, 'host');
  execFileSync('swiftc', ['-parse-as-library', '-module-cache-path', join(dir, 'cache'),
    ...['Constants', 'PairingInvite', 'Crypto', 'Handshake', 'Messages'].map(name => join(core, name + '.swift')),
    join(__dirname, 'Host.swift'), '-o', exe]);
  const proc = spawn(exe, [], { stdio: ['pipe', 'pipe', 'inherit'] });
  t.after(() => proc.kill());
  const lines = createInterface({ input: proc.stdout })[Symbol.asyncIterator]();
  const read = async () => JSON.parse((await lines.next()).value);
  const send = message => proc.stdin.write(JSON.stringify(message) + '\n');
  const { host, pairing } = parseInvite((await lines.next()).value);
  assert.equal(host.name, 'Test + Mac');
  const identity = newIdentity();
  for (const invite of [pairing, undefined]) {
    const pending = handshake(identity, 'Windows', host, invite);
    assert.equal(!!pending.hello.hello._0.pairing, !!invite);
    send(pending.hello);
    const { auth, channel } = pending.answer((await read()).challenge._0);
    send(auth);
    const first = await read();
    assert.equal(channel.open(first).hostInfo._0.hostName, host.name);
    assert.throws(() => channel.open(first), /sequence/);
    for (const preset of ['sharp', 'balanced', 'maximum', 'jpeg']) {
      send(channel.seal({ startGlance: { _0: streams[preset].request } }));
    }
    const frame = await read();
    const changed = structuredClone(frame);
    changed.sealed._0.seq++;
    assert.throws(() => channel.open(changed));
    assert.equal(channel.open(frame).frame._0.jpeg, 'AQID');
    send(channel.seal({ frameAck: {} }));
    send(channel.seal({ input: { _0: { pointerButton: { button: 'left', down: true, x: 0.3, y: 0.6 } } } }));
    for (const e of [{ key: 'c', ctrlKey: true }, { key: 'Tab', metaKey: true, shiftKey: true },
      { key: 'F4', altKey: true }, { key: 'F11' }]) {
      send(channel.seal({ input: { _0: macInput(e) } }));
    }
    send(channel.seal({ input: { _0: { text: { _0: 'é', submit: false } } } }));
    send(channel.seal({ bye: {} }));
    assert.equal(channel.open(await read()).bye.reason, 'OK');
  }
});
