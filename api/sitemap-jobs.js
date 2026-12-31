const { sb, SITE, VISIBLE } = require('./_lib');

module.exports = async (req, res) => {
  try {
    const rows = await sb(`jobs?${VISIBLE}&select=id,created_at&order=created_at.desc&limit=5000`);
    const xml = `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n` +
      
      rows.map((j) => `  <url><loc>${SITE}/is/${j.id}</loc>${j.created_at ? `<lastmod>${String(j.created_at).slice(0, 10)}</lastmod>` : ''}</url>`).join('\n') + `\n</urlset>\n`;
    res.statusCode = 200;
    res.setHeader('Content-Type', 'application/xml; charset=utf-8');
    res.setHeader('Cache-Control', 'public, s-maxage=1800, stale-while-revalidate=86400');
    res.end(xml);
  } catch (e) {
    res.statusCode = 502; res.setHeader('Cache-Control', 'no-store'); res.end('error');
  }
};
