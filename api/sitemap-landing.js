const { sb, VISIBLE, SITE, CATEGORIES, DISTRICTS } = require('./_lib');

// Only category/district pages that currently have at least one visible job.
module.exports = async (req, res) => {
  try {
    const rows = await sb(`jobs?${VISIBLE}&select=category_id,district_id&limit=5000`);
    const cats = new Set(rows.map((r) => r.category_id).filter(Boolean));
    const dists = new Set(rows.map((r) => r.district_id).filter(Boolean));
    const today = new Date().toISOString().slice(0, 10);
    const urls = [...CATEGORIES.filter((c) => cats.has(c.id)), ...DISTRICTS.filter((d) => dists.has(d.id))]
      .map((x) => `<url><loc>${SITE}/vakansiyalar/${x.slug}</loc><lastmod>${today}</lastmod></url>`).join('');
    res.statusCode = 200;
    res.setHeader('Content-Type', 'application/xml; charset=utf-8');
    res.setHeader('Cache-Control', 'public, s-maxage=3600, stale-while-revalidate=86400');
    res.end(`<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">${urls}</urlset>`);
  } catch (e) {
    res.statusCode = 502; res.setHeader('Cache-Control', 'no-store'); res.end('error');
  }
};
