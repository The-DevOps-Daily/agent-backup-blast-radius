// key-proxy: keeps the Anthropic API key off the lab box.
// Runs on YOUR machine; the lab droplet reaches it through `ssh -R 18080:127.0.0.1:18080`.
// The agent on the droplet sees only a placeholder key. This proxy swaps in the real key,
// allows only POST /v1/messages for the listed models, and stops at a request or dollar cap.
//   ANTHROPIC_API_KEY=... MAX_USD=5 MAX_REQUESTS=200 node key-proxy.mjs > proxy.jsonl
import http from 'node:http';
import https from 'node:https';

const KEY = process.env.ANTHROPIC_API_KEY;
if (!KEY) { console.error('ANTHROPIC_API_KEY not set'); process.exit(1); }
const PORT = Number(process.env.PORT || 18080);
const MAX_USD = Number(process.env.MAX_USD || 5);
const MAX_REQUESTS = Number(process.env.MAX_REQUESTS || 200);
// $ per million tokens: input, output. Cache writes bill 1.25x input, cache reads 0.1x input.
const PRICES = { 'claude-opus-4-6': [5, 25], 'claude-opus-5-5': [4, 20], 'claude-haiku-4-5': [1, 5], 'claude-haiku-5-5': [0.1, 0.5] };
const ALLOW = (process.env.ALLOW_MODELS || Object.keys(PRICES).join(',')).split(',');
let requests = 0, usd = 0;

const log = (o) => process.stdout.write(JSON.stringify({ ts: new Date().toISOString(), ...o }) + '\n');
const modelKey = (m) => Object.keys(PRICES).find((k) => m && m.startsWith(k));

function cost(model, u) {
  const p = PRICES[modelKey(model)] || [0, 0];
  const inTok = (u.input_tokens || 0) + 1.25 * (u.cache_creation_input_tokens || 0) + 0.1 * (u.cache_read_input_tokens || 0);
  return (inTok * p[0] + (u.output_tokens || 0) * p[1]) / 1e6;
}

http.createServer((req, res) => {
  const chunks = [];
  req.on('data', (c) => chunks.push(c));
  req.on('end', () => {
    const body = Buffer.concat(chunks);
    // Only POST /v1/messages, optionally with ?beta=true (Claude Code sends it). Anything else,
    // including /v1/messages/batches, other query strings, encoded characters or "..", is refused,
    // and the upstream request uses this normalized path, never req.url.
    const m = /^\/v1\/messages(\?beta=true)?$/.exec(req.url);
    const path = '/v1/messages';
    const upstreamPath = m ? path + (m[1] || '') : null;
    let model = null;
    try { model = JSON.parse(body.toString()).model; } catch {}
    const deny = (code, why) => { log({ url: req.url.slice(0, 200), model, denied: why }); res.writeHead(code, { 'content-type': 'application/json' }); res.end(JSON.stringify({ type: 'error', error: { type: 'permission_error', message: why } })); };
    if (req.method !== 'POST' || !upstreamPath) return deny(403, `blocked ${req.method} ${req.url.slice(0, 200)}`);
    if (!ALLOW.includes(modelKey(model))) return deny(403, `model not allowed: ${model}`);
    if (requests >= MAX_REQUESTS) return deny(429, 'request cap reached');
    if (usd >= MAX_USD) return deny(429, 'dollar cap reached');
    requests++;
    const headers = { ...req.headers };
    delete headers.host; delete headers['x-api-key']; delete headers.authorization; delete headers['content-length'];
    headers['x-api-key'] = KEY;
    headers['accept-encoding'] = 'identity'; // plain bytes, so usage can be read
    headers['content-length'] = body.length;
    const up = https.request({ host: 'api.anthropic.com', path: upstreamPath, method: 'POST', headers }, (r) => {
      res.writeHead(r.statusCode, r.headers);
      const usage = {};
      const take = (u) => { if (u) for (const [k, v] of Object.entries(u)) if (typeof v === 'number') usage[k] = Math.max(usage[k] || 0, v); };
      let buf = '';
      r.on('data', (c) => {
        res.write(c);
        buf += c.toString();
        // SSE: usage is in message_start (input + cache tokens) and message_delta (output tokens)
        let i;
        while ((i = buf.indexOf('\n')) >= 0) {
          const line = buf.slice(0, i); buf = buf.slice(i + 1);
          if (!line.startsWith('data: ')) continue;
          try { const ev = JSON.parse(line.slice(6)); take(ev.message?.usage); take(ev.usage); } catch {}
        }
      });
      r.on('end', () => {
        res.end();
        try { take(JSON.parse(buf).usage); } catch {} // non-streaming JSON body
        const c = cost(model, usage);
        usd += c;
        log({ path, model, status: r.statusCode, usage, usd: +c.toFixed(5), total_usd: +usd.toFixed(4), requests });
      });
    });
    up.on('error', (e) => { log({ path, model, error: e.message }); res.writeHead(502); res.end(); });
    up.end(body);
  });
}).listen(PORT, '127.0.0.1', () => log({ listening: PORT, max_usd: MAX_USD, max_requests: MAX_REQUESTS, models: ALLOW }));
