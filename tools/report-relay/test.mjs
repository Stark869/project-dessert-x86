// Tests of the error report relay (worker.js) with a fake GitHub and a fake KV: node --test tools/report-relay/test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { handle, RelayLimiter } from './worker.js';

const MAGIC = 'dessert86-report-encrypted 1\n';
function body(n = 1000) {
  const b = new Uint8Array(Math.max(n, MAGIC.length + 432));
  b.set(new TextEncoder().encode(MAGIC));
  return b;
}
const HDR = {
  'X-Dessert-Sig': 'ef5634663371', 'X-Dessert-Kind': 'app',
  'X-Dessert-Title': 'com.android.systemui crashed: java.lang.NullPointerException at com.android.systemui.Foo.bar',
  'X-Dessert-Seq': '95', 'X-Dessert-Google': '16833189', 'X-Dessert-Model': 'Latitude 7320 Detachable', 'X-Dessert-Report': 'dessert86-0123abcd',
};
function req(over = {}, b = body(), method = 'POST', ip = '203.0.113.5') {
  const h = { ...HDR, 'CF-Connecting-IP': ip, ...over };
  for (const k of Object.keys(h)) if (h[k] === null) delete h[k];
  return new Request('https://relay.example/', { method, headers: h, body: method === 'POST' ? b : undefined });
}
function kv() {
  const m = new Map();
  return { m, async get(k) { return m.has(k) ? m.get(k) : null; }, async put(k, v) { m.set(k, String(v)); } };
}
// a fake GitHub: one repo, releases, assets, issues, comments
function github({ fail = false } = {}) {
  const s = { releases: [], assets: [], issues: [], comments: [], calls: [] };
  const gh = async (method, url, b) => {
    s.calls.push(`${method} ${url}`);
    if (fail) return { status: 500, json: {} };
    let m;
    if (method === 'GET' && (m = url.match(/\/releases\/tags\/(.+)$/))) {
      const r = s.releases.find((x) => x.tag_name === m[1]);
      return r ? { status: 200, json: r } : { status: 404, json: {} };
    }
    if (method === 'POST' && url.endsWith('/releases')) {
      const r = { id: 100 + s.releases.length, tag_name: b.tag_name };
      s.releases.push(r); return { status: 201, json: r };
    }
    if (method === 'POST' && (m = url.match(/uploads\.github\.com\/repos\/.+\/releases\/(\d+)\/assets\?name=(.+)$/))) {
      const a = { name: m[2], size: b.byteLength, browser_download_url: `https://github.com/x/releases/download/r/${m[2]}` };
      s.assets.push(a); return { status: 201, json: a };
    }
    if (method === 'POST' && url.endsWith('/issues')) {
      const i = { number: s.issues.length + 1, state: 'open', ...b }; s.issues.push(i); return { status: 201, json: i };
    }
    if (method === 'GET' && (m = url.match(/\/issues\/(\d+)$/))) return { status: 200, json: s.issues[m[1] - 1] };
    if (method === 'PATCH' && (m = url.match(/\/issues\/(\d+)$/))) { Object.assign(s.issues[m[1] - 1], b); return { status: 200, json: s.issues[m[1] - 1] }; }
    if (method === 'POST' && (m = url.match(/\/issues\/(\d+)\/comments$/))) { s.comments.push({ issue: +m[1], ...b }); return { status: 201, json: {} }; }
    return { status: 404, json: {} };
  };
  return { s, gh };
}
const NOW = Date.UTC(2026, 11, 15, 10, 30, 0);
// the Durable Object binding, routed to one RelayLimiter in this process
function limiterBinding() {
  const lim = new RelayLimiter({}, {});
  return { idFromName: (n) => n, get: () => ({ fetch: (url, init) => lim.fetch(new Request(url, init)) }) };
}
const env = () => ({ REPO: 'Stark869/dessert-reports', RELAY: kv(), LIMITER: limiterBinding() });

test('rejects GET', async () => {
  const { gh } = github();
  assert.equal((await handle(req({}, null, 'GET'), env(), gh, NOW)).status, 405);
});
test('rejects a bad title', async () => {
  const { gh, s } = github();
  assert.equal((await handle(req({ 'X-Dessert-Title': 'mail me & co' }), env(), gh, NOW)).status, 400);
  assert.equal((await handle(req({ 'X-Dessert-Title': 'x'.repeat(121) }), env(), gh, NOW)).status, 400);
  assert.equal((await handle(req({ 'X-Dessert-Sig': null }), env(), gh, NOW)).status, 400);
  assert.equal((await handle(req({ 'X-Dessert-Kind': 'other' }), env(), gh, NOW)).status, 400);
  assert.equal(s.calls.length, 0);
});
test('rejects bad magic', async () => {
  const { gh } = github();
  const b = body(); b[0] = 0x58;
  assert.equal((await handle(req({}, b), env(), gh, NOW)).status, 400);
  assert.equal((await handle(req({}, new Uint8Array(50).fill(65)), env(), gh, NOW)).status, 400);
});
test('rejects 9 MiB with 413', async () => {
  const { gh, s } = github();
  assert.equal((await handle(req({}, body(9 << 20)), env(), gh, NOW)).status, 413);
  assert.equal(s.calls.length, 0);
});
test('limits 6th upload from one IP in an hour (429)', async () => {
  const { gh } = github(); const e = env();
  for (let i = 0; i < 5; i++) assert.equal((await handle(req(), e, gh, NOW)).status, 200);
  assert.equal((await handle(req(), e, gh, NOW)).status, 429);
  assert.equal((await handle(req({}, body(), 'POST', '198.51.100.7'), e, gh, NOW)).status, 200);
  assert.equal((await handle(req(), e, gh, NOW + 3600e3)).status, 200);
});
test('limits the 201st of the day', async () => {
  const { gh } = github(); const e = env();
  for (let i = 0; i < 200; i++) assert.equal((await handle(req({}, body(), 'POST', `10.0.${i >> 8}.${i & 255}`), e, gh, NOW)).status, 200);
  assert.equal((await handle(req({}, body(), 'POST', '10.9.9.9'), e, gh, NOW)).status, 429);
});
test('first report: creates release, asset, issue with 3 labels', async () => {
  const { gh, s } = github();
  const r = await handle(req(), env(), gh, NOW);
  assert.equal(r.status, 200);
  assert.deepEqual(await r.json(), { issue: 1, stored: true });
  assert.equal(s.releases[0].tag_name, 'reports-2026-12');
  assert.equal(s.assets[0].name, 'dessert86-0123abcd-20261215103000.enc');
  assert.equal(s.assets[0].size, body().byteLength);
  assert.equal(s.issues[0].title, `[app] ${HDR['X-Dessert-Title']} (ef5634663371)`);
  assert.deepEqual(s.issues[0].labels, ['auto', 'kind-app', 'sig-ef5634663371']);
  for (const v of ['95', '16833189', 'Latitude 7320 Detachable', 'dessert86-0123abcd', s.assets[0].browser_download_url]) assert.ok(s.issues[0].body.includes(v), v);
});
test('second report same sig: comment, no new issue; release reused', async () => {
  const { gh, s } = github(); const e = env();
  await handle(req(), e, gh, NOW);
  const r = await handle(req(), e, gh, NOW + 1000);
  assert.deepEqual(await r.json(), { issue: 1, stored: true });
  assert.equal(s.issues.length, 1); assert.equal(s.releases.length, 1); assert.equal(s.assets.length, 2);
  assert.equal(s.comments.length, 1); assert.ok(s.comments[0].body.includes(s.assets[1].browser_download_url));
});
test('6th report same sig and seq: no asset, comment says not kept', async () => {
  const { gh, s } = github(); const e = env();
  for (let i = 0; i < 5; i++) await handle(req({}, body(), 'POST', `10.1.0.${i}`), e, gh, NOW);
  const r = await handle(req({}, body(), 'POST', '10.1.0.9'), e, gh, NOW);
  assert.deepEqual(await r.json(), { issue: 1, stored: false });
  assert.equal(s.assets.length, 5);
  assert.ok(s.comments.at(-1).body.includes('file not kept (5 already for update 95)'));
  const r2 = await handle(req({ 'X-Dessert-Seq': '96' }, body(), 'POST', '10.1.0.10'), e, gh, NOW);
  assert.deepEqual(await r2.json(), { issue: 1, stored: true });
});
test('closed issue, same seq: comment only', async () => {
  const { gh, s } = github(); const e = env();
  await handle(req(), e, gh, NOW);
  s.issues[0].state = 'closed';
  await handle(req(), e, gh, NOW);
  assert.equal(s.issues[0].state, 'closed'); assert.equal(s.comments.length, 1);
  assert.ok(!s.calls.some((c) => c.startsWith('PATCH')));
});
test('closed issue, newer seq: reopened', async () => {
  const { gh, s } = github(); const e = env();
  await handle(req(), e, gh, NOW);
  s.issues[0].state = 'closed';
  await handle(req({ 'X-Dessert-Seq': '94' }), e, gh, NOW);
  assert.equal(s.issues[0].state, 'closed');
  await handle(req({ 'X-Dessert-Seq': '96' }), e, gh, NOW);
  assert.equal(s.issues[0].state, 'open');
});
test('GitHub 500 → 502, nothing counted against the signature', async () => {
  const { gh } = github({ fail: true }); const e = env();
  assert.equal((await handle(req(), e, gh, NOW)).status, 502);
  assert.equal(await e.RELAY.get('sig:ef5634663371'), null);
});

test('limiter: 10 parallel uploads from one IP, exactly 5 pass', async () => {
  const { gh } = github(); const e = env();
  const rs = await Promise.all(Array.from({ length: 10 }, () => handle(req(), e, gh, NOW)));
  assert.equal(rs.filter((r) => r.status === 200).length, 5);
  assert.equal(rs.filter((r) => r.status === 429).length, 5);
});
test('limiter: an IP over its limit does not use the day budget', async () => {
  const lim = new RelayLimiter({}, {});
  const take = async (ip) => (await (await lim.fetch(new Request('https://limiter/', { method: 'POST', body: JSON.stringify({ ip, now: NOW }) }))).json()).ok;
  for (let i = 0; i < 50; i++) await take('203.0.113.9');
  let ok = 0;
  for (let i = 0; i < 195; i++) if (await take(`10.2.${i >> 8}.${i & 255}`)) ok++;
  assert.equal(ok, 195);
});
test('limiter: no binding, no reports (fails closed)', async () => {
  const { gh, s } = github();
  assert.equal((await handle(req(), { REPO: 'x/y', RELAY: kv() }, gh, NOW)).status, 503);
  assert.equal(s.calls.length, 0);
});
test('GitHub refusal: the reason goes to the log (wrangler tail)', async () => {
  const seen = [];
  const orig = console.error;
  console.error = (m) => seen.push(String(m));
  try {
    const gh = async () => ({ status: 401, json: { message: 'Bad credentials' } });
    assert.equal((await handle(req(), env(), gh, NOW)).status, 502);
  } finally { console.error = orig; }
  assert.ok(seen.some((m) => m.includes('401') && m.includes('Bad credentials')), seen.join('|'));
});

const MANUAL = { 'X-Dessert-Kind': 'manual', 'X-Dessert-Sig': 'a1b2c3d4e5f6', 'X-Dessert-Title': 'Problem report' };
test('manual report: own issue, label manual, no sig label, says a user wrote it', async () => {
  const { gh, s } = github(); const e = env();
  assert.deepEqual(await (await handle(req(MANUAL), e, gh, NOW)).json(), { issue: 1, stored: true });
  assert.deepEqual(await (await handle(req({ ...MANUAL, 'X-Dessert-Sig': 'b1b2c3d4e5f6' }), e, gh, NOW)).json(), { issue: 2, stored: true });
  assert.deepEqual(s.issues[0].labels, ['manual']);
  assert.equal(s.issues[0].title, '[manual] Problem report from Latitude 7320 Detachable (dessert86-0123abcd)');
  assert.ok(s.issues[0].body.startsWith('Problem report sent by a user from Dessert Toolbox.'));
  assert.ok(s.issues[0].body.includes(s.assets[0].browser_download_url));
});
test('manual report sent again (its answer was lost): a comment, not a second issue', async () => {
  const { gh, s } = github(); const e = env();
  await handle(req(MANUAL), e, gh, NOW);
  assert.deepEqual(await (await handle(req(MANUAL), e, gh, NOW + 1000)).json(), { issue: 1, stored: true });
  assert.equal(s.issues.length, 1); assert.equal(s.comments.length, 1);
});
test('manual report: any title of its own is refused (the text must stay encrypted)', async () => {
  const { gh, s } = github();
  assert.equal((await handle(req({ ...MANUAL, 'X-Dessert-Title': 'my mail is broken' }), env(), gh, NOW)).status, 400);
  assert.equal(s.calls.length, 0);
});
test('real update numbers (YYYYMMDDHHMM, 12 digits) are accepted, automatic and manual', async () => {
  const { gh } = github(); const e = env(); const seq = { 'X-Dessert-Seq': '202612220931' };
  assert.equal((await handle(req(seq), e, gh, NOW)).status, 200);
  assert.equal((await handle(req({ ...MANUAL, ...seq }), e, gh, NOW)).status, 200);
  assert.equal((await handle(req({ 'X-Dessert-Seq': '2026122209310' }), e, gh, NOW)).status, 400);
});
