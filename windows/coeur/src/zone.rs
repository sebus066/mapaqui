use serde::{Deserialize, Serialize};
use std::f64::consts::PI;

/// Rectangle géographique, en degrés.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct Zone { pub ouest: f64, pub sud: f64, pub est: f64, pub nord: f64 }

impl Zone {
    pub const SURFACE_MAX: f64 = 600.0;
    pub fn new(ouest: f64, sud: f64, est: f64, nord: f64) -> Self {
        Zone { ouest: ouest.min(est), sud: sud.min(nord), est: ouest.max(est), nord: sud.max(nord) }
    }
    pub fn largeur_km(&self) -> f64 { (self.est - self.ouest) * 111.32 * ((self.nord + self.sud) / 2.0 * PI / 180.0).cos() }
    pub fn hauteur_km(&self) -> f64 { (self.nord - self.sud) * 110.57 }
    pub fn surface_km2(&self) -> f64 { self.largeur_km() * self.hauteur_km() }

    /// Vrai si le rectangle rencontre l'un de ces polygones (anneaux [longitude, latitude]).
    pub fn touche(&self, anneaux: &[Vec<[f64; 2]>]) -> bool {
        for a in anneaux.iter().filter(|a| a.len() > 2) {
            let mut dedans = false; // coin sud-ouest dans le polygone
            let mut p = a[a.len() - 1];
            for &q in a {
                if self.coupe(p, q) { return true }
                if (p[1] > self.sud) != (q[1] > self.sud) && self.ouest < (q[0] - p[0]) * (self.sud - p[1]) / (q[1] - p[1]) + p[0] { dedans = !dedans }
                p = q;
            }
            if dedans { return true }
        }
        false
    }

    /// Le segment passe-t-il dans le rectangle ? (Liang-Barsky)
    fn coupe(&self, p: [f64; 2], q: [f64; 2]) -> bool {
        let (mut debut, mut fin) = (0.0f64, 1.0f64);
        let (dx, dy) = (q[0] - p[0], q[1] - p[1]);
        for (d, e) in [(-dx, p[0] - self.ouest), (dx, self.est - p[0]), (-dy, p[1] - self.sud), (dy, self.nord - p[1])] {
            if d == 0.0 { if e < 0.0 { return false } } else if d < 0.0 { debut = debut.max(e / d) } else { fin = fin.min(e / d) }
        }
        debut <= fin
    }

    /// Découpe en morceaux d'au plus `pas` degrés de côté.
    pub fn morceaux(&self, pas: f64) -> Vec<Zone> {
        let nx = ((self.est - self.ouest) / pas).ceil().max(1.0) as usize;
        let ny = ((self.nord - self.sud) / pas).ceil().max(1.0) as usize;
        let (dx, dy) = ((self.est - self.ouest) / nx as f64, (self.nord - self.sud) / ny as f64);
        (0..ny).flat_map(|j| (0..nx).map(move |i| (i, j))).map(|(i, j)| {
            let (o, s) = (self.ouest + i as f64 * dx, self.sud + j as f64 * dy);
            Zone::new(o, s, o + dx, s + dy)
        }).collect()
    }
}

#[cfg(test)]
mod essais {
    use super::*;
    #[test]
    fn rectangle_et_polygone() {
        let carre = vec![vec![[0.0, 0.0], [10.0, 0.0], [10.0, 10.0], [0.0, 10.0]]];
        assert!(Zone::new(4.0, 4.0, 5.0, 5.0).touche(&carre)); // dedans
        assert!(Zone::new(-5.0, -5.0, 15.0, 15.0).touche(&carre)); // autour
        assert!(Zone::new(9.0, 9.0, 12.0, 12.0).touche(&carre)); // à cheval
        assert!(!Zone::new(11.0, 11.0, 12.0, 12.0).touche(&carre));
    }
    #[test]
    fn decoupe() {
        let m = Zone::new(2.44, 42.765, 2.565, 42.855).morceaux(0.065);
        assert_eq!(m.len(), 4);
        assert!((m[3].est - 2.565).abs() < 1e-9 && (m[3].nord - 42.855).abs() < 1e-9);
    }
}
