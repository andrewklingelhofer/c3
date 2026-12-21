// OtoniCore v3. Swift encodes an unlabeled associated value under "_0".
const {
  createHmac, createPrivateKey, createPublicKey,
  diffieHellman, generateKeyPairSync, hkdfSync, randomBytes, randomUUID, timingSafeEqual,
} = require('node:crypto');
// Electron's BoringSSL does not expose this cipher through node:crypto.
const { chacha20poly1305 } = require('@noble/ciphers/chacha.js');
const { isIPv4 } = require('node:net');

function route(address) {
  if (!isIPv4(address)) return null;
  const [a, b] = address.split('.').map(Number);
  if (a === 10 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168)) return 'LAN';
  if (a === 100 && b >= 64 && b <= 127) return 'Tailscale';
  return null;
}

function parseInvite(link) {
  const invalid = new Error('Use a fresh pairing code from C3 Direct on your Mac.');
  if (typeof link !== 'string' || link.length > 8192 || !/^c3direct:\/\/pair\?[^#\s]+$/.test(link)) throw invalid;
  // URLComponents leaves literal + signs intact in the Mac name.
  const params = new URLSearchParams(link.slice(link.indexOf('?') + 1).replaceAll('+', '%2B'));
  const { v, id, n, k, i, t, p, a } = Object.fromEntries(params);
  const validKey = value => /^[A-Za-z0-9_-]{43}$/.test(value) &&
    Buffer.from(value, 'base64url').toString('base64url') === value;
  const addresses = a?.split(',');
  if (params.size !== 8 || v !== '3' || !id || n === undefined || !i ||
      !validKey(k) || !validKey(t) || p !== '7420' || !addresses ||
      addresses.length > 16 || !addresses.every(route)) throw invalid;
  return {
    host: { id, name: n, key: k, addresses: [...new Set(addresses)] },
    pairing: { inviteId: i, token: Buffer.from(t, 'base64url') },
  };
}

function newIdentity() {
  const { privateKey } = generateKeyPairSync('x25519');
  return { id: randomUUID(), key: privateKey.export({ format: 'jwk' }) };
}

function mac(key, ...parts) {
  const h = createHmac('sha256', key);
  for (const part of parts) h.update(part);
  return h.digest();
}

function handshake(identity, deviceName, host, pairing) {
  const clientNonce = randomBytes(32);
  const hello = {
    protocolVersion: 3, deviceId: identity.id, deviceName, nonce: clientNonce.toString('base64'),
  };
  if (pairing) {
    const pub = Buffer.from(identity.key.x, 'base64url');
    hello.pairing = {
      inviteId: pairing.inviteId,
      clientPublicKey: pub.toString('base64'),
      proof: mac(pairing.token, pub, identity.id).toString('base64'),
    };
  }
  return {
    hello: { hello: { _0: hello } },
    answer(challenge) {
      const peer = createPublicKey({
        format: 'jwk', key: { kty: 'OKP', crv: 'X25519', x: host.key },
      });
      const shared = diffieHellman({
        privateKey: createPrivateKey({ format: 'jwk', key: identity.key }), publicKey: peer,
      });
      const key = hkdfSync('sha256', shared, 'otoni-v1-longterm', host.id + '|' + identity.id, 32);
      const nonce = Buffer.from(challenge.nonce, 'base64');
      const proof = Buffer.from(challenge.proof, 'base64');
      const nonces = Buffer.concat([clientNonce, nonce]);
      if (challenge.hostId !== host.id || nonce.length !== 32 || proof.length !== 32 ||
          !timingSafeEqual(proof, mac(key, 'host', nonces))) throw new Error('Invalid host proof');
      return {
        auth: { auth: { _0: { proof: mac(key, 'client', nonces).toString('base64') } } },
        channel: secureChannel(hkdfSync('sha256', key, nonces, 'otoni-v1-session', 32)),
      };
    },
  };
}

function aad(role, seq) {
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(seq));
  return Buffer.concat([Buffer.from(role), counter]);
}

function secureChannel(material) {
  const key = Buffer.from(material);
  let sent = 0;
  let received = 0;
  return {
    seal(message) {
      const seq = ++sent;
      const nonce = randomBytes(12);
      const cipher = chacha20poly1305(key, nonce, aad('client', seq));
      const box = Buffer.concat([nonce, cipher.encrypt(Buffer.from(JSON.stringify(message)))]);
      return { sealed: { _0: { seq, box: box.toString('base64') } } };
    },
    open(wire) {
      const { seq, box } = wire.sealed._0;
      if (!Number.isSafeInteger(seq) || seq <= received) throw new Error('Invalid sequence');
      const data = Buffer.from(box, 'base64');
      if (data.length < 28) throw new Error('Invalid packet');
      const cipher = chacha20poly1305(key, data.subarray(0, 12), aad('host', seq));
      const plain = Buffer.from(cipher.decrypt(data.subarray(12)));
      received = seq;
      return JSON.parse(plain.toString());
    },
  };
}

module.exports = { route, parseInvite, newIdentity, handshake };
