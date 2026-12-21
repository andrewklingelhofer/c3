const WebSocket = require('ws');
const { handshake, route } = require('./protocol');

const rejection = {
  unpaired: 'This PC is no longer paired or was denied. Use a new code on the Mac.',
  inviteExpired: 'Pairing code expired. Show a new code on the Mac.',
  versionMismatch: 'Use C3 Direct v3 on both devices.',
  rateLimited: 'Too many attempts. Wait five minutes and try again.',
};

// Race the numeric addresses, but send the single-use hello on only one socket.
class Connection {
  constructor(notify) {
    this.notify = notify;
    this.candidates = new Set();
  }

  connect({ host, pairing }, identity, name, tailscaleOnly) {
    const addresses = host.addresses.filter(ip => route(ip) && (!tailscaleOnly || route(ip) === 'Tailscale'));
    if (!addresses.length) return this.close('No matching address. Check Tailscale and pair again.');
    this.notify('status', 'Connecting to ' + host.name + '…');
    for (const ip of addresses) {
      const socket = new WebSocket('ws://' + ip + ':7420/', {
        handshakeTimeout: 6500, maxPayload: 8 << 20, perMessageDeflate: false, followRedirects: false,
      });
      this.candidates.add(socket);
      socket.on('error', () => socket.terminate());
      socket.on('close', () => {
        if (this.socket === socket) this.close('Connection lost. Check that C3 is running on the Mac.');
        else if (this.candidates.delete(socket) && !this.candidates.size) {
          this.close('Could not reach the Mac. Check Wi-Fi or Tailscale and TCP port 7420.');
        }
      });
      socket.once('open', () => {
        if (!this.candidates.has(socket)) return socket.terminate();
        this.socket = socket;
        this.route = route(ip);
        this.cancelCandidates();
        this.pending = handshake(identity, name, host, pairing);
        this.notify('status', pairing ? 'Approve “' + name + '” on the Mac.' : 'Verifying Mac…');
        this.deadline = setTimeout(() => this.close('Connection timed out. Try again.'), pairing ? 125000 : 10000);
        socket.on('message', (data, binary) => {
          if (socket !== this.socket) return;
          try {
            if (binary) throw new Error();
            this.receive(JSON.parse(data));
          } catch {
            this.close('Could not verify the Mac or its messages. Check the pairing code.');
          }
        });
        socket.send(JSON.stringify(this.pending.hello));
      });
    }
  }

  cancelCandidates() {
    for (const other of this.candidates) if (other !== this.socket) other.terminate();
    this.candidates.clear();
  }

  receive(wire) {
    if (this.pending) {
      const refused = wire.rejected?._0;
      if (refused) return this.close(rejection[refused.reason] || 'Pairing refused by the Mac.');
      const { auth, channel } = this.pending.answer(wire.challenge._0);
      this.pending = null;
      this.channel = channel;
      this.socket.send(JSON.stringify(auth));
      return;
    }
    const message = this.channel.open(wire);
    if (message.bye) return this.close(message.bye.reason || 'The Mac disconnected.');
    if (!this.ready) {
      const info = message.hostInfo._0;
      if (!Array.isArray(info.displays) || !info.permissions) throw new Error();
      this.ready = true;
      clearTimeout(this.deadline);
      this.lastPong = Date.now();
      this.heartbeat = setInterval(() => {
        if (Date.now() - this.lastPong > 20000) return this.close('The Mac stopped responding.');
        this.send({ input: { _0: { ping: { sentAt: Date.now() } } } });
      }, 4000);
      this.notify('connected', { info, route: this.route });
    } else if (message.hostEvent?._0.pong?.sentAt > 0) {
      this.lastPong = Date.now();
    } else {
      this.notify('message', message);
    }
  }

  send(message) {
    if (this.ready && this.socket.readyState === WebSocket.OPEN) {
      this.socket.send(JSON.stringify(this.channel.seal(message)));
    }
  }

  close(reason = '') {
    clearTimeout(this.deadline);
    clearInterval(this.heartbeat);
    this.cancelCandidates();
    if (this.socket) {
      this.send({ bye: {} });
      this.socket.close();
      this.socket = null;
    }
    this.ready = false;
    this.pending = this.channel = null;
    this.notify('closed', reason);
  }
}

module.exports = { Connection };
