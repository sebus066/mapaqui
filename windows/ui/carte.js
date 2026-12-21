// Carte de fond, avec un cadre que l'on déplace et redimensionne directement.
'use strict';
const Carte = (() => {
  const adresse = fond => window.__TAURI__.core.convertFileSrc('', 'tuile') + `${fond}/{z}/{x}/{y}`;
  const lien = (site, t) => `<a href="#" data-site="${site}">${t}</a>`;
  const NS = 'http://www.w3.org/2000/svg';
  const osm = ['osm', "contributeurs OpenStreetMap"], cc = 'CC-BY-SA';
  const FONDS = {
    osm: { nom: 'OSM', detail: 'OSM, la carte classique', natif: 19, credit: `© ${lien(...osm)}` },
    topo: { nom: 'Topo', detail: 'Topo, sentiers et courbes de niveau', natif: 17, credit: `© ${lien(...osm)}, SRTM · Fond © ${lien('topo', 'OpenTopoMap')} (${cc})` },
    velo: { nom: 'Vélo', detail: 'Vélo, pistes et voies cyclables', natif: 19, credit: `© ${lien(...osm)} · Fond ${lien('velo', 'CyclOSM')}, hébergé par OpenStreetMap France` },
    ign: { nom: 'IGN', detail: 'IGN, le plan officiel (France)', natif: 18, credit: `© ${lien('ign', 'IGN, Géoplateforme')}` },
    satellite: { nom: 'Satellite', detail: 'Satellite', natif: 14, credit: `${lien('eox', 'Sentinel-2 cloudless')} par EOX, données Copernicus modifiées 2016` },
  };
  const BALISES = { hiking: 'Randonnée (GR, PR…)', cycling: 'Vélo (véloroutes)', mtb: 'VTT' };
  let coucheBalises, traits, morceaux, etapes = [], rondSurvol, gestes = {};
  let carte, couche, svg, etat = { zone: null, contours: null, actif: true, alerte: false }, changement = () => {};

  function ouvrir(z, f) {
    changement = f;
    carte = L.map('carte', { zoomControl: false, zoomSnap: .25, minZoom: 2, maxZoom: 19, worldCopyJump: false, attributionControl: false });
    L.control.attribution({ prefix: false }).addTo(carte);
    L.control.zoom({ position: 'bottomright', zoomInTitle: 'Rapprocher', zoomOutTitle: 'Éloigner' }).addTo(carte);
    svg = document.createElementNS(NS, 'svg');
    svg.id = 'cadre';
    document.querySelector('#carte').after(svg);
    carte.on('move zoom viewreset resize', dessiner);
    carte.on('click', e => { if (traits && !fermait) gestes.ajouter({ lat: e.latlng.lat, lon: L.Util.wrapNum(e.latlng.lng, [-180, 180], true), ele: null }); });
    // Un clic qui ferme un menu ne pose pas de point.
    let fermait = false;
    carte.getContainer().addEventListener('pointerdown', () => fermait = !!document.querySelector('#menu, #choix-fond:not([hidden])'), true);
    // Pendant l'animation du zoom, le cadre serait décalé : on l'efface un instant.
    carte.on('zoomanim', () => svg.style.opacity = 0);
    carte.on('zoomend moveend', () => { svg.style.opacity = 1; dessiner(); });
    new ResizeObserver(() => carte.invalidateSize()).observe(document.querySelector('#carte'));
    montrer(z, false);
  }
  function fond(f) {
    couche?.remove();
    couche = L.tileLayer(adresse(f), { maxZoom: 19, maxNativeZoom: FONDS[f].natif, zIndex: 1, attribution: FONDS[f].credit }).addTo(carte);
  }
  /** Itinéraires balisés par-dessus le fond ; `null` : aucun. */
  function balises(b) {
    coucheBalises?.remove();
    coucheBalises = b && L.tileLayer(adresse(b), { maxZoom: 19, maxNativeZoom: 17, zIndex: 2, attribution: `Itinéraires © ${lien('balises', 'Waymarked Trails')} (${cc})` }).addTo(carte);
  }

  // Tracé : le trait, puis les étapes que l'on glisse directement

  const ici = p => [p.lat, p.lon];
  function tracer(x) {
    if (!x) { traits?.forEach(l => l.remove()); morceaux?.remove(); etapes.forEach(e => e.remove()); survoler(null); traits = null; morceaux = null; etapes = []; carte.doubleClickZoom.enable(); carte.getContainer().classList.remove('dessin'); return; }
    if (!traits) {
      traits = [['#fff', 8], ['#c4007a', 4.5]].map(([color, weight]) => L.polyline([], { color, weight, opacity: 1, interactive: false }).addTo(carte));
      carte.doubleClickZoom.disable();
      carte.getContainer().classList.add('dessin');
    }
    traits.forEach(l => l.setLatLngs(x.points.map(ici)));
    // Pentes en couleur : le trait du tracé est remplacé par des morceaux de la couleur de leur pente.
    morceaux?.remove(); morceaux = null;
    traits[1].setStyle({ opacity: x.couleurs ? 0 : 1 });
    if (x.couleurs) {
      morceaux = L.layerGroup().addTo(carte);
      for (let d = 0, i = 1; i <= x.couleurs.length; i++) {
        if (i < x.couleurs.length && x.couleurs[i] === x.couleurs[d]) continue;
        L.polyline(x.points.slice(d, i + 1).map(ici), { color: x.couleurs[d], weight: 4.5, opacity: 1, interactive: false }).addTo(morceaux);
        d = i;
      }
    }
    etapes.forEach(e => e.remove());
    const n = x.etapes.length - 1;
    etapes = x.etapes.map((p, i) => {
      const r = i === 0 || i === n ? 8 : 6, nom = i === 0 ? 'Départ' : i === n ? 'Arrivée' : `Étape ${i}`;
      const e = L.marker(ici(p), { draggable: x.actif, keyboard: false, title: nom, zIndexOffset: i === 0 ? 1000 : 0, icon: L.divIcon({ className: 'etape' + (i === 0 ? ' depart' : i === n ? ' arrivee' : ''), iconSize: [2 * r, 2 * r] }) }).addTo(carte);
      e.on('dragend', () => { const q = e.getLatLng(); gestes.deplacer(i, { lat: q.lat, lon: q.lng, ele: null }); });
      e.on('contextmenu', ev => { if (x.actif) gestes.menu(i, ev.originalEvent.clientX, ev.originalEvent.clientY); });
      return e;
    });
  }
  function survoler(p) {
    rondSurvol?.remove();
    rondSurvol = p && L.circleMarker(ici(p), { radius: 7, color: '#fff', weight: 3, fillColor: '#0a63c9', fillOpacity: 1, interactive: false }).addTo(carte);
  }
  const bornes = z => [[z.sud, z.ouest], [z.nord, z.est]];
  const montrer = (z, anime = true) => carte.fitBounds(bornes(z), { paddingTopLeft: [70, 80], paddingBottomRight: [70, 80], animate: anime });
  const visible = () => { const b = carte.getBounds(); return { ouest: b.getWest(), est: b.getEast(), sud: b.getSouth(), nord: b.getNorth() }; };

  function regler(e) { Object.assign(etat, e); dessiner(); }

  function el(n, a, cl) { const x = document.createElementNS(NS, n); for (const k in a) x.setAttribute(k, a[k]); if (cl) x.setAttribute('class', cl); svg.append(x); return x; }

  function dessiner() {
    if (!carte) return;
    svg.replaceChildren();
    if (!etat.zone) return;
    const { x: l, y: h } = carte.getSize(), teinte = etat.alerte ? '#d92d20' : '#0a63c9', tout = `M0 0H${l}V${h}H0z`;
    if (etat.contours) {
      const d = etat.contours.filter(a => a.length > 2).map(a => 'M' + a.map(p => { const q = carte.latLngToContainerPoint([p[1], p[0]]); return q.x.toFixed(1) + ' ' + q.y.toFixed(1); }).join('L') + 'z').join('');
      el('path', { d: tout + d, fill: '#000', 'fill-opacity': .28, 'fill-rule': 'evenodd' });
      el('path', { d, fill: 'none', stroke: '#fff', 'stroke-width': 5, 'stroke-linejoin': 'round' });
      el('path', { d, fill: 'none', stroke: teinte, 'stroke-width': 2.5, 'stroke-linejoin': 'round' });
      return;
    }
    const a = carte.latLngToContainerPoint([etat.zone.nord, etat.zone.ouest]), b = carte.latLngToContainerPoint([etat.zone.sud, etat.zone.est]);
    el('path', { d: `${tout}M${a.x} ${a.y}H${b.x}V${b.y}H${a.x}z`, fill: '#000', 'fill-opacity': .28, 'fill-rule': 'evenodd' });
    const r = { x: a.x, y: a.y, width: Math.max(0, b.x - a.x), height: Math.max(0, b.y - a.y), rx: 4, fill: 'none' };
    el('rect', { ...r, stroke: '#fff', 'stroke-width': 5 });
    el('rect', { ...r, stroke: teinte, 'stroke-width': 2.5 });
    if (!etat.actif) return;
    for (const g of [1, 0]) for (const n of [1, 0]) {
      const x = g ? a.x : b.x, y = n ? a.y : b.y;
      el('circle', { cx: x, cy: y, r: 8, fill: '#fff', stroke: teinte, 'stroke-width': 3 });
      el('circle', { cx: x, cy: y, r: 16, fill: 'transparent', 'data-prise': `${g}${n}` }, 'poignee ' + (g === n ? 'no' : 'ne'));
    }
    // La poignée de déplacement est sur le bord haut, pour ne pas cacher le centre de la zone.
    const m = (a.x + b.x) / 2;
    el('circle', { cx: m, cy: a.y, r: 17, fill: teinte });
    el('path', { d: `M${m} ${a.y - 9}v18M${m - 9} ${a.y}h18m-3-3 3 3-3 3m-12 0-3-3 3-3m3-3 3-3 3 3m0 12-3 3-3-3`, fill: 'none', stroke: '#fff', 'stroke-width': 1.8, 'stroke-linecap': 'round', 'stroke-linejoin': 'round' });
    el('circle', { cx: m, cy: a.y, r: 20, fill: 'transparent', 'data-prise': 'centre' }, 'poignee centre');
  }

  addEventListener('pointerdown', e => {
    const prise = e.target.dataset?.prise;
    if (!prise || e.button) return;
    e.preventDefault();
    const z = etat.zone, no = carte.latLngToContainerPoint([z.nord, z.ouest]), se = carte.latLngToContainerPoint([z.sud, z.est]);
    const bouge = f => {
      const dx = f.clientX - e.clientX, dy = f.clientY - e.clientY;
      let [g, d, h, b] = [no.x, se.x, no.y, se.y];
      if (prise === 'centre') { g += dx; d += dx; h += dy; b += dy; }
      else {
        if (prise[0] === '1') g = Math.min(g + dx, d - 40); else d = Math.max(d + dx, g + 40);
        if (prise[1] === '1') h = Math.min(h + dy, b - 40); else b = Math.max(b + dy, h + 40);
      }
      const p = carte.containerPointToLatLng([g, h]), q = carte.containerPointToLatLng([d, b]);
      changement({ ouest: Math.max(-180, p.lng), nord: Math.min(85, p.lat), est: Math.min(180, q.lng), sud: Math.max(-85, q.lat) });
    };
    const fin = () => { removeEventListener('pointermove', bouge); removeEventListener('pointerup', fin); removeEventListener('pointercancel', fin); };
    addEventListener('pointermove', bouge); addEventListener('pointerup', fin); addEventListener('pointercancel', fin);
  });
  return { ouvrir, fond, balises, FONDS, BALISES, montrer, visible, regler, tracer, survoler, surTrace: g => gestes = g };
})();
