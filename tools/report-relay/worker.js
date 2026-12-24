// The error reports' relay (docs/superpowers/specs/2026-12-15-auto-error-reports-design.md), a Cloudflare Worker. Kind `manual` is a
// report a user sent with "Send report" (2026-12-22-one-tap-report-upload-design.md): each has a random signature, so its own issue.
// Dessert Toolbox POSTs an encrypted report (only the maintainer's key opens it) with a few clear X-Dessert-* headers. The relay
// checks it, keeps the file as a release asset in the private reports repository and opens or comments on one issue per signature.
// The only secret, GITHUB_TOKEN (fine-grained: that repository only, Contents + Issues read/write), is a Worker secret, never here.
// Bindings (wrangler.toml): REPO (var), RELAY (KV: per-signature state), LIMITER (Durable Object RelayLimiter: rate limits). Tests: tools/test_report_relay.sh.

const MAGIC = 'dessert86-report-encrypted 1\n';
const MIN_BYTES = MAGIC.length + 384 + 16 + 32;
const MAX_BYTES = 8 * 1024 * 1024;
const PER_IP_HOUR = 5;
const PER_DAY = 200;
const FILES_PER_SIG_SEQ = 5;
const FIELDS = {
  sig: ['X-Dessert-Sig', /^[0-9a-f]{12}$/],
  kind: ['X-Dessert-Kind', /^(app|native|kernel|boot|manual)$/],
  title: ['X-Dessert-Title', /^[A-Za-z0-9._:$<>() /+-]{1,120}$/],
  seq: ['X-Dessert-Seq', /^[0-9]{1,12}$/],   // an update's number, YYYYMMDDHHMM (publish_system_update.sh: at most 12 digits)
  google: ['X-Dessert-Google', /^[A-Za-z0-9._-]{0,40}$/],
  model: ['X-Dessert-Model', /^[A-Za-z0-9 ._()-]{0,60}$/],
  report: ['X-Dessert-Report', /^dessert86-[0-9a-f]{8}$/],
};

// A manual report's title is fixed: what the user wrote is only in the encrypted file.
const MANUAL_TITLE = 'Problem report';

const answer = (status, obj) => new Response(JSON.stringify(obj), { status, headers: { 'Content-Type': 'application/json' } });
const pad = (n) => String(n).padStart(2, '0');

class GitHubError extends Error {}

// The rate limits, in one Durable Object: it takes one request at a time (here also a promise chain), so parallel uploads cannot
// read the same count the way they could with KV. Counts live in memory; an evicted (idle) object starts again from zero.
// An IP over its own limit is refused before it touches the day's budget.
export class RelayLimiter {
  constructor(state, env) { this.counts = new Map(); this.queue = Promise.resolve(); }
  take(ip, now) {
    const d = new Date(now);
    const day = `${d.getUTCFullYear()}${pad(d.getUTCMonth() + 1)}${pad(d.getUTCDate())}`;
    const ipKey = `ip:${ip}:${day}${pad(d.getUTCHours())}`, dayKey = `day:${day}`;
    for (const k of this.counts.keys()) if (!k.endsWith(day) && !k.includes(`:${day}`)) this.counts.delete(k);
    const nIp = this.counts.get(ipKey) || 0, nDay = this.counts.get(dayKey) || 0;
    if (nIp >= PER_IP_HOUR || nDay >= PER_DAY) return false;
    this.counts.set(ipKey, nIp + 1);
    this.counts.set(dayKey, nDay + 1);
    return true;
  }
  async fetch(request) {
    const { ip, now } = await request.json();
    const ok = await (this.queue = this.queue.then(() => this.take(String(ip), Number(now))));
    return new Response(JSON.stringify({ ok }), { headers: { 'Content-Type': 'application/json' } });
  }
}

async function allowed(env, ip, now) {
  const stub = env.LIMITER.get(env.LIMITER.idFromName('limits'));
  const r = await stub.fetch('https://limiter/', { method: 'POST', body: JSON.stringify({ ip, now }) });
  return (await r.json()).ok === true;
}

export async function handle(request, env, gh, now = Date.now()) {
  if (request.method !== 'POST') return answer(405, { error: 'POST only' });
  const f = {};
  for (const [k, [h, re]] of Object.entries(FIELDS)) {
    const v = request.headers.get(h);
    if (v === null || !re.test(v)) return answer(400, { error: `bad ${h}` });
    f[k] = v;
  }
  const manual = f.kind === 'manual';
  if (manual && f.title !== MANUAL_TITLE) return answer(400, { error: 'bad X-Dessert-Title' });
  const declared = parseInt(request.headers.get('Content-Length') || '0', 10);
  if (declared > MAX_BYTES) return answer(413, { error: 'too big' });
  const buf = new Uint8Array(await request.arrayBuffer());
  if (buf.byteLength > MAX_BYTES) return answer(413, { error: 'too big' });
  if (buf.byteLength < MIN_BYTES || new TextDecoder().decode(buf.subarray(0, MAGIC.length)) !== MAGIC) return answer(400, { error: 'not a report' });

  if (!env.LIMITER) return answer(503, { error: 'relay not set up (no LIMITER binding)' });
  const d = new Date(now);
  const day = `${d.getUTCFullYear()}${pad(d.getUTCMonth() + 1)}${pad(d.getUTCDate())}`;
  const ip = request.headers.get('CF-Connecting-IP') || 'unknown';
  if (!(await allowed(env, ip, now))) return answer(429, { error: 'too many reports, try later' });

  const seq = parseInt(f.seq, 10);
  const sigKey = `sig:${f.sig}`;
  const st = JSON.parse((await env.RELAY.get(sigKey)) || '{"issue":0,"maxSeq":0,"kept":{}}');
  const keep = (st.kept[f.seq] || 0) < FILES_PER_SIG_SEQ;
  const api = `https://api.github.com/repos/${env.REPO}`;
  const call = async (method, url, body, headers) => {
    const r = await gh(method, url, body, headers);
    if (r.status >= 300) throw new GitHubError(`${method} ${url}: ${r.status} ${JSON.stringify(r.json).slice(0, 300)}`);
    return r.json;
  };
  try {
    let file = `file not kept (${FILES_PER_SIG_SEQ} already for update ${f.seq})`;
    if (keep) {
      const month = `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}`;
      let rel = await gh('GET', `${api}/releases/tags/reports-${month}`);
      if (rel.status === 404) {
        rel = { json: await call('POST', `${api}/releases`, { tag_name: `reports-${month}`, name: `Error reports ${month}`, prerelease: true,
          body: 'Encrypted error reports. Open them with tools/fetch_reports.sh (needs the report key).' }) };
      } else if (rel.status >= 300) throw new GitHubError(`release: ${rel.status} ${JSON.stringify(rel.json).slice(0, 300)}`);
      const stamp = `${day}${pad(d.getUTCHours())}${pad(d.getUTCMinutes())}${pad(d.getUTCSeconds())}`;
      const asset = await call('POST', `https://uploads.github.com/repos/${env.REPO}/releases/${rel.json.id}/assets?name=${f.report}-${stamp}.enc`,
        buf, { 'Content-Type': 'application/octet-stream' });
      file = asset.browser_download_url;
    }
    const facts = [`- Kind: ${f.kind}`, `- Title: ${f.title}`, `- Update: ${f.seq}`, `- Google build: ${f.google || 'unknown'}`,
      `- Laptop: ${f.model || 'unknown'}`, `- Report: ${f.report}`, `- File: ${file}`].join('\n');
    if (!st.issue) {
      const issue = await call('POST', `${api}/issues`, {
        title: manual ? `[manual] ${f.title} from ${f.model || 'unknown laptop'} (${f.report})` : `[${f.kind}] ${f.title} (${f.sig})`,
        labels: manual ? ['manual'] : ['auto', `kind-${f.kind}`, `sig-${f.sig}`],
        body: `${manual ? 'Problem report sent by a user from Dessert Toolbox.' : 'Automatic error report from Dessert Toolbox.'}\n\n${facts}\n\nOpen the files with \`tools/fetch_reports.sh\` (needs the report key).`,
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
    if (e instanceof GitHubError) console.error(`relay: ${e.message}`);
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
