// Consulta Source A2S (A2S_INFO + A2S_PLAYER) por UDP. Sin dependencias.
// https://developer.valvesoftware.com/wiki/Server_queries
const dgram = require('dgram');

const A2S_INFO = Buffer.concat([
  Buffer.from([0xff, 0xff, 0xff, 0xff, 0x54]),
  Buffer.from('Source Engine Query\0', 'latin1'),
]);

function request(host, port, buildPacket, expectHeader, timeout = 2500) {
  return new Promise((resolve, reject) => {
    const sock = dgram.createSocket('udp4');
    let done = false;
    let challenges = 0;
    const finish = (err, data) => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      try { sock.close(); } catch (_) { /* ignore */ }
      err ? reject(err) : resolve(data);
    };
    const timer = setTimeout(() => finish(new Error('A2S timeout')), timeout);

    sock.on('error', (e) => finish(e));
    sock.on('message', (msg) => {
      if (msg.length < 5) return;
      // Respuesta en un solo paquete (-1). Multi-paquete (-2) no se espera para info/players de 32 slots.
      if (msg.readInt32LE(0) !== -1) return finish(new Error('Respuesta A2S multipaquete no soportada'));
      const header = msg[4];
      if (header === 0x41) { // S2C_CHALLENGE
        if (++challenges > 4) return finish(new Error("Demasiados challenges A2S"));
        const challenge = msg.subarray(5, 9);
        sock.send(buildPacket(challenge), port, host);
        return;
      }
      if (header === expectHeader) return finish(null, msg.subarray(5));
    });
    sock.send(buildPacket(null), port, host, (err) => { if (err) finish(err); });
  });
}

class Reader {
  constructor(buf) { this.buf = buf; this.o = 0; }
  byte() { return this.buf[this.o++]; }
  short() { const v = this.buf.readInt16LE(this.o); this.o += 2; return v; }
  long() { const v = this.buf.readInt32LE(this.o); this.o += 4; return v; }
  float() { const v = this.buf.readFloatLE(this.o); this.o += 4; return v; }
  string() {
    const end = this.buf.indexOf(0, this.o);
    const s = this.buf.toString('utf8', this.o, end === -1 ? this.buf.length : end);
    this.o = end === -1 ? this.buf.length : end + 1;
    return s;
  }
}

async function queryInfo(host, port) {
  const data = await request(host, port,
    (ch) => (ch ? Buffer.concat([A2S_INFO, ch]) : A2S_INFO), 0x49);
  const r = new Reader(data);
  const info = { protocol: r.byte() };
  info.name = r.string();
  info.map = r.string();
  info.folder = r.string();
  info.game = r.string();
  info.appId = r.short() & 0xffff;
  info.players = r.byte();
  info.maxPlayers = r.byte();
  info.bots = r.byte();
  info.serverType = String.fromCharCode(r.byte());
  info.environment = String.fromCharCode(r.byte());
  info.visibility = r.byte();
  info.vac = r.byte();
  info.version = r.string();
  return info;
}

async function queryPlayers(host, port) {
  const data = await request(host, port, (ch) => Buffer.concat([
    Buffer.from([0xff, 0xff, 0xff, 0xff, 0x55]),
    ch || Buffer.from([0xff, 0xff, 0xff, 0xff]),
  ]), 0x44);
  const r = new Reader(data);
  const count = r.byte();
  const players = [];
  for (let i = 0; i < count; i++) {
    r.byte(); // index
    const name = r.string();
    const score = r.long();
    const duration = r.float();
    if (!name) continue; // jugadores conectando
    players.push({ name, score, duration: Math.round(duration) });
  }
  return players.sort((a, b) => b.score - a.score);
}

module.exports = { queryInfo, queryPlayers };
