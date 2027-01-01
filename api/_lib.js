// Shared helpers for the public, SEO-facing job pages.
// Only non-sensitive columns are ever read or rendered (no phone, no owner ids, no instagram).
const SB_URL = process.env.SUPABASE_URL || 'https://erlguuogmrgyhuhbecny.supabase.co';
// Public client (publishable) key, the same one that ships inside the mobile app.
const SB_KEY = process.env.SUPABASE_ANON_KEY || 'sb_publishable_r7vI6rcDqvnn5B8W259y9g_xGNjtcTQ';
const SITE = 'https://workspot.az';
const COLS = 'id,title,business_name,category,district,address,description,salary,salary_min,salary_max,salary_type,category_id,district_id,created_at,ad_status,status,has_vacancy';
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


// Reference data (same ids/slugs as supabase/migrations/20261110000000_categories_districts.sql).
const CATEGORIES = [
[1,'restoran-kafe','Restoran & Kafe'],[2,'ashpaz-metbex','Aşpaz / Mətbəx'],[3,'barista-bar','Barista / Bar'],[4,'satis','Satış məsləhətçisi'],
[5,'kassir','Kassir'],[6,'anbar','Anbar işçisi'],[7,'kuryer','Kuryer / Çatdırılma'],[8,'surucu','Sürücü'],[9,'temizlik','Təmizlik / Xadimə'],
[10,'muhafize','Mühafizə'],[11,'musteri-xidmetleri','Müştəri xidmətləri / Call center'],[12,'resepsn','Resepşn / Qəbul'],[13,'muhasib','Mühasib / Maliyyə'],
[14,'inzibati','İnzibati / Ofis meneceri'],[15,'hr','HR / İşə qəbul'],[16,'marketinq','Marketinq / SMM'],[17,'dizayn','Dizayn'],[18,'it','İT / Proqramlaşdırma'],
[19,'muhendis','Mühəndis / Texniki'],[20,'tikinti','Tikinti / Təmir'],[21,'usta','Usta'],[22,'avtoservis','Avtoservis / Mexanik'],[23,'istehsalat','İstehsalat / Zavod'],
[24,'otel-turizm','Otel / Turizm'],[25,'gozellik','Gözəllik (bərbər, manikür)'],[26,'tehsil','Təhsil / Müəllim'],[27,'sehiyye','Səhiyyə və Tibb'],[28,'huquq','Hüquq'],
[29,'kend-teserrufati','Kənd təsərrüfatı'],[30,'logistika','Logistika / Ekspedisiya'],[31,'idman','İdman & Sağlamlıq'],[32,'foto-video','Foto / Video / Kontent'],
[33,'tercume','Tərcümə'],[34,'baxici','Baxıcı / Dayə'],[35,'diger','Digər'],
].map(([id, slug, name]) => ({ id, slug, name }));
const DISTRICTS = [
[1,'binaqadi','Binəqədi'],[2,'qaradag','Qaradağ'],[3,'narimanov','Nərimanov'],[4,'nesimi','Nəsimi'],[5,'nizami','Nizami'],[6,'pirallahi','Pirallahı'],
[7,'sabunchu','Sabunçu'],[8,'sebail','Səbail'],[9,'suraxani','Suraxanı'],[10,'xetai','Xətai'],[11,'xezer','Xəzər'],[12,'yasamal','Yasamal'],
[13,'28-may','28 May'],[14,'genclik','Gənclik'],[15,'koroglu','Koroğlu'],[16,'icherisheher','İçərişəhər'],[17,'elmler','Elmlər'],
[18,'sumqayit','Sumqayıt'],[19,'xirdalan','Xırdalan'],[20,'abseron','Abşeron'],
].map(([id, slug, name]) => ({ id, slug, name }));

// "600–900 ₼ / ay", "750 ₼ / ay"; the bare text value gets the same treatment, "Razılaşma ilə" is kept.
function fmtSalary(j) {
  if (j.salary_type === 'negotiable') return '';
  const a = Number(j.salary_min) || 0, b = Number(j.salary_max) || 0;
  if (a && b && a !== b) return `${Math.min(a, b)}–${Math.max(a, b)} ₼ / ay`;
  if (a || b) return `${a || b} ₼ / ay`;
  const t = String(j.salary ?? '').trim();
  if (!t || /razılaşma/i.test(t)) return '';
  if (/^\d+([.,]\d+)?$/.test(t)) return `${t} ₼ / ay`;
  if (/^\d+\s*[-–]\s*\d+$/.test(t)) return `${t.replace(/\s*[-–]\s*/, '–')} ₼ / ay`;
  return clip(t, 60);
}

function jobItems(rows) {
  return rows.map((j) => {
    const sal = fmtSalary(j);
    return `<li><a href="/is/${esc(j.id)}">${esc(clip(j.title, 80) || clip(j.business_name, 80))}</a><br><span class="meta">${esc(clip(j.business_name, 80))}${j.district ? ' · ' + esc(clip(j.district, 60)) : ''}${j.category ? ' · ' + esc(clip(j.category, 40)) : ''}${sal ? ' · ' + esc(sal) : ''}</span></li>`;
  }).join('');
}

const linkList = (arr, prefix) => arr.map((x) => `<a href="/vakansiyalar/${x.slug}" style="display:inline-block;margin:4px 8px 4px 0;color:#2c5ee9;text-decoration:none">${esc(x.name)}</a>`).join('');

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

module.exports = { sb, esc, clip, isUuid, page, send, COLS, VISIBLE, SITE, STORE_BTNS, CATEGORIES, DISTRICTS, fmtSalary, jobItems, linkList };
