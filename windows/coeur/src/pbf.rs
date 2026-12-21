//! Écrit des courbes au format PBF d'OpenStreetMap. Un fichier PBF est une suite de blocs indépendants :
//! ceux-ci s'ajoutent donc simplement à la fin d'un morceau de carte existant.
use crate::relief::Courbe;
use std::io::Write;

#[derive(Default)]
struct Tampon(Vec<u8>);
impl Tampon {
    fn varint(&mut self, mut v: u64) {
        while v > 127 { self.0.push((v & 127) as u8 | 128); v >>= 7 }
        self.0.push(v as u8);
    }
    fn signe(&mut self, v: i64) { self.varint(((v << 1) ^ (v >> 63)) as u64) }
    fn entier(&mut self, champ: u64, v: u64) { self.varint(champ << 3); self.varint(v) }
    fn octets(&mut self, champ: u64, o: &[u8]) { self.varint(champ << 3 | 2); self.varint(o.len() as u64); self.0.extend_from_slice(o) }
}

pub fn blocs(courbes: &[Courbe]) -> std::io::Result<Vec<u8>> {
    let mut sortie = Vec::new();
    // Tous les points d'abord, puis les lignes : mkgmap lit dans cet ordre.
    let premier: i64 = 90_000_000_000;
    let points: Vec<(f64, f64)> = courbes.iter().flat_map(|c| c.points.iter().copied()).collect();
    for (lot, pts) in points.chunks(8000).enumerate() {
        let (mut ids, mut lats, mut lons) = (Tampon::default(), Tampon::default(), Tampon::default());
        let (mut p_id, mut p_lat, mut p_lon) = (0i64, 0i64, 0i64);
        for (i, &(lon, lat)) in pts.iter().enumerate() {
            let (id, la, lo) = (premier + (lot * 8000 + i) as i64, (lat * 1e7).round() as i64, (lon * 1e7).round() as i64);
            ids.signe(id - p_id); lats.signe(la - p_lat); lons.signe(lo - p_lon);
            (p_id, p_lat, p_lon) = (id, la, lo);
        }
        let mut dense = Tampon::default();
        dense.octets(1, &ids.0); dense.octets(8, &lats.0); dense.octets(9, &lons.0);
        let mut groupe = Tampon::default();
        groupe.octets(2, &dense.0);
        bloc(&mut sortie, &["".into()], &groupe.0)?;
    }
    let mut noeud = premier;
    for (lot, cs) in courbes.chunks(2000).enumerate() {
        let mut textes: Vec<String> = ["", "ele", "contour", "elevation", "contour_ext"].map(String::from).to_vec();
        fn t(textes: &mut Vec<String>, s: String) -> u64 {
            // Les cinq premiers textes sont fixes ; une valeur n'est jamais confondue avec eux.
            if let Some(r) = textes[5..].iter().position(|x| *x == s) { return r as u64 + 5 }
            textes.push(s);
            textes.len() as u64 - 1
        }
        let mut groupe = Tampon::default();
        for (i, c) in cs.iter().enumerate() {
            let (mut cles, mut vals, mut refs, mut chemin) = (Tampon::default(), Tampon::default(), Tampon::default(), Tampon::default());
            cles.varint(1); vals.varint(t(&mut textes, c.ele.to_string()));
            cles.varint(2); vals.varint(3);
            cles.varint(4); vals.varint(t(&mut textes, format!("elevation_{}", c.genre)));
            let mut avant = 0;
            for _ in &c.points { refs.signe(noeud - avant); avant = noeud; noeud += 1 }
            chemin.entier(1, 9_000_000_000 + (lot * 2000 + i) as u64);
            chemin.octets(2, &cles.0); chemin.octets(3, &vals.0); chemin.octets(8, &refs.0);
            groupe.octets(3, &chemin.0);
        }
        bloc(&mut sortie, &textes, &groupe.0)?;
    }
    Ok(sortie)
}

fn bloc(sortie: &mut Vec<u8>, textes: &[String], groupe: &[u8]) -> std::io::Result<()> {
    let mut table = Tampon::default();
    for s in textes { table.octets(1, s.as_bytes()) }
    let mut primitif = Tampon::default();
    primitif.octets(1, &table.0); primitif.octets(2, groupe);
    let mut z = flate2::write::ZlibEncoder::new(Vec::new(), flate2::Compression::default());
    z.write_all(&primitif.0)?;
    let mut blob = Tampon::default();
    blob.entier(2, primitif.0.len() as u64); blob.octets(3, &z.finish()?);
    let mut tete = Tampon::default();
    tete.octets(1, b"OSMData"); tete.entier(3, blob.0.len() as u64);
    sortie.extend_from_slice(&(tete.0.len() as u32).to_be_bytes());
    sortie.extend_from_slice(&tete.0);
    sortie.extend_from_slice(&blob.0);
    Ok(())
}
