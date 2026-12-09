// Notes backend on Cloudflare Workers.
//   D1 (env.DB)     accounts, sessions, synced data, shared pages
//   R2 (env.MEDIA)  photos, stored by their SHA-256 hash
// The app reaches it through Vercel rewrites, so everything stays on the app's own address:
//   /api/account  create account, log in, log out
//   /api/sync     GET pull / PUT push the account's data (revision-checked)
//   /api/share    create, update or stop a shared page
//   /api/img      POST upload a JPEG / GET ?h=<hash> serve it
//   /s/<id>       the public, read-only page (server-rendered, no buttons, no scripts)

const PBKDF2_ITER = 100000;
const LOGIN_WINDOW = 15 * 60 * 1000;
const LOGIN_MAX = 8;

const enc = new TextEncoder();
const hex = (buf) => [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, '0')).join('');
const b64url = (bytes) => btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const randomId = (n) => b64url(crypto.getRandomValues(new Uint8Array(n)));
const sha256 = async (data) => hex(await crypto.subtle.digest('SHA-256', typeof data === 'string' ? enc.encode(data) : data));

async function hashPassword(password, salt, iter) {
  const key = await crypto.subtle.importKey('raw', enc.encode(password), 'PBKDF2', false, ['deriveBits']);
  const bits = await crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', salt: enc.encode(salt), iterations: iter }, key, 256);
  return hex(bits);
}

function sameText(a, b) {
  a = String(a); b = String(b);
  if (a.length !== b.length || !a.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

const json = (obj, status = 200) =>
  new Response(JSON.stringify(obj), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', 'x-content-type-options': 'nosniff' },
  });
const fail = (message, status = 400) => json({ error: message }, status);
class HttpError extends Error { constructor(m, s) { super(m); this.status = s; } }

async function readBody(request, max) {
  const len = Number(request.headers.get('content-length') || 0);
  if (len > max) throw new HttpError('That is too large to save.', 413);
  const text = await request.text();
  if (text.length > max) throw new HttpError('That is too large to save.', 413);
  try { return text ? JSON.parse(text) : {}; } catch { throw new HttpError('The request could not be read.', 400); }
}

function bearer(request) {
  const m = (request.headers.get('authorization') || '').match(/^Bearer\s+([A-Za-z0-9_-]{20,100})$/);
  return m ? m[1] : null;
}

async function userFor(request, env) {
  const t = bearer(request);
  if (!t) return null;
  const row = await env.DB.prepare('SELECT u FROM tokens WHERE h = ?').bind(await sha256(t)).first();
  return row ? row.u : null;
}

// ---------- accounts ----------
async function issueSession(env, u) {
  const token = randomId(32);
  await env.DB.prepare('INSERT INTO tokens (h, u, created) VALUES (?, ?, ?)').bind(await sha256(token), u, Date.now()).run();
  const d = await env.DB.prepare('SELECT rev FROM userdata WHERE u = ?').bind(u).first();
  return json({ username: u, token, rev: d ? d.rev : 0 });
}

async function account(request, env) {
  if (request.method !== 'POST') return fail('Use POST.', 405);
  const b = await readBody(request, 4096);

  if (b.action === 'logout') {
    const t = bearer(request);
    if (t) await env.DB.prepare('DELETE FROM tokens WHERE h = ?').bind(await sha256(t)).run();
    return json({ ok: true });
  }

  const u = String(b.username || '').trim().toLowerCase();
  const pw = String(b.password || '');
  if (!/^[a-z0-9_.-]{3,32}$/.test(u)) return fail('Usernames are 3 to 32 characters: letters, numbers, dots, dashes or underscores.');
  if (pw.length < 6) return fail('Passwords need at least 6 characters.');
  if (pw.length > 200) return fail('That password is too long.');

  if (b.action === 'register') {
    const salt = randomId(16);
    const hash = await hashPassword(pw, salt, PBKDF2_ITER);
    const r = await env.DB.prepare('INSERT OR IGNORE INTO accounts (u, salt, hash, iter, created) VALUES (?, ?, ?, ?, ?)')
      .bind(u, salt, hash, PBKDF2_ITER, Date.now()).run();
    if (!r.meta.changes) return fail('That username is taken. Try another.', 409);
    return issueSession(env, u);
  }

  if (b.action === 'login') {
    const now = Date.now();
    const rl = (await env.DB.prepare('SELECT n, t FROM ratelimit WHERE k = ?').bind('login:' + u).first()) || { n: 0, t: 0 };
    const recent = now - rl.t < LOGIN_WINDOW;
    if (recent && rl.n >= LOGIN_MAX) return fail('Too many wrong tries. Wait 15 minutes, then try again.', 429);
    const acct = await env.DB.prepare('SELECT salt, hash, iter FROM accounts WHERE u = ?').bind(u).first();
    // Hash even when the account doesn't exist, so timing doesn't reveal which usernames are taken.
    const hash = await hashPassword(pw, acct ? acct.salt : 'no-such-account', acct ? acct.iter : PBKDF2_ITER);
    if (!acct || !sameText(hash, acct.hash)) {
      await env.DB.prepare('INSERT INTO ratelimit (k, n, t) VALUES (?, ?, ?) ON CONFLICT(k) DO UPDATE SET n = excluded.n, t = excluded.t')
        .bind('login:' + u, (recent ? rl.n : 0) + 1, now).run();
      return fail('That username or password is wrong.', 401);
    }
    if (rl.n) await env.DB.prepare('DELETE FROM ratelimit WHERE k = ?').bind('login:' + u).run();
    return issueSession(env, u);
  }

  return fail('Unknown action.');
}

// ---------- sync ----------
async function sync(request, env) {
  const u = await userFor(request, env);
  if (!u) return fail('Log in again to keep syncing.', 401);

  if (request.method === 'GET') {
    const row = await env.DB.prepare('SELECT rev, at, data FROM userdata WHERE u = ?').bind(u).first();
    if (!row) return json({ rev: 0, at: 0, data: null });
    return new Response(`{"rev":${row.rev},"at":${row.at},"data":${row.data}}`, {
      headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' },
    });
  }

  if (request.method === 'PUT') {
    const b = await readBody(request, 1_800_000);
    if (!b.data || typeof b.data !== 'object' || !Array.isArray(b.data.items)) return fail('That data could not be saved.');
    const base = Number(b.baseRev) || 0;
    const now = Date.now();
    const data = JSON.stringify(b.data);
    let changes;
    if (base === 0) {
      changes = (await env.DB.prepare('INSERT OR IGNORE INTO userdata (u, rev, at, data) VALUES (?, 1, ?, ?)').bind(u, now, data).run()).meta.changes;
    } else {
      changes = (await env.DB.prepare('UPDATE userdata SET rev = rev + 1, at = ?, data = ? WHERE u = ? AND rev = ?').bind(now, data, u, base).run()).meta.changes;
    }
    if (!changes) {
      const row = await env.DB.prepare('SELECT rev, data FROM userdata WHERE u = ?').bind(u).first();
      return json({ conflict: true, rev: row ? row.rev : 0, data: row ? JSON.parse(row.data) : null }, 409);
    }
    return json({ rev: base + 1, at: now });
  }

  return fail('Use GET or PUT.', 405);
}

// ---------- shared pages ----------
const HEX = /^#[0-9a-fA-F]{6}$/;
const SHARE_ID = /^[A-Za-z0-9_-]{6,20}$/;

async function ownedShare(env, id, key) {
  if (!SHARE_ID.test(String(id || '')) || !key) return null;
  const row = await env.DB.prepare('SELECT id, key_hash, deleted FROM shares WHERE id = ?').bind(id).first();
  if (!row || row.deleted || !sameText(row.key_hash, await sha256(String(key)))) return null;
  return row;
}

async function share(request, env) {
  if (request.method !== 'POST') return fail('Use POST.', 405);
  const b = await readBody(request, 400_000);

  if (b.action === 'delete') {
    if (!(await ownedShare(env, b.id, b.key))) return fail('That shared page was not found.', 404);
    await env.DB.prepare('UPDATE shares SET deleted = 1, page = NULL, updated = ? WHERE id = ?').bind(Date.now(), b.id).run();
    return json({ ok: true });
  }
  if (b.action !== 'put') return fail('Unknown action.');

  const text = String(b.text || '');
  if (text.length > 200_000) return fail('This note is too long to share.');
  const theme = {};
  for (const k of ['bg', 'card', 'tx', 'tx2', 'ac']) theme[k] = b.theme && HEX.test(b.theme[k]) ? b.theme[k] : null;
  const page = JSON.stringify({
    title: String(b.title || '').slice(0, 120),
    theme,
    links: b.links !== false,
    text,
    photos: Array.isArray(b.photos) ? b.photos.filter((h) => /^[a-f0-9]{64}$/.test(h)).slice(0, 60) : [],
  });
  const now = Date.now();

  if (b.id) {
    if (!(await ownedShare(env, b.id, b.key))) return fail('That shared page was not found.', 404);
    await env.DB.prepare('UPDATE shares SET page = ?, updated = ? WHERE id = ?').bind(page, now, b.id).run();
    return json({ id: b.id, key: b.key });
  }

  const key = randomId(24);
  const keyHash = await sha256(key);
  for (let i = 0; i < 4; i++) {
    const id = randomId(6);
    const r = await env.DB.prepare('INSERT OR IGNORE INTO shares (id, key_hash, page, deleted, created, updated) VALUES (?, ?, ?, 0, ?, ?)')
      .bind(id, keyHash, page, now, now).run();
    if (r.meta.changes) return json({ id, key });
  }
  return fail('Could not create a link. Try again.', 500);
}

// ---------- photos ----------
async function img(request, env, url) {
  if (request.method === 'GET') {
    const h = url.searchParams.get('h') || '';
    if (!/^[a-f0-9]{64}$/.test(h)) return fail('Not found.', 404);
    const obj = await env.MEDIA.get(`img/${h}.jpg`);
    if (!obj) return fail('Not found.', 404);
    return new Response(obj.body, {
      headers: { 'content-type': 'image/jpeg', 'cache-control': 'public, max-age=31536000, immutable', 'x-content-type-options': 'nosniff' },
    });
  }
  if (request.method === 'POST') {
    const MAX = 4_000_000;
    if (Number(request.headers.get('content-length') || 0) > MAX) return fail('That photo is too large.', 413);
    const buf = new Uint8Array(await request.arrayBuffer());
    if (!buf.length || buf.length > MAX) return fail('That photo is too large.', 413);
    if (!(buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff)) return fail('Only JPEG photos can be uploaded.', 415);
    const h = await sha256(buf);
    const key = `img/${h}.jpg`;
    if (!(await env.MEDIA.head(key))) await env.MEDIA.put(key, buf, { httpMetadata: { contentType: 'image/jpeg' } });
    return json({ h });
  }
  return fail('Use GET or POST.', 405);
}

// ---------- public viewer ----------
const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

// Notes store links as [text](url). Bare web addresses are linked too.
export function renderText(text, links) {
  const re = /\[([^\]\n]{1,400})\]\(((?:https?:\/\/|mailto:|tel:)[^\s)]{1,2000})\)|(https?:\/\/[^\s<]{2,2000})/g;
  const a = (href, label) => (links ? `<a href="${esc(href)}" rel="noopener noreferrer nofollow">${esc(label)}</a>` : esc(label));
  let out = '', last = 0, m;
  while ((m = re.exec(text))) {
    out += esc(text.slice(last, m.index));
    if (m[1] !== undefined) out += a(m[2], m[1]);
    else {
      let u = m[3];
      const trail = u.match(/[.,!?;:)\]'"]+$/);
      if (trail) u = u.slice(0, -trail[0].length);
      out += a(u, u) + (trail ? esc(trail[0]) : '');
    }
    last = re.lastIndex;
  }
  return out + esc(text.slice(last));
}
const plain = (t) => t.replace(/\[([^\]\n]{1,400})\]\([^\s)]+\)/g, '$1');

function pageHtml({ title, body, theme, description, status = 200 }) {
  const t = { bg: '#101113', card: '#1a1b1e', tx: '#eeeef0', tx2: '#9b9da6', ac: '#94a6ff' };
  for (const k of Object.keys(t)) if (theme && theme[k]) t[k] = theme[k];
  const html = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="robots" content="noindex">
<meta name="theme-color" content="${esc(t.bg)}">
<title>${esc(title)}</title>
<meta property="og:title" content="${esc(title)}">
${description ? `<meta name="description" content="${esc(description)}">\n<meta property="og:description" content="${esc(description)}">` : ''}
<style>
:root{--bg:${t.bg};--card:${t.card};--tx:${t.tx};--tx2:${t.tx2};--ac:${t.ac};color-scheme:dark}
html{background:var(--bg)}
body{margin:0;background:var(--bg);color:var(--tx);font:17px/1.55 -apple-system,BlinkMacSystemFont,"SF Pro Text","Helvetica Neue",Arial,sans-serif;-webkit-text-size-adjust:100%}
main{max-width:640px;margin:0 auto;padding:max(32px,calc(env(safe-area-inset-top) + 16px)) max(20px,env(safe-area-inset-right)) max(48px,calc(env(safe-area-inset-bottom) + 24px)) max(20px,env(safe-area-inset-left))}
h1{font-size:28px;line-height:1.2;font-weight:600;letter-spacing:-.3px;margin:4px 0 18px;text-wrap:balance}
.t{white-space:pre-wrap;overflow-wrap:anywhere}
a{color:var(--ac);text-decoration:none}
a:active{opacity:.7}
.ph{display:grid;gap:10px;margin-top:24px}
.ph img{display:block;width:100%;height:auto;border-radius:14px;background:var(--card)}
.gone{color:var(--tx2);text-align:center;padding-top:30vh}
</style>
</head>
<body><main>${body}</main></body>
</html>`;
  return new Response(html, {
    status,
    headers: {
      'content-type': 'text/html; charset=utf-8',
      'cache-control': 'no-store',
      'x-content-type-options': 'nosniff',
      'referrer-policy': 'no-referrer',
      'content-security-policy': "default-src 'none'; img-src 'self'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
    },
  });
}

async function viewer(env, id) {
  const row = SHARE_ID.test(id) ? await env.DB.prepare('SELECT page, deleted FROM shares WHERE id = ?').bind(id).first() : null;
  if (!row || row.deleted || !row.page) {
    return pageHtml({ title: 'Page not available', body: '<p class="gone">This page isn’t shared anymore.</p>', status: 404 });
  }
  const p = JSON.parse(row.page);
  const text = String(p.text || '');
  const title = p.title || plain(text).trim().split('\n')[0].slice(0, 80) || 'Shared note';
  const photos = (p.photos || []).map((h) => `<img src="/api/img?h=${esc(h)}" alt="" loading="lazy" decoding="async">`).join('');
  const body =
    (p.title ? `<h1>${esc(p.title)}</h1>` : '') +
    (text.trim() ? `<div class="t">${renderText(text, p.links !== false)}</div>` : '') +
    (photos ? `<div class="ph">${photos}</div>` : '');
  return pageHtml({ title, body, theme: p.theme, description: plain(text).replace(/\s+/g, ' ').trim().slice(0, 160) });
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    try {
      const p = url.pathname;
      if (p === '/api/account') return await account(request, env);
      if (p === '/api/sync') return await sync(request, env);
      if (p === '/api/share') return await share(request, env);
      if (p === '/api/img') return await img(request, env, url);
      const m = p.match(/^\/s\/([^/]+)\/?$/);
      if (m) return await viewer(env, decodeURIComponent(m[1]));
      if (p === '/api/s') return await viewer(env, url.searchParams.get('id') || '');
      if (p === '/api/health') return json({ ok: true });
      return fail('Not found.', 404);
    } catch (e) {
      if (e instanceof HttpError) return fail(e.message, e.status);
      console.error(e);
      return fail('Something went wrong on the server. Try again in a moment.', 500);
    }
  },
};
