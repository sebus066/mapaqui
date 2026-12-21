// Paysage type dessiné avec les couleurs du thème : montre le style, pas la zone réelle. Même dessin que `Apercu.swift`.
'use strict';
function dessinerPaysage(canvas, t, o) {
  const c = canvas.getContext('2d'), l = canvas.width, a = e => o.affiches.includes(e), k = 200 / 230;
  c.setTransform(l / 200, 0, 0, l / 200, 0, 0);
  c.clearRect(0, 0, 200, 200);
  const milieu = (p, q) => [(p[0] + q[0]) / 2, (p[1] + q[1]) / 2];
  const trace = (p, ferme) => {
    const q = new Path2D();
    if (ferme) {
      q.moveTo(...milieu(p[p.length - 1], p[0]));
      p.forEach((x, i) => q.quadraticCurveTo(...x, ...milieu(x, p[(i + 1) % p.length])));
      q.closePath();
    } else {
      q.moveTo(...p[0]);
      for (let i = 1; i < p.length - 1; i++) q.quadraticCurveTo(...p[i], ...(i === p.length - 2 ? p[i + 1] : milieu(p[i], p[i + 1])));
    }
    return q;
  };
  const plein = (p, f) => { c.fillStyle = f; c.fill(trace(p, true)); };
  const trait = (q, f, e, tirets = [], bout = 'butt') => { c.strokeStyle = f; c.lineWidth = e * k; c.setLineDash(tirets); c.lineCap = bout; c.stroke(q); };
  c.fillStyle = t.fond; c.fillRect(0, 0, 200, 200);
  if (a('nature')) {
    plein([[-20, -20], [120, -20], [130, 40], [90, 80], [40, 70], [-20, 100]], t.foret);
    plein([[110, 10], [220, -10], [220, 80], [150, 75]], t.broussaille);
    plein([[-10, 130], [60, 120], [80, 170], [40, 220], [-20, 210]], t.culture);
  }
  plein([[110, 120], [170, 112], [190, 150], [150, 172], [108, 160]], t.bati);
  if (o.courbes) for (let i = 0; i < 6; i++) {
    const r = i * 11 + 9, m = i === 2 || i === 5;
    trait(trace([[62 - r, 42], [58 - r * .6, 42 - r * .8], [66 + r * .5, 38 - r * .9], [70 + r * 1.2, 40], [64 + r * .8, 46 + r * .8], [52 - r * .4, 44 + r * .7]], true), m ? t.courbeMaitresse : t.courbe, m ? 1.6 : .9);
  }
  trait(trace([[210, 60], [160, 88], [120, 92], [84, 112], [70, 150], [90, 210]]), t.coursEau, 3);
  plein([[20, 150], [42, 142], [54, 156], [36, 168], [18, 164]], t.eau);
  const route = (p, f, e) => { const q = trace(p); trait(q, t.bordRoute, e + 2, [], 'round'); trait(q, f, e, [], 'round'); };
  const r = t.epaisRoute, principale = [[-10, 118], [50, 112], [100, 132], [150, 104], [210, 108]];
  route([[118, 150], [150, 140], [186, 146]], t.petiteRoute, r - 2);
  route([[146, 118], [150, 140], [142, 168]], t.petiteRoute, r - 2);
  route(principale, t.route, r);
  route([[100, 210], [128, 176], [170, 180], [210, 164]], t.grandeRoute, r);
  c.fillStyle = t.batiment;
  if (a('batiments')) for (const [x, y] of [[124, 128], [134, 127], [158, 124], [168, 130], [124, 156], [158, 152], [168, 154]]) c.fillRect(x, y, 6, 5);
  trait(trace([[100, 132], [108, 100], [140, 60], [190, 30]]), t.piste, 2.6, [10, 3]);
  if (a('cyclables')) trait(trace([[186, 146], [180, 170], [196, 210]]), t.cyclable, t.epaisSentier + 1, [11, 2]);
  const chemin = trace([[50, 112], [30, 84], [44, 60], [62, 42], [96, 34], [128, 70]]);
  if (a('balises')) trait(chemin, t.sombre ? '#FF6FC8' : '#C4007A', t.epaisSentier + 2, [10, 6]);
  if (a('veloroutes')) trait(trace(principale), t.sombre ? '#4FC3FF' : '#0069C8', t.epaisSentier + 2, [10, 6]);
  if (a('sentiers') && !a('balises')) trait(chemin, t.sentier, t.epaisSentier, [5, 3]);
  c.textAlign = 'center'; c.textBaseline = 'middle';
  if (a('sommets')) {
    c.fillStyle = t.courbeMaitresse;
    c.fill(new Path2D('M62 34 68 44 56 44z'));
    c.fillStyle = t.texte; c.font = '600 9px "Segoe UI", system-ui'; c.fillText('Pech 913', 84, 26);
  }
  c.fillStyle = t.texte; c.font = '700 11px "Segoe UI", system-ui'; c.fillText('Village', 146, 162);
}
