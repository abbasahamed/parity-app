// Protocol tests against a running Mac test instance (see tests/run.sh). MODE=code | qr.
import crypto from 'node:crypto';
import fs from 'node:fs';
import { execSync } from 'node:child_process';

const sleep = ms => new Promise(r => setTimeout(r, ms));
const results = [];
const check = (name, ok) => { results.push([name, ok]); console.log((ok ? 'PASS ' : 'FAIL ') + name); };
const hkdf = (ikm, salt, info) => Buffer.from(crypto.hkdfSync('sha256', ikm, salt, info, 32));
const hmac = (key, ...parts) => { const h = crypto.createHmac('sha256', key); parts.forEach(p => h.update(p)); return h.digest(); };
const b64 = b => Buffer.from(b).toString('base64');

class Session {
  constructor(secret, salt) { this.sk = hkdf(secret, salt, 'pb2 p2m'); this.rk = hkdf(secret, salt, 'pb2 m2p'); this.sc = 0n; this.rc = 0n; }
  nonce(c) { const n = Buffer.alloc(12); n.writeBigUInt64BE(c); return n; }
  seal(type, payload, ctr) {
    const n = this.nonce(ctr ?? this.sc++);
    const c = crypto.createCipheriv('aes-256-gcm', this.sk, n);
    const ct = Buffer.concat([c.update(Buffer.concat([Buffer.from([type]), payload])), c.final()]);
    return Buffer.concat([n, ct, c.getAuthTag()]);
  }
  open(frame) {
    const n = frame.subarray(0, 12);
    if (!n.equals(this.nonce(this.rc))) return null;
    try {
      const d = crypto.createDecipheriv('aes-256-gcm', this.rk, n);
      d.setAuthTag(frame.subarray(frame.length - 16));
      const p = Buffer.concat([d.update(frame.subarray(12, frame.length - 16)), d.final()]);
      this.rc++; return { type: p[0], payload: p.subarray(1) };
    } catch { return null; }
  }
}

function connect() {
  return new Promise((res, rej) => {
    const ws = new WebSocket(`ws://127.0.0.1:${process.env.PORT || 8788}/`); ws.binaryType = 'arraybuffer';
    ws.plain = []; ws.msgs = []; ws.bins = []; ws.closed = false; ws.sess = null;
    ws.onmessage = e => {
      if (typeof e.data === 'string') return ws.plain.push(JSON.parse(e.data));
      if (!ws.sess) return;
      const f = ws.sess.open(Buffer.from(e.data));
      if (!f) return;
      f.type === 0 ? ws.msgs.push(JSON.parse(f.payload.toString())) : ws.bins.push(f.payload);
    };
    ws.onclose = () => { ws.closed = true; };
    ws.onopen = () => res(ws); ws.onerror = e => rej(e);
    ws.sendJson = o => ws.send(ws.sess.seal(0, Buffer.from(JSON.stringify(o))));
  });
}
const waitFor = async (fn, ms = 4000) => { const t = Date.now(); while (Date.now() - t < ms) { const v = fn(); if (v) return v; await sleep(50); } return null; };

async function pair(code, id = 'test-phone', via = 'code') {
  const ws = await connect();
  const ecdh = crypto.createECDH('prime256v1'); ecdh.generateKeys();
  const pubP = ecdh.getPublicKey();
  ws.send(JSON.stringify({ t: 'pair1', id, name: 'Test Phone', pub: b64(pubP), via }));
  const p2 = await waitFor(() => ws.plain.find(x => x.t === 'pair2'));
  if (!p2) return { ws, ok: false };
  const pubM = Buffer.from(p2.pub, 'base64');
  const secret = hkdf(ecdh.computeSecret(pubM), Buffer.from(code), 'pb2 secret');
  ws.send(JSON.stringify({ t: 'pair3', proof: b64(hmac(secret, 'p', pubP, pubM)) }));
  const p4 = await waitFor(() => ws.plain.find(x => x.t === 'pair4'));
  if (!p4) return { ws, ok: false };
  const macProofOk = Buffer.from(p4.proof, 'base64').equals(hmac(secret, 'm', pubM, pubP));
  ws.sess = new Session(secret, Buffer.concat([pubP, pubM]));
  return { ws, ok: macProofOk, secret };
}

async function hello(secret, id = 'test-phone') {
  const ws = await connect();
  const np = crypto.randomBytes(16);
  ws.send(JSON.stringify({ t: 'hello', id, name: 'Test Phone', np: b64(np) }));
  const h2 = await waitFor(() => ws.plain.find(x => x.t === 'hello2' || x.t === 'error'));
  if (!h2 || h2.t === 'error') return { ws, ok: false };
  const nm = Buffer.from(h2.nm, 'base64');
  const ok = Buffer.from(h2.proof, 'base64').equals(hmac(secret, 'm', np, nm));
  ws.sess = new Session(secret, Buffer.concat([np, nm]));
  if (ok) ws.sendJson({ t: 'ready' });
  return { ws, ok };
}


const MODE = process.env.MODE || 'code';
let clipBackup = null;
try { clipBackup = execSync('pbpaste'); } catch {}
const restoreClip = () => { if (clipBackup !== null) try { execSync('pbcopy', { input: clipBackup }); } catch {} };
const finish = () => { restoreClip(); console.log(`\n${results.filter(r => r[1]).length}/${results.length} passed (${MODE})`); process.exit(results.every(r => r[1]) ? 0 : 1); };

if (MODE === 'qr') {
  const TOKEN = process.env.TOKEN;
  // 1. a wrong or stale QR secret is rejected with a clear message
  let r = await pair('ffffffffffffffffffffffffffffffff', 'qr-bad', 'qr');
  const err = await waitFor(() => r.ws.plain.find(x => x.t === 'error'));
  check('wrong QR secret rejected with a QR-specific message', !r.ok && !!err && /QR/.test(err.msg));
  // 2. QR pairing with the real secret
  r = await pair(TOKEN, 'qr-phone', 'qr');
  check('QR pairing (128-bit secret, mutual proof)', r.ok);
  const secret = r.secret;
  // 3. the QR is single use
  const again = await pair(TOKEN, 'qr-phone-2', 'qr');
  check('QR secret rotates after a successful pairing', !again.ok);
  // 4. the 6-digit code cannot be used on the QR path and vice versa
  const mix = await pair(process.env.CODE || '424242', 'qr-mix', 'qr');
  check('6-digit code is not accepted as a QR secret', !mix.ok);
  // 5. reconnect + ping/pong
  const h = await hello(secret, 'qr-phone');
  check('reconnect after QR pairing', h.ok);
  await sleep(300);
  h.ws.sendJson({ t: 'ping' });
  check('Mac answers ping with pong', !!(await waitFor(() => h.ws.msgs.find(x => x.t === 'pong'), 3000)));
  // 6. the Mac pings the phone on its own (connection health check every 15 s)
  check('Mac sends heartbeat pings', !!(await waitFor(() => h.ws.msgs.find(x => x.t === 'ping'), 20000)));
  finish();
}

// ---- MODE=code ----
// 1. wrong code
let r = await pair('000000');
check('wrong pairing code rejected', !r.ok && !!(await waitFor(() => r.ws.plain.find(x => x.t === 'error'))));

// 2. correct pairing + mutual proof
r = await pair('424242');
check('pairing with correct code (mutual proof)', r.ok);
const secret = r.secret; let a = r.ws;

// 3. code rotates
r = await pair('424242', 'evil');
check('code rotates after pairing', !r.ok);

// 4. encrypted traffic phone -> Mac
const marker = 'v2-phone-' + Date.now();
a.sendJson({ t: 'clip', text: marker });
a.sendJson({ t: 'battery', level: 61, charging: false });
await sleep(1200);
check('encrypted clip phone->Mac', execSync('pbpaste').toString() === marker);

// 5. file transfer through encrypted chunks
const payload = Buffer.alloc(700_000); for (let i = 0; i < payload.length; i++) payload[i] = (i * 13) & 255;
a.sendJson({ t: 'file_start', idx: 7, name: '../../v2 test.bin', size: payload.length });
for (let off = 0; off < payload.length; off += 262144)
  a.send(a.sess.seal(1, Buffer.concat([Buffer.from([0, 0, 0, 7]), payload.subarray(off, off + 262144)])));
a.sendJson({ t: 'file_end', idx: 7 });
await sleep(1000);
const dest = process.env.HOME + '/Downloads/Parity/v2 test.bin';
const got = fs.existsSync(dest) ? fs.readFileSync(dest) : null;
check('encrypted file intact, path traversal stripped', !!got && got.equals(payload));
if (got) fs.unlinkSync(dest);

// 6. reconnect via hello (no code needed)
const h = await hello(secret);
check('reconnect with stored secret (mutual proof)', h.ok);
await sleep(300);

// 7. Mac -> phone encrypted clipboard
const m2 = 'v2-mac-' + Date.now();
execSync('pbcopy', { input: m2 });
check('encrypted clip Mac->phone', !!(await waitFor(() => h.ws.msgs.find(x => x.t === 'clip' && x.text === m2), 3000)));

// 8. wrong secret cannot reconnect
const bad = await hello(crypto.randomBytes(32));
check('wrong secret rejected', !bad.ok || (await waitFor(() => bad.ws.closed, 3000)));

// 9. tampered frame closes connection
const t = await hello(secret); await sleep(300);
const f = t.ws.sess.seal(0, Buffer.from('{"t":"clip","text":"x"}')); f[20] ^= 1;
t.ws.send(f);
check('tampered frame kills connection', !!(await waitFor(() => t.ws.closed, 3000)));

// 10. replayed frame rejected
const rp = await hello(secret); await sleep(300);
const frame = rp.ws.sess.seal(0, Buffer.from('{"t":"battery","level":5}'));
rp.ws.send(frame); await sleep(300); rp.ws.send(frame);
check('replayed frame kills connection', !!(await waitFor(() => rp.ws.closed, 3000)));

// 11. plaintext after auth is refused
const pl = await hello(secret); await sleep(300);
pl.ws.send(JSON.stringify({ t: 'clip', text: 'plain' }));
check('plaintext after handshake refused', !!(await waitFor(() => pl.ws.closed, 3000)));

// 12. flood of unauthenticated connections: extras are refused, the server stays usable
const flood = []; let refused = 0;
await Promise.all(Array.from({ length: 14 }, () => connect().then(w => flood.push(w), () => { refused++; })));
await sleep(600);
check('half-open connection flood is capped', refused + flood.filter(w => w.closed).length >= 6);
flood.forEach(w => w.close()); await sleep(500);

// 13. oversized plaintext handshake frame is refused
const big = await connect(); big.send(JSON.stringify({ t: 'hello', id: 'x'.repeat(8000) }));
check('oversized handshake frame refused', !!(await waitFor(() => big.closed, 3000)));

// 14. a second pair1 on the same socket is ignored (no state confusion)
const dbl = await connect();
const k = crypto.createECDH('prime256v1'); k.generateKeys();
dbl.send(JSON.stringify({ t: 'pair1', id: 'dbl', name: 'x', pub: k.getPublicKey().toString('base64'), via: 'code' }));
await waitFor(() => dbl.plain.find(x => x.t === 'pair2'));
dbl.send(JSON.stringify({ t: 'pair1', id: 'dbl2', name: 'y', pub: k.getPublicKey().toString('base64'), via: 'code' }));
await sleep(500);
check('repeated pair1 gets one pair2 only', dbl.plain.filter(x => x.t === 'pair2').length === 1);
dbl.close();

finish();
