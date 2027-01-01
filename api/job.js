const { sb, esc, clip, isUuid, page, send, COLS, VISIBLE, SITE, STORE_BTNS, fmtSalary } = require('./_lib');

module.exports = async (req, res) => {
  const id = String((req.query && req.query.id) || '');
  const notFound = () => send(res, 404, page({
    title: 'Elan tapılmadı – Workspot Az', desc: 'Bu elan artıq aktiv deyil.', canonical: `${SITE}/vakansiyalar`, noindex: true,
    body: `<h1>Elan tapılmadı</h1><p class="meta">Bu elan silinib və ya artıq aktiv deyil.</p><div class="card"><a href="/vakansiyalar">Aktiv vakansiyalara bax</a></div>${STORE_BTNS}`,
  }), 'public, s-maxage=300');
  if (!isUuid(id)) return notFound();
  try {
    const rows = await sb(`jobs?id=eq.${id}&${VISIBLE}&select=${COLS}&limit=1`);
    const j = rows[0];
    if (!j) return notFound();
    const name = clip(j.business_name, 80) || 'Elan';
    const title = clip(j.title, 80) || name;
    const where = [j.district, j.address].map((x) => clip(x, 120)).filter(Boolean);
    const desc = clip(`${title} – ${name}${j.district ? ', ' + j.district : ''}. Vakansiya Workspot Az-da. Ətraflı məlumat və müraciət üçün tətbiqi yüklə.`, 155);
    const url = `${SITE}/is/${id}`;
    const jsonld = {
      '@context': 'https://schema.org', '@type': 'JobPosting', title,
      description: `<p>${esc(clip(j.description, 3000) || title)}</p>`,
      datePosted: String(j.created_at || '').slice(0, 10) || undefined,
      hiringOrganization: { '@type': 'Organization', name },
      jobLocation: { '@type': 'Place', address: { '@type': 'PostalAddress', streetAddress: clip(j.address, 160) || undefined, addressLocality: clip(j.district, 80) || undefined, addressCountry: 'AZ' } },
      directApply: false, url,
    };
    const lo = Number(j.salary_min) || 0, hi = Number(j.salary_max) || 0;
    if (j.salary_type !== 'negotiable' && (lo || hi)) {
      const v = lo && hi && lo !== hi ? { '@type': 'QuantitativeValue', minValue: Math.min(lo, hi), maxValue: Math.max(lo, hi), unitText: 'MONTH' } : { '@type': 'QuantitativeValue', value: lo || hi, unitText: 'MONTH' };
      jsonld.baseSalary = { '@type': 'MonetaryAmount', currency: 'AZN', value: v };
    }
    const body = `<h1>${esc(title)}</h1><p class="meta">${esc(name)}${j.category ? ' · ' + esc(j.category) : ''}</p>
<div class="card"><dl>
<dt>Şirkət</dt><dd>${esc(name)}</dd>
${j.category ? `<dt>Kateqoriya</dt><dd>${esc(j.category)}</dd>` : ''}
${where.length ? `<dt>Yer</dt><dd>${esc(where.join(', '))}</dd>` : ''}
${fmtSalary(j) ? `<dt>Maaş</dt><dd>${esc(fmtSalary(j))}</dd>` : ''}
</dl></div>
${j.description ? `<div class="card"><h2 style="margin-top:0;font-size:18px">Təsvir</h2><p style="white-space:pre-line;margin:0">${esc(clip(j.description, 3000))}</p></div>` : ''}
<div class="card"><strong>Müraciət etmək və əlaqə üçün Workspot Az tətbiqini yüklə</strong><p class="meta" style="margin:6px 0 0">Elan xəritədə görünür, əlaqə məlumatları tətbiqdədir.</p>${STORE_BTNS}</div>
<p><a href="/vakansiyalar">← Bütün vakansiyalar</a></p>`;
    send(res, 200, page({ title: `${title} – ${name} | Workspot Az`, desc, canonical: url, body, jsonld }));
  } catch (e) {
    send(res, 502, page({ title: 'Xəta – Workspot Az', desc: 'Müvəqqəti xəta.', canonical: `${SITE}/vakansiyalar`, noindex: true, body: '<h1>Müvəqqəti xəta</h1><p>Bir az sonra yenidən yoxla.</p>' }), 'no-store');
  }
};
