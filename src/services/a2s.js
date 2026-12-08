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
    const parts = new Map(); // respuestas en varios paquetes: id -> { total, chunks[] }
    const finish = (err, data) => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      try { sock.close(); } catch (_) { /* ignore */ }
      err ? reject(err) : resolve(data);
    };
    const timer = setTimeout(() => finish(new Error('A2S timeout')), timeout);

    const handle = (msg) => {
      const header = msg[4];
      if (header === 0x41) { // S2C_CHALLENGE
        if (++challenges > 4) return finish(new Error('Demasiados challenges A2S'));
        sock.send(buildPacket(msg.subarray(5, 9)), port, host);
        return;
      }
      if (header === expectHeader) finish(null, msg.subarray(5));
    };

    sock.on('error', (e) => finish(e));
    sock.on('message', (msg) => {
      if (msg.length < 5) return;
      const kind = msg.readInt32LE(0);
      if (kind === -1) return handle(msg);
      if (kind === -2 && msg.length >= 12) {
        // Source multipaquete: id(4) total(1) número(1) tamaño(2) y después el fragmento
        const id = msg.readInt32LE(4);
        if (id & 0x80000000) return finish(new Error('Respuesta A2S comprimida no soportada'));
        const total = msg[8];
        const num = msg[9];
        const entry = parts.get(id) || { total, chunks: new Array(total) };
        entry.chunks[num] = msg.subarray(12);
        parts.set(id, entry);
        if (entry.chunks.filter(Boolean).length === entry.total) {
          parts.delete(id);
          handle(Buffer.concat(entry.chunks));
        }
      }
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

async function queryInfo(host, port, timeout) {
  const data = await request(host, port,
    (ch) => (ch ? Buffer.concat([A2S_INFO, ch]) : A2S_INFO), 0x49, timeout);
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

async function queryPlayers(host, port, timeout) {
  const data = await request(host, port, (ch) => Buffer.concat([
    Buffer.from([0xff, 0xff, 0xff, 0xff, 0x55]),
    ch || Buffer.from([0xff, 0xff, 0xff, 0xff]),
  ]), 0x44, timeout);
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
