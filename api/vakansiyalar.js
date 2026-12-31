const { sb, esc, clip, page, send, COLS, VISIBLE, SITE, STORE_BTNS } = require('./_lib');

module.exports = async (req, res) => {
  try {
    const rows = await sb(`jobs?${VISIBLE}&select=${COLS}&order=created_at.desc&limit=100`);
    const items = rows.map((j) => `<li><a href="/is/${esc(j.id)}">${esc(clip(j.title, 80) || clip(j.business_name, 80))}</a><br><span class="meta">${esc(clip(j.business_name, 80))}${j.district ? ' · ' + esc(clip(j.district, 60)) : ''}${j.category ? ' · ' + esc(clip(j.category, 40)) : ''}</span></li>`).join('');
    const body = `<h1>Vakansiyalar və iş elanları</h1><p class="meta">Workspot Az-da yoxlamadan keçmiş aktiv vakansiyalar. Elanları xəritədə görmək üçün tətbiqi yüklə.</p>
${STORE_BTNS}<ul class="list">${items || '<li>Hazırda aktiv elan yoxdur.</li>'}</ul>`;
    send(res, 200, page({
      title: 'Vakansiyalar və iş elanları | Workspot Az',
      desc: 'Azərbaycanda aktiv vakansiyalar və iş elanları. Yoxlamadan keçmiş elanları Workspot Az-da xəritədə gör.',
      canonical: `${SITE}/vakansiyalar`, body,
    }));
  } catch (e) {
    send(res, 502, page({ title: 'Xəta – Workspot Az', desc: 'Müvəqqəti xəta.', canonical: `${SITE}/vakansiyalar`, noindex: true, body: '<h1>Müvəqqəti xəta</h1>' }), 'no-store');
  }
};
