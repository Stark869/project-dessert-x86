// The automatic error reports' relay (docs/superpowers/specs/2026-12-15-auto-error-reports-design.md), a Cloudflare Worker.
// Dessert Toolbox POSTs an encrypted report (only the maintainer's key opens it) with a few clear X-Dessert-* headers. The relay
// checks it, keeps the file as a release asset in the private reports repository and opens or comments on one issue per signature.
// The only secret, GITHUB_TOKEN (fine-grained: that repository only, Contents + Issues read/write), is a Worker secret, never here.
// Bindings (wrangler.toml): REPO (var), RELAY (KV: rate limits and per-signature state). Tests: tools/test_report_relay.sh.

const MAGIC = 'dessert86-report-encrypted 1\n';
const MIN_BYTES = MAGIC.length + 384 + 16 + 32;
const MAX_BYTES = 8 * 1024 * 1024;
const PER_IP_HOUR = 5;
const PER_DAY = 200;
const FILES_PER_SIG_SEQ = 5;
const FIELDS = {
  sig: ['X-Dessert-Sig', /^[0-9a-f]{12}$/],
  kind: ['X-Dessert-Kind', /^(app|native|kernel|boot)$/],
  title: ['X-Dessert-Title', /^[A-Za-z0-9._:$<>() /+-]{1,120}$/],
  seq: ['X-Dessert-Seq', /^[0-9]{1,9}$/],
  google: ['X-Dessert-Google', /^[A-Za-z0-9._-]{0,40}$/],
  model: ['X-Dessert-Model', /^[A-Za-z0-9 ._()-]{0,60}$/],
  report: ['X-Dessert-Report', /^dessert86-[0-9a-f]{8}$/],
};

const answer = (status, obj) => new Response(JSON.stringify(obj), { status, headers: { 'Content-Type': 'application/json' } });
const pad = (n) => String(n).padStart(2, '0');

class GitHubError extends Error {}

async function counter(kv, key, ttl) {
  const n = parseInt((await kv.get(key)) || '0', 10);
  return { n, bump: () => kv.put(key, String(n + 1), { expirationTtl: ttl }) };
}

export async function handle(request, env, gh, now = Date.now()) {
  if (request.method !== 'POST') return answer(405, { error: 'POST only' });
  const f = {};
  for (const [k, [h, re]] of Object.entries(FIELDS)) {
    const v = request.headers.get(h);
    if (v === null || !re.test(v)) return answer(400, { error: `bad ${h}` });
    f[k] = v;
  }
  const declared = parseInt(request.headers.get('Content-Length') || '0', 10);
  if (declared > MAX_BYTES) return answer(413, { error: 'too big' });
  const buf = new Uint8Array(await request.arrayBuffer());
  if (buf.byteLength > MAX_BYTES) return answer(413, { error: 'too big' });
  if (buf.byteLength < MIN_BYTES || new TextDecoder().decode(buf.subarray(0, MAGIC.length)) !== MAGIC) return answer(400, { error: 'not a report' });

  const d = new Date(now);
  const day = `${d.getUTCFullYear()}${pad(d.getUTCMonth() + 1)}${pad(d.getUTCDate())}`;
  const ip = request.headers.get('CF-Connecting-IP') || 'unknown';
  const perIp = await counter(env.RELAY, `ip:${ip}:${day}${pad(d.getUTCHours())}`, 7200);
  const perDay = await counter(env.RELAY, `day:${day}`, 172800);
  if (perIp.n >= PER_IP_HOUR || perDay.n >= PER_DAY) return answer(429, { error: 'too many reports, try later' });
  await perIp.bump();
  await perDay.bump();

  const seq = parseInt(f.seq, 10);
  const sigKey = `sig:${f.sig}`;
  const st = JSON.parse((await env.RELAY.get(sigKey)) || '{"issue":0,"maxSeq":0,"kept":{}}');
  const keep = (st.kept[f.seq] || 0) < FILES_PER_SIG_SEQ;
  const api = `https://api.github.com/repos/${env.REPO}`;
  const call = async (method, url, body, headers) => {
    const r = await gh(method, url, body, headers);
    if (r.status >= 300) throw new GitHubError(`${method} ${url}: ${r.status}`);
    return r.json;
  };
  try {
    let file = `file not kept (${FILES_PER_SIG_SEQ} already for update ${f.seq})`;
    if (keep) {
      const month = `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}`;
      let rel = await gh('GET', `${api}/releases/tags/reports-${month}`);
      if (rel.status === 404) {
        rel = { json: await call('POST', `${api}/releases`, { tag_name: `reports-${month}`, name: `Error reports ${month}`, prerelease: true,
          body: 'Encrypted automatic error reports. Open them with tools/fetch_reports.sh (needs the report key).' }) };
      } else if (rel.status >= 300) throw new GitHubError(`release: ${rel.status}`);
      const stamp = `${day}${pad(d.getUTCHours())}${pad(d.getUTCMinutes())}${pad(d.getUTCSeconds())}`;
      const asset = await call('POST', `https://uploads.github.com/repos/${env.REPO}/releases/${rel.json.id}/assets?name=${f.report}-${stamp}.enc`,
        buf, { 'Content-Type': 'application/octet-stream' });
      file = asset.browser_download_url;
    }
    const facts = [`- Kind: ${f.kind}`, `- Title: ${f.title}`, `- Update: ${f.seq}`, `- Google build: ${f.google || 'unknown'}`,
      `- Laptop: ${f.model || 'unknown'}`, `- Report: ${f.report}`, `- File: ${file}`].join('\n');
    if (!st.issue) {
      const issue = await call('POST', `${api}/issues`, {
        title: `[${f.kind}] ${f.title} (${f.sig})`,
        labels: ['auto', `kind-${f.kind}`, `sig-${f.sig}`],
        body: `Automatic error report from Dessert Toolbox.\n\n${facts}\n\nOpen the files with \`tools/fetch_reports.sh\` (needs the report key).`,
      });
      st.issue = issue.number;
    } else {
      const issue = await call('GET', `${api}/issues/${st.issue}`);
      if (issue.state === 'closed' && seq > st.maxSeq) await call('PATCH', `${api}/issues/${st.issue}`, { state: 'open' });
      await call('POST', `${api}/issues/${st.issue}/comments`, { body: `Seen again.\n\n${facts}` });
    }
    if (keep) st.kept[f.seq] = (st.kept[f.seq] || 0) + 1;
    st.maxSeq = Math.max(st.maxSeq, seq);
    await env.RELAY.put(sigKey, JSON.stringify(st));
    return answer(200, { issue: st.issue, stored: keep });
  } catch (e) {
    if (e instanceof GitHubError) return answer(502, { error: 'GitHub refused the report, try later' });
    throw e;
  }
}

function realGh(token) {
  return async (method, url, body, headers = {}) => {
    const h = { Authorization: `Bearer ${token}`, Accept: 'application/vnd.github+json', 'X-GitHub-Api-Version': '2022-11-28',
      'User-Agent': 'dessert-report-relay', ...headers };
    let b;
    if (body instanceof Uint8Array) b = body;
    else if (body !== undefined) { b = JSON.stringify(body); h['Content-Type'] = 'application/json'; }
    const r = await fetch(url, { method, headers: h, body: b });
    return { status: r.status, json: await r.json().catch(() => ({})) };
  };
}

export default {
  fetch: (request, env) => handle(request, env, realGh(env.GITHUB_TOKEN)),
};
