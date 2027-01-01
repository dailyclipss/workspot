const { sb, esc, clip, page, send, COLS, VISIBLE, SITE, STORE_BTNS, CATEGORIES, DISTRICTS, jobItems, linkList } = require('./_lib');

module.exports = async (req, res) => {
  try {
    const rows = await sb(`jobs?${VISIBLE}&select=${COLS}&order=created_at.desc&limit=100`);
    const items = jobItems(rows);
    const body = `<h1>Vakansiyalar və iş elanları</h1><p class="meta">Workspot Az-da yoxlamadan keçmiş aktiv vakansiyalar. Elanları xəritədə görmək üçün tətbiqi yüklə.</p>
${STORE_BTNS}<div class="card"><h2 style="margin-top:0;font-size:18px">Kateqoriyalar</h2>${linkList(CATEGORIES)}<h2 style="font-size:18px">Rayonlar və şəhərlər</h2>${linkList(DISTRICTS)}<p style="margin:14px 0 0"><a href="/elan-ver" style="color:#2c5ee9;font-weight:700">İşçi axtarırsan? Pulsuz elan ver →</a></p></div><ul class="list">${items || '<li>Hazırda aktiv elan yoxdur.</li>'}</ul>`;
    send(res, 200, page({
      title: 'Vakansiyalar və iş elanları | Workspot Az',
      desc: 'Azərbaycanda aktiv vakansiyalar və iş elanları. Yoxlamadan keçmiş elanları Workspot Az-da xəritədə gör.',
      canonical: `${SITE}/vakansiyalar`, body,
    }));
  } catch (e) {
    send(res, 502, page({ title: 'Xəta – Workspot Az', desc: 'Müvəqqəti xəta.', canonical: `${SITE}/vakansiyalar`, noindex: true, body: '<h1>Müvəqqəti xəta</h1>' }), 'no-store');
  }
};
