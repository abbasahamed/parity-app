// Fake phone (synthetic data only, never real personal data) that answers the Mac's RPC calls with synthetic data (no real personal data involved).
import crypto from 'node:crypto';
import zlib from 'node:zlib';
const hkdf = (ikm, salt, info) => Buffer.from(crypto.hkdfSync('sha256', ikm, salt, info, 32));
const hmac = (key, ...parts) => { const h = crypto.createHmac('sha256', key); parts.forEach(p => h.update(p)); return h.digest(); };
const b64 = b => Buffer.from(b).toString('base64');
class Session {
  constructor(secret, salt) { this.sk = hkdf(secret, salt, 'pb2 p2m'); this.rk = hkdf(secret, salt, 'pb2 m2p'); this.sc = 0n; this.rc = 0n; }
  nonce(c) { const n = Buffer.alloc(12); n.writeBigUInt64BE(c); return n; }
  seal(type, payload) { const n = this.nonce(this.sc++); const c = crypto.createCipheriv('aes-256-gcm', this.sk, n);
    const ct = Buffer.concat([c.update(Buffer.concat([Buffer.from([type]), payload])), c.final()]); return Buffer.concat([n, ct, c.getAuthTag()]); }
  open(f) { const n = f.subarray(0, 12); if (!n.equals(this.nonce(this.rc))) return null;
    try { const d = crypto.createDecipheriv('aes-256-gcm', this.rk, n); d.setAuthTag(f.subarray(f.length - 16));
      const p = Buffer.concat([d.update(f.subarray(12, f.length - 16)), d.final()]); this.rc++; return { type: p[0], payload: p.subarray(1) }; } catch { return null; } }
}
function png(w, h, rgb) { // solid-color gradient PNG
  const raw = Buffer.alloc((w * 3 + 1) * h);
  for (let y = 0; y < h; y++) { raw[y * (w * 3 + 1)] = 0; for (let x = 0; x < w; x++) { const o = y * (w * 3 + 1) + 1 + x * 3;
    raw[o] = Math.min(255, rgb[0] + x); raw[o + 1] = Math.min(255, rgb[1] + y); raw[o + 2] = rgb[2]; } }
  const chunk = (t, d) => { const l = Buffer.alloc(4); l.writeUInt32BE(d.length); const td = Buffer.concat([Buffer.from(t), d]);
    const c = Buffer.alloc(4); c.writeUInt32BE(zlib.crc32(td)); return Buffer.concat([l, td, c]); };
  const ihdr = Buffer.alloc(13); ihdr.writeUInt32BE(w, 0); ihdr.writeUInt32BE(h, 4); ihdr[8] = 8; ihdr[9] = 2;
  return Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', ihdr), chunk('IDAT', zlib.deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]);
}
const now = Date.now(), H = 3600e3, D = 24 * H;
const people = [['Maya Patel', '+15550101'], ['Dad', '+15550102'], ['Jordan Lee', '+15550103'], ['Pizza Palace', '+15550104'], ['Sam Rivera', '+15550105'], ['+15550199', '+15550199']];
const threads = people.map(([n, a], i) => ({ id: String(i + 1), address: a, name: n.startsWith('+') ? '' : n, snippet: ['Sounds good, see you at 7!', 'Call me when you land', 'Did you see the photos from the trip?', 'Your order is ready for pickup', 'Haha okay deal', 'Your code is 482913'][i], date: now - i * 3 * H - 600e3, unread: i === 0 ? 2 : i === 3 ? 1 : 0 }));
threads.unshift({ id: '7', address: '+15550101', name: '', snippet: 'Sam: see you all there', date: now - 5 * 60e3, unread: 0,
  participants: [{ address: '+15550101', name: 'Maya Patel' }, { address: '+15550105', name: 'Sam Rivera' }, { address: '+15550103', name: 'Jordan Lee' }] });
const msgs = id => id === '7' ? [
  { id: 'g1', thread: '7', address: '+15550101', sender: 'Maya Patel', body: 'Who is bringing the speaker?', date: now - 50 * 60e3, out: false, mms: true, parts: [] },
  { id: 'g2', thread: '7', address: '+15550105', sender: 'Sam Rivera', body: 'I can. Look at the venue!', date: now - 40 * 60e3, out: false, mms: true, parts: [{ id: '501', ct: 'image/jpeg' }] },
  { id: 'g3', thread: '7', address: '', sender: '', body: 'Perfect, thanks both', date: now - 20 * 60e3, out: true, mms: true, parts: [] },
  { id: 'g4', thread: '7', address: '+15550105', sender: 'Sam Rivera', body: 'see you all there', date: now - 5 * 60e3, out: false, mms: true, parts: [] }]
  : id === '6' ? [{ id: 'o1', thread: '6', address: '+15550199', sender: '+15550199', body: 'Your verification code is 482913. It expires in 10 minutes. Do not share it.', date: now - 7 * 60e3, out: false, mms: false, parts: [] }]
  : [[0, 'Hey! Are we still on for tonight?'], [1, 'Yes! Where do you want to go?'], [0, 'That new ramen place downtown?'], [1, 'Perfect, I can book a table'], [0, 'Sounds good, see you at 7!']]
  .map(([m, b], i) => ({ id: `m${id}-${i}`, thread: id, address: '', body: b, date: now - (5 - i) * 20 * 60e3 - 3 * H * (Number(id) - 1), out: !!m, mms: false }));
const calls = [['Maya Patel', 'in', 240], ['Dad', 'missed', 0], ['Jordan Lee', 'out', 95], ['+15550188', 'rejected', 0], ['Pizza Palace', 'out', 40], ['Sam Rivera', 'in', 1250]]
  .map(([n, t, d], i) => ({ id: String(i), number: n.startsWith('+') ? n : '+1555010' + i, name: n.startsWith('+') ? '' : n, type: t, date: now - i * 5 * H, duration: d }));
const media = Array.from({ length: 48 }, (_, i) => ({ id: 'i' + (1000 - i), name: `IMG_${2026}${String(1200 - i).padStart(4, '0')}.jpg`, date: now - i * 9 * H - (i > 30 ? 35 * D : 0), w: 4000, h: 3000, video: i % 11 === 5, size: 3e6, duration: i % 11 === 5 ? 18 : 0 }));

const state = { ringer: 'normal', dnd: false };
const ws = new WebSocket(`ws://127.0.0.1:${process.env.PORT || 8788}/`); ws.binaryType = 'arraybuffer';
let sess = null;
const sendJson = o => ws.send(sess.seal(0, Buffer.from(JSON.stringify(o))));
ws.onopen = () => {
  const ecdh = crypto.createECDH('prime256v1'); ecdh.generateKeys(); const pubP = ecdh.getPublicKey();
  ws.onmessage = e => {
    if (typeof e.data === 'string') {
      const m = JSON.parse(e.data);
      if (m.t === 'pair2') { const pubM = Buffer.from(m.pub, 'base64'); const secret = hkdf(ecdh.computeSecret(pubM), Buffer.from(process.env.VIA === 'qr' ? process.env.TOKEN : process.env.CODE), 'pb2 secret');
        ws.secret = secret; ws.pubM = pubM; ws.send(JSON.stringify({ t: 'pair3', proof: b64(hmac(secret, 'p', pubP, pubM)) })); }
      if (m.t === 'pair4') { sess = new Session(ws.secret, Buffer.concat([pubP, ws.pubM])); console.log('paired'); sendJson({ t: 'battery', level: 78, charging: true });
        setTimeout(() => { sendJson({ t: 'notif', key: 'n1', pkg: 'x', app: 'Messages', title: 'Maya Patel', text: 'Sounds good, see you at 7!', reply: true, cat: 'msg' });
                           sendJson({ t: 'notif', key: 'n3', pkg: 'z', app: 'Bank', title: 'Verify login', text: 'Your security code is 771203', reply: false, cat: '' });
                           sendJson({ t: 'notif', key: 'n2', pkg: 'y', app: 'Calendar', title: 'Dinner with Maya', text: 'Today 7:00 PM · Ramen Lab' });
                           sendJson({ t: 'clip', text: 'https://example.com/ramen-lab-reservation' }); }, 800);
        if (process.env.CALL_AT) setTimeout(() => sendJson({ t: 'call.state', state: 'ringing', number: '+15550102', name: 'Dad', incoming: true }), Number(process.env.CALL_AT)); }
      if (m.t === 'error') console.log('error', m.msg);
      return;
    }
    const f = sess.open(Buffer.from(e.data));
    if (f && f.type === 1) { const r = (globalThis.rx ??= { h: crypto.createHash('sha256'), n: 0, t0: Date.now() }); r.h.update(f.payload.subarray(4)); r.n += f.payload.length - 4; return; }
    if (!f || f.type !== 0) return;
    const m = JSON.parse(f.payload.toString());
    if (m.t === 'ping') return sendJson({ t: 'pong' });
    if (m.t === 'notif_reply') return console.log('notif_reply', m.key, JSON.stringify(m.text));
    if (m.t === 'file_end' && globalThis.rx) { const r = globalThis.rx; const s = (Date.now() - r.t0) / 1000; console.log('RX', r.n, 'bytes', r.h.digest('hex'), (r.n / 1e6 / s).toFixed(1) + ' MB/s', s.toFixed(1) + 's'); globalThis.rx = null; return; }
    if (m.t === 'file_start') { if (globalThis.rx) globalThis.rx = null; (globalThis.rx = { h: crypto.createHash('sha256'), n: 0, t0: Date.now() }); } if (m.t === 'file_start') return console.log('file_start', JSON.stringify({ name: m.name, mmsTo: m.mmsTo }));
    if (m.t === 'ring' || m.t === 'ring_stop') return console.log(m.t);
    if (m.t !== 'req') return;
    const res = data => sendJson({ t: 'res', rid: m.rid, data });
    const a = m.args || {};
    switch (m.op) {
      case 'sms.threads': return res({ items: threads });
      case 'sms.messages': return res({ items: msgs(a.thread) });
      case 'calls.log': return res({ items: calls });
      case 'contacts.list': return res({ items: [['Maya Patel','+1 555 0142'],['Dad','+1 555 0107'],['Jordan Lee','+1 555 0163'],['Sam Rivera','+1 555 0191'],['Pizza Palace','+1 555 0123'],['Aarav Shah','+91 98765 43210'],['Priya Nair','+91 91234 56780']].map(([name,number],i)=>({id:String(i+1),name,number})) });
      case 'media.list': return res({ items: a.before ? [] : media });
      case 'media.thumb': { const n = Number(a.id.slice(1)); return res({ jpg: b64(png(96, 96, [(n * 37) % 160, (n * 91) % 160, 120 + (n * 13) % 100])) }); }
      case 'alarm.next': return res({ time: now + 9 * H });
      case 'media.albums': return res({ items: [{ id: 'a', name: 'Camera', count: 48, cover: 'i1000', date: now }, { id: 'b', name: 'Screenshots', count: 12, cover: 'i990', date: now - D }, { id: 'c', name: 'WhatsApp Images', count: 130, cover: 'i980', date: now - 2 * D }] });
      case 'contact.photo': return res({ jpg: ['+15550101', '+15550102'].includes(a.address) ? b64(png(96, 96, a.address.endsWith('1') ? [200, 90, 140] : [60, 140, 200])) : '' });
      case 'mms.part': return res({ jpg: b64(png(200, 150, [40, 160, 120])) });
      case 'status': return res({ battery: 78, charging: true, temp: 31.5, net: 'wifi', wifi: 'Home-5G', wifiLevel: 3, storageFree: 61e9, storageTotal: 256e9, ramFree: 3.1e9, ramTotal: 8e9,
        ringer: state.ringer, dnd: state.dnd, dndAccess: true, batteryUnrestricted: process.env.UNRESTRICTED === '1', locationOK: true });
      case 'audio.set': state.ringer = a.ringer; console.log('audio.set', a.ringer); return res({ ok: true });
      case 'dnd.set': state.dnd = a.on; console.log('dnd.set', a.on); return res({ ok: true });
      case 'loc.get': return res({ lat: 37.3349, lon: -122.009, acc: 24, time: now });
      case 'sms.send': console.log('sms.send', JSON.stringify(a)); return a.body === 'FAIL' ? sendJson({ t: 'res', rid: m.rid, err: 'Group chats need a notification' }) : res({ ok: true });
      default: return res({ ok: true });
    }
  };
  ws.send(JSON.stringify({ t: 'pair1', id: 'fake-phone', name: 'Galaxy S23 (demo)', pub: b64(pubP), via: process.env.VIA === 'qr' ? 'qr' : 'code' }));
};
if (process.env.OTP === '1') setTimeout(() => { try { sendJson({ t: 'sms.new', name: 'Northwind Bank', msg: { id: 'otp1', thread: 'otp', address: '+15550199', body: 'Your verification code is 482913. Do not share it with anyone.', date: Date.now(), out: false } }); } catch (e) { console.log('otp send failed', e.message); } }, 9000);
setTimeout(() => process.exit(0), Number(process.env.STAY || 40000));
