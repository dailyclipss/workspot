const { sb, esc, page, send, COLS, VISIBLE, SITE, STORE_BTNS, CATEGORIES, DISTRICTS, jobItems, linkList } = require('./_lib');

// /vakansiyalar/:slug  ->  category page or district page (slugs never collide).
module.exports = async (req, res) => {
  const slug = String((req.query && req.query.slug) || '').toLowerCase();
  const cat = CATEGORIES.find((c) => c.slug === slug);
  const dis = DISTRICTS.find((d) => d.slug === slug);
  const ref = cat || dis;
  if (!ref) {
    return send(res, 404, page({
      title: 'Səhifə tapılmadı – Workspot Az', desc: 'Belə bölmə yoxdur.', canonical: `${SITE}/vakansiyalar`, noindex: true,
      body: `<h1>Səhifə tapılmadı</h1><div class="card"><a href="/vakansiyalar">Bütün vakansiyalara bax</a></div>`,
    }), 'public, s-maxage=300');
  }
  const canonical = `${SITE}/vakansiyalar/${ref.slug}`;
  try {
    const col = cat ? 'category_id' : 'district_id';
    const rows = await sb(`jobs?${VISIBLE}&${col}=eq.${ref.id}&select=${COLS}&order=created_at.desc&limit=100`);
    const h1 = cat ? `${ref.name} vakansiyaları` : `${ref.name} – iş elanları və vakansiyalar`;
    const intro = cat
      ? `Azərbaycanda «${ref.name}» sahəsi üzrə aktiv vakansiyalar. Elanlar yoxlamadan keçir, xəritədə görünür.`
      : `${ref.name} ərazisində aktiv iş elanları və vakansiyalar. Elanları xəritədə yaxınlıqda gör.`;
    const title = cat ? `${ref.name} vakansiyaları – Azərbaycan | Workspot Az` : `${ref.name} iş elanları və vakansiyalar | Workspot Az`;
    const desc = `${intro} ${rows.length ? rows.length + ' aktiv elan.' : ''}`.trim().slice(0, 158);
    const others = cat ? linkList(CATEGORIES.filter((c) => c.id !== ref.id)) : linkList(DISTRICTS.filter((d) => d.id !== ref.id));
    const body = `<h1>${esc(h1)}</h1><p class="meta">${esc(intro)}</p>${STORE_BTNS}
<ul class="list">${rows.length ? jobItems(rows) : '<li>Bu bölmədə hazırda aktiv elan yoxdur. <a href="/elan-ver">Birinci elanı sən ver</a>.</li>'}</ul>
<div class="card"><h2 style="margin-top:0;font-size:18px">${cat ? 'Digər kateqoriyalar' : 'Digər rayonlar'}</h2>${others}<p style="margin:14px 0 0"><a href="/vakansiyalar">← Bütün vakansiyalar</a></p></div>`;
    // Empty pages stay out of the index (thin content).
    send(res, 200, page({ title, desc, canonical, body, noindex: rows.length === 0 }));
  } catch (e) {
    send(res, 502, page({ title: 'Xəta – Workspot Az', desc: 'Müvəqqəti xəta.', canonical, noindex: true, body: '<h1>Müvəqqəti xəta</h1><p>Bir az sonra yenidən yoxla.</p>' }), 'no-store');
  }
};
