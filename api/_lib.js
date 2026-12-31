// Shared helpers for the public, SEO-facing job pages.
// Only non-sensitive columns are ever read or rendered (no phone, no owner ids, no instagram).
const SB_URL = process.env.SUPABASE_URL || 'https://erlguuogmrgyhuhbecny.supabase.co';
// Public client (publishable) key, the same one that ships inside the mobile app.
const SB_KEY = process.env.SUPABASE_ANON_KEY || 'sb_publishable_r7vI6rcDqvnn5B8W259y9g_xGNjtcTQ';
const SITE = 'https://workspot.az';
const COLS = 'id,title,business_name,category,district,address,description,salary,created_at,ad_status,status,has_vacancy';
// Same visibility rule as the map: approved/active listings that still have a vacancy.
const VISIBLE = 'or=(ad_status.in.(approved,active),status.in.(approved,active))&has_vacancy=eq.true';

async function sb(path) {
  const r = await fetch(`${SB_URL}/rest/v1/${path}`, {
    headers: { apikey: SB_KEY, Authorization: `Bearer ${SB_KEY}` },
  });
  if (!r.ok) throw new Error(`supabase ${r.status}`);
  return r.json();
}

const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const clip = (s, n) => { s = String(s ?? '').replace(/\s+/g, ' ').trim(); return s.length > n ? s.slice(0, n - 1).trimEnd() + '…' : s; };
const isUuid = (s) => /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(s || '');

const CSS = `*{box-sizing:border-box}body{font-family:Arial,Helvetica,sans-serif;margin:0;background:#f4f7ff;color:#14213d}
header{background:#2c5ee9;color:#fff;padding:14px 20px}header a{color:#fff;text-decoration:none;font-weight:700;font-size:20px}
main{max-width:760px;margin:0 auto;padding:24px 20px}h1{font-size:26px;margin:0 0 6px}.meta{color:#566;margin:0 0 18px}
.card{background:#fff;border-radius:14px;padding:18px 20px;margin:14px 0;box-shadow:0 2px 10px rgba(20,33,61,.08)}
dl{display:grid;grid-template-columns:120px 1fr;gap:8px 12px;margin:0}dt{color:#667}dd{margin:0}
.btns a{display:inline-block;margin:6px 8px 0 0;padding:12px 18px;border-radius:12px;background:#0a0a0f;color:#fff;text-decoration:none;font-weight:700}
.btns a.alt{background:#2c5ee9}ul.list{list-style:none;padding:0}ul.list li{background:#fff;border-radius:12px;padding:14px 16px;margin:10px 0;box-shadow:0 1px 6px rgba(20,33,61,.08)}
ul.list a{color:#2c5ee9;font-weight:700;text-decoration:none}footer{max-width:760px;margin:0 auto;padding:10px 20px 40px;color:#667;font-size:14px}footer a{color:#667;margin-right:14px}`;

function page({ title, desc, canonical, body, jsonld, noindex }) {
  return `<!DOCTYPE html>
<html lang="az"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>${esc(title)}</title>
<meta name="description" content="${esc(desc)}">
<link rel="canonical" href="${esc(canonical)}">
<meta name="robots" content="${noindex ? 'noindex, follow' : 'index, follow, max-image-preview:large'}">
<meta property="og:type" content="website"><meta property="og:site_name" content="Workspot Az"><meta property="og:locale" content="az_AZ">
<meta property="og:title" content="${esc(title)}"><meta property="og:description" content="${esc(desc)}"><meta property="og:url" content="${esc(canonical)}">
<meta property="og:image" content="${SITE}/icons/Icon-512.png"><meta name="twitter:card" content="summary">
<link rel="icon" type="image/png" href="/favicon.png"><link rel="apple-touch-icon" href="/apple-touch-icon.png">
${jsonld ? `<script type="application/ld+json">${JSON.stringify(jsonld).replace(/</g, '\\u003c')}</script>` : ''}
<script>window.va=window.va||function(){(window.vaq=window.vaq||[]).push(arguments);};</script><script defer src="/_vercel/insights/script.js"></script>
<style>${CSS}</style></head><body>
<header><a href="/">Workspot Az</a></header>
<main>${body}</main>
<footer><a href="/vakansiyalar">Vakansiyalar</a><a href="/about">Haqqımızda</a><a href="/contact">Əlaqə</a><a href="/privacy">Məxfilik</a><a href="/terms">Şərtlər</a></footer>
</body></html>`;
}

const STORE_BTNS = `<div class="btns"><a href="https://apps.apple.com/app/id6825255578" rel="noopener">App Store</a><a href="https://play.google.com/store/apps/details?id=az.workspot.app" rel="noopener">Google Play</a><a class="alt" href="/">Veb versiyada aç</a></div>`;

function send(res, status, html, cache) {
  res.statusCode = status;
  res.setHeader('Content-Type', 'text/html; charset=utf-8');
  res.setHeader('Cache-Control', cache || 'public, s-maxage=1800, stale-while-revalidate=86400');
  res.end(html);
}

module.exports = { sb, esc, clip, isUuid, page, send, COLS, VISIBLE, SITE, STORE_BTNS };
