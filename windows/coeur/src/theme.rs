use crate::{options::{Element, Options}, Res, Souci};
use serde::Serialize;
use std::fmt::Write as _;
use std::path::Path;

/// Couleurs d'une carte. Mêmes valeurs que `Theme.swift` ; le même thème sert à l'aperçu et au fichier envoyé.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Theme {
    pub id: &'static str, pub nom: &'static str, pub resume: &'static str, pub fond: &'static str, pub foret: &'static str, pub broussaille: &'static str, pub prairie: &'static str, pub culture: &'static str, pub bati: &'static str, pub batiment: &'static str, pub eau: &'static str, pub cours_eau: &'static str, pub courbe: &'static str, pub courbe_maitresse: &'static str, pub sentier: &'static str, pub piste: &'static str, pub cyclable: &'static str, pub grande_route: &'static str, pub route: &'static str, pub petite_route: &'static str, pub bord_route: &'static str, pub texte: &'static str, pub repere: &'static str,
    pub sombre: bool,
    /// Épaisseurs en pixels sur l'écran de la montre.
    pub epais_sentier: usize, pub epais_route: usize,
}

pub const THEMES: [Theme; 4] = [
    Theme { id: "rando", nom: "Rando", resume: "Relief lisible, sentiers bien rouges", sombre: false, fond: "#FBF8EF", foret: "#C5DFB0", broussaille: "#DCE6BE", prairie: "#EAF1D3", culture: "#F3EBCF", bati: "#E9E0D6", batiment: "#A8998A", eau: "#8CC8EA", cours_eau: "#2F8CC8", courbe: "#D9B48A", courbe_maitresse: "#B07A3E", sentier: "#D3221F", piste: "#8A5A2B", cyclable: "#7A3CC2", grande_route: "#F08A3C", route: "#FFD467", petite_route: "#FFFFFF", bord_route: "#7D7468", texte: "#2B2621", repere: "#1F6FB2", epais_sentier: 3, epais_route: 6 },
    Theme { id: "trail", nom: "Trail", resume: "Contraste fort, lisible en courant", sombre: false, fond: "#FFFFFF", foret: "#D3EBC2", broussaille: "#E9F2DA", prairie: "#F5F9EC", culture: "#FFFFFF", bati: "#ECECEC", batiment: "#9A9A9A", eau: "#7CC4F5", cours_eau: "#0A7ACC", courbe: "#E2C9AC", courbe_maitresse: "#BC8A55", sentier: "#E0004D", piste: "#5B3414", cyclable: "#6A1FD0", grande_route: "#FF9A3D", route: "#FFE08A", petite_route: "#FFFFFF", bord_route: "#555555", texte: "#000000", repere: "#0A5FB0", epais_sentier: 4, epais_route: 6 },
    Theme { id: "velo", nom: "Vélo", resume: "Routes et pistes cyclables en avant", sombre: false, fond: "#F6F6F2", foret: "#D6E8CB", broussaille: "#E4EDDA", prairie: "#EEF4E6", culture: "#F4F1E4", bati: "#E4E1E6", batiment: "#B3AEB8", eau: "#9BD0F0", cours_eau: "#4A9FD4", courbe: "#E6D8C6", courbe_maitresse: "#CDB28F", sentier: "#A9745B", piste: "#94632F", cyclable: "#0E8F5B", grande_route: "#E5533D", route: "#FFB84A", petite_route: "#FFFFFF", bord_route: "#6A6670", texte: "#222222", repere: "#7A2FB5", epais_sentier: 2, epais_route: 8 },
    Theme { id: "nuit", nom: "Nuit", resume: "Fond noir, doux pour les yeux", sombre: true, fond: "#000000", foret: "#0E2416", broussaille: "#141F12", prairie: "#10180E", culture: "#17150C", bati: "#1E1E24", batiment: "#4A4A55", eau: "#0B3A5E", cours_eau: "#2C8FD6", courbe: "#4A3823", courbe_maitresse: "#8A6535", sentier: "#FF5A4F", piste: "#D99A52", cyclable: "#B98CFF", grande_route: "#FF9B45", route: "#E8C55A", petite_route: "#C9CDD6", bord_route: "#26262C", texte: "#F2F2F2", repere: "#5BB8FF", epais_sentier: 3, epais_route: 6 },
];

/// Écrit dans `dossier` le style mkgmap (`style/`, règles) et le fichier TYP (`theme.txt`, dessin) correspondant au thème.
pub fn ecrire(theme: &Theme, o: &Options, modele: &Path, dossier: &Path, famille: u32) -> Res<()> {
    use Element::*;
    let style = dossier.join("style");
    copier_dossier(modele, &style)?;
    changer(&style.join("polygons"), |t| {
        if !o.a(Batiments) { remplacer(t, "building=* & building!=no [0x13 resolution 24]", "")? }
        if !o.a(Nature) {
            remplacer(t, "aeroway=airport [0x07", "\
landuse=forest | landuse=wood | landuse=farm | landuse=farmland | landuse=farmyard | landuse=meadow | landuse=grass | landuse=greenfield | landuse=allotments | landuse=vineyard | landuse=orchard | landuse=village_green {delete landuse}
natural=wood | natural=scrub | natural=tundra | natural=beach | natural=sand | natural=heath | natural=grassland {delete natural}
aeroway=airport [0x07")
        } else {
            remplacer(t, "<finalize>", "natural=bare_rock | natural=scree [0x52 resolution 20]\nnatural=heath [0x4f resolution 20]\nnatural=grassland [0x1c resolution 20]\n<finalize>")
        }
    })?;
    changer(&style.join("lines"), |t| {
        // Les chemins visibles un cran plus tôt : utile sur un petit écran.
        remplacer(t, "highway=path [0x16 road_class=0 road_speed=0 resolution 23]", "highway=path [0x16 road_class=0 road_speed=0 resolution 22]")?;
        // Tracés posés par-dessus les chemins, d'après les itinéraires (fichier « relations »).
        let mut debut = String::new();
        if o.a(Balises) { debut += "topo:rando=yes {name '${topo:rando_nom}'} [0x10e01 resolution 20 continue]\n" }
        if o.a(Veloroutes) { debut += "topo:velo=yes {name '${topo:velo_nom}'} [0x10e02 resolution 19 continue]\n" }
        if !o.a(Sentiers) { debut += "highway=path | highway=footway | highway=bridleway | highway=trail | highway=byway {delete highway}\n" }
        if !o.a(Cyclables) { debut += "highway=cycleway {delete highway}\n" }
        remplacer(t, "# Roundabouts\n", &(debut + "# Roundabouts\n"))?;
        if !o.a(Trains) { remplacer(t, "    [0x14 resolution 22]", "    {delete railway}")? }
        if !o.a(Electricite) { remplacer(t, "power=line [0x29 resolution 21]", "")? }
        if !o.a(Clotures) { remplacer(t, "barrier=wall | barrier=fence | barrier=hedge | barrier=ditch {add name='${barrier|subst:\"_=> \"}'} [0x17 resolution 24]", "")? }
        if !o.a(Limites) { remplacer(t, "boundary=administrative {name '${mkgmap:boundary_name}'}", "boundary=* {delete boundary}")? }
        if !o.a(Ruisseaux) { remplacer(t, "(waterway=river | waterway=stream | waterway=rapids", "waterway=stream | waterway=drain | waterway=ditch {delete waterway}\n(waterway=river | waterway=stream | waterway=rapids")? }
        if !o.a(NomsRues) { // les numéros de route (D117…) restent
            remplacer(t, "; addlabel '${name}'}", "}")?;
            remplacer(t, "\nname=* {name '${name}'}", "\nhighway!=* & name=* {name '${name}'}")?;
        }
        Ok(())
    })?;
    changer(&style.join("relations"), |t| {
        if o.a(Balises) { *t += "\ntype=route & (route=hiking | route=foot) { apply { add topo:rando=yes; add topo:rando_nom='${ref}' | '${name}'; } }\n" }
        if o.a(Veloroutes) { *t += "\ntype=route & (route=bicycle | route=mtb) { apply { add topo:velo=yes; add topo:velo_nom='${ref}' | '${name}'; } }\n" }
        Ok(())
    })?;
    std::fs::write(style.join("points"), points(o))?;
    std::fs::write(dossier.join("theme.txt"), typ(theme, famille))?;
    Ok(())
}

fn copier_dossier(de: &Path, vers: &Path) -> Res<()> {
    std::fs::create_dir_all(vers)?;
    for e in std::fs::read_dir(de)? {
        let e = e?;
        let v = vers.join(e.file_name());
        if e.file_type()?.is_dir() { copier_dossier(&e.path(), &v)? } else { std::fs::copy(e.path(), v)?; }
    }
    Ok(())
}

/// Une règle introuvable est une erreur : sinon une option resterait sans effet, sans que rien ne le dise.
fn remplacer(t: &mut String, a: &str, b: &str) -> Res<()> {
    if !t.contains(a) { return Err(Souci::new(format!("Le style de carte a changé : règle introuvable « {} ».", a.chars().take(60).collect::<String>()))) }
    *t = t.replace(a, b);
    Ok(())
}

fn changer(f: &Path, g: impl FnOnce(&mut String) -> Res<()>) -> Res<()> {
    // Les fins de ligne de Windows empêcheraient de retrouver les règles.
    let mut t = std::fs::read_to_string(f)?.replace("\r\n", "\n");
    g(&mut t)?;
    Ok(std::fs::write(f, t)?)
}

/// Élément, condition, nom par défaut, type Garmin, niveau de zoom.
const REMARQUABLES: [(Element, &str, &str, u32, u32); 11] = [
    (Element::Grottes, "natural=cave_entrance | (natural=sinkhole & name=*)", "Grotte", 0x660c, 22),
    (Element::Cascades, "waterway=waterfall | natural=waterfall", "Cascade", 0x6508, 22),
    (Element::Cascades, "natural=hot_spring | natural=geyser", "Source chaude", 0x6509, 23),
    (Element::Rochers, "natural=arch | ((natural=rock | natural=stone) & name=*)", "Arche", 0x6614, 23),
    (Element::Arbres, "natural=tree & (name=* | denotation=natural_monument | denotation=landmark)", "Arbre remarquable", 0x6618, 23),
    (Element::Megalithes, "historic=archaeological_site | historic=megalith | historic=stone | historic=rock_art | historic=tomb", "Site ancien", 0x640a, 23),
    (Element::Chapelles, "amenity=place_of_worship | amenity=monastery | building=chapel | building=church | historic=church | historic=chapel | historic=monastery", "Lieu de culte", 0x6404, 23),
    (Element::Croix, "historic=wayside_cross | historic=wayside_shrine | man_made=cross", "Croix", 0x6406, 24),
    (Element::Monuments, "historic=monument | (historic=memorial & memorial!=plaque & memorial!=stolperstein)", "Monument", 0x6402, 24),
    (Element::Moulins, "man_made=lighthouse | man_made=windmill | man_made=watermill | historic=tower | (man_made=tower & (tower:type=observation | tower:type=watchtower | tower:type=defensive))", "Tour ou moulin", 0x6411, 23),
    (Element::Moulins, "historic=mine | historic=mine_shaft | historic=mine_adit | man_made=mineshaft | man_made=adit", "Mine", 0x640c, 23),
];
/// Dessins des points remarquables : type, « ! », « # », image.
const DESSINS: [(u32, &str, &str, &[&str]); 12] = [
    (0x660c, "#8A5A2B", "#000000", &["   .......   ", "  ..!!!!!..  ", " ..!!!!!!!.. ", "..!!!!!!!!!..", ".!!!!###!!!!.", ".!!!#####!!!.", ".!!#######!!.", ".!!#######!!.", ".!!#######!!.", ".!!#######!!.", "............."]),
    (0x6508, "#1583E0", "#7CC4F5", &[".............", ".!!!!!!!!!!!.", ".!!!!!!!!!!!.", "...!!.!!.!!..", "  .!!.!!.!!. ", "  .!!.!!.!!. ", "  .!!.!!.!!. ", " ..!!.!!.!!. ", "..#########..", ".###########.", "..#########..", " ........... "]),
    (0x6509, "#D3421F", "#1583E0", &["  ... ...... ", " ..!...!..!. ", " .!...!..!.. ", " ..!...!..!. ", " .!...!..!.. ", ".............", ".###########.", ".###########.", "..#########..", " ........... "]),
    (0x6614, "#8E8578", "#5E564B", &["     ....    ", "    ..!!..   ", "   ..!!!!.   ", "   .!!!!!..  ", "  ..!!!!!!.  ", " ..!!!!!!#.. ", "..!!!!!!###..", ".!!!!!!!####.", ".!!!!!!#####.", "............."]),
    (0x6618, "#2E8B3D", "#7A4A1E", &["    .....    ", "  ...!!!...  ", " ..!!!!!!!.. ", " .!!!!!!!!!. ", " .!!!!!!!!!. ", " .!!!!!!!!!. ", " ..!!!!!!!.. ", "  ...###...  ", "   ..###..   ", "   .#####.   ", "   .......   "]),
    (0x640a, "#7B6A9A", "#7B6A9A", &[".............", ".!!!!!!!!!!!.", ".!!!!!!!!!!!.", ".!!!!!!!!!!!.", "...!!...!!...", "  .!!. .!!.  ", "  .!!. .!!.  ", " ..!!. .!!.. ", " .!!!. .!!!. ", " ..... ..... "]),
    (0x6404, "#6B3FA0", "#FFFFFF", &["     ...     ", "    ..!..    ", "    .!!!.    ", "    ..!..    ", "   ..!!!..   ", "  ..!!!!!..  ", " ..!!!!!!!.. ", " .!!!!!!!!!. ", " .!!!!#!!!!. ", " .!!!###!!!. ", " .!!!###!!!. ", " ........... "]),
    (0x6406, "#6B3FA0", "#6B3FA0", &["   .....   ", "   .!!!.   ", "....!!!....", ".!!!!!!!!!.", ".!!!!!!!!!.", "....!!!....", "   .!!!.   ", "   .!!!.   ", "   .!!!.   ", "   .!!!.   ", "   .....   "]),
    (0x6402, "#A0522D", "#A0522D", &["     ...     ", "    ..!..    ", "    .!!!.    ", "    .!!!.    ", "    .!!!.    ", "    .!!!.    ", "    .!!!.    ", "   ..!!!..   ", " ...!!!!!... ", " .!!!!!!!!!. ", " ........... "]),
    (0x6411, "#A0522D", "#FFFFFF", &[" ........... ", " .!!.!!!.!!. ", " .!!!!!!!!!. ", " ..!!!!!!!.. ", "  ..!!!!!..  ", "   .!!#!!.   ", "   .!!#!!.   ", "   .!!!!!.   ", "  ..!!!!!..  ", "  .!!!!!!!.  ", "  .........  "]),
    (0x640c, "#5E564B", "#8A5A2B", &["  .........  ", " ..!!!!!!!.. ", "..!!..#..!!..", ".!!...#...!!.", ".... .#. ....", "     .#.     ", "     .#.     ", "     .#.     ", "     .#.     ", "     ...     "]),
    (0x6405, "#E08A00", "#E08A00", &["     ...     ", "     .!.     ", "    ..!..    ", ".....!!!.....", ".!!!!!!!!!!!.", "..!!!!!!!!!..", " ..!!!!!!!.. ", " ..!!!!!!!.. ", " .!!!!!!!!!. ", " .!!!...!!!. ", " .!... ...!. ", " ...     ... "]),
];

fn points(o: &Options) -> String {
    use Element::*;
    let mut t = "\
include 'inc/name';
place=city & name=* [0x0700 resolution 18]
place=town & name=* [0x0800 resolution 19]
place=village & name=* [0x0900 resolution 21]
(place=hamlet | place=suburb | place=isolated_dwelling) & name=* [0x0b00 resolution 23]
".to_string();
    let regles = [
        (Sommets, "natural=peak | natural=volcano {name '${name|def:} ${ele|height:m=>ft|def:}'} [0x6616 resolution 22]
(mountain_pass=yes | natural=saddle) & name=* {name '${name} ${ele|height:m=>ft|def:}'} [0x6601 resolution 22]"),
        (Eau, "amenity=drinking_water [0x5000 resolution 23 default_name 'Eau potable']
natural=spring [0x6511 resolution 23 default_name 'Source']"),
        (Abris, "tourism=alpine_hut [0x2b02 resolution 22]
tourism=wilderness_hut | amenity=shelter [0x2b06 resolution 23 default_name 'Abri']"),
        (Vues, "tourism=viewpoint [0x2c04 resolution 23 default_name 'Point de vue']"),
        (Aires, "tourism=camp_site [0x2b03 resolution 23]
tourism=picnic_site [0x4a00 resolution 24 default_name 'Pique-nique']"),
        (Patrimoine, "historic=castle | historic=ruins | historic=fort | historic=city_gate | historic=manor [0x2c02 resolution 23 default_name 'Ruines']"),
        (Toilettes, "amenity=toilets [0x2f0c resolution 24 default_name 'Toilettes']"),
        (Parkings, "amenity=parking & access!=private & access!=no [0x2f0b resolution 24 default_name 'Parking']"),
        (Trains, "railway=station | railway=halt [0x2f08 resolution 22]
highway=bus_stop [0x2f17 resolution 24]"),
        (Alimentation, "shop=supermarket | shop=convenience | shop=bakery [0x2e02 resolution 24]"),
        (Sante, "amenity=pharmacy [0x2e05 resolution 24]"),
        (Restaurants, "amenity=restaurant | amenity=cafe | amenity=bar | amenity=fast_food [0x2a00 resolution 24]"),
        (Hebergements, "tourism=hotel | tourism=guest_house | tourism=hostel [0x2b01 resolution 24]"),
        (Carburant, "amenity=fuel [0x2f01 resolution 24]"),
        (Velo, "shop=bicycle [0x2f13 resolution 24]"),
    ];
    for (e, si, nom, ty, niveau) in REMARQUABLES { if o.a(e) { let _ = writeln!(t, "{si} [0x{ty:02x} resolution {niveau} default_name '{nom}']"); } }
    for (e, r) in regles { if o.a(e) { t += r; t.push('\n') } }
    if o.a(Curiosites) {
        // Une grotte à visiter est aussi une « attraction » : décochée, elle ne doit pas revenir par là.
        for (e, si, ..) in REMARQUABLES { if !o.a(e) { let _ = writeln!(t, "{si} {{delete tourism}}"); } }
        if !o.a(Patrimoine) { t += "historic=castle | historic=ruins | historic=fort | historic=city_gate | historic=manor {delete tourism}\n" }
        t += "tourism=museum | (tourism=attraction & name=*) [0x6405 resolution 24 default_name 'Musée']\n";
    }
    t + "<finalize>\nname=* {name '${name}'}\n"
}

struct Typ<'a> { s: String, t: &'a Theme }
impl Typ<'_> {
    fn etiquette(&mut self, police: &str) {
        let _ = writeln!(self.s, "ExtendedLabels=Y\nFontStyle={police}\nCustomColor=Day\nDaycustomColor:{}\n[end]", self.t.texte);
    }
    fn pleine(&mut self, x: u32, c: &str, l: usize, bord: Option<&str>, police: &str) {
        let _ = writeln!(self.s, "[_line]\nType=0x{x:02x}\nUseOrientation=N\nLineWidth={l}");
        let _ = match bord {
            Some(b) => writeln!(self.s, "BorderWidth=1\nXpm=\"0 0 2 0\"\n\"1 c {c}\"\n\"2 c {b}\""),
            None => writeln!(self.s, "BorderWidth=0\nXpm=\"0 0 1 0\"\n\"1 c {c}\""),
        };
        self.etiquette(police);
    }
    fn tirets(&mut self, x: u32, c: &str, l: usize, motif: &str, police: &str) {
        let ligne = motif.repeat(32 / motif.len());
        let _ = writeln!(self.s, "[_line]\nType=0x{x:02x}\nUseOrientation=N\nXpm=\"32 {l} 2 1\"\n\"! c {c}\"\n\"  c none\"");
        for _ in 0..l { let _ = writeln!(self.s, "\"{ligne}\""); }
        self.etiquette(police);
    }
    /// `couleurs` : dans l'ordre des caractères.
    fn icone(&mut self, x: u32, dessin: &[&str], couleurs: &[(char, &str)], police: &str) {
        let _ = writeln!(self.s, "[_point]\nType=0x{:02x}\nSubType=0x{:02x}\nExtendedLabels=Y\nFontStyle={police}\nCustomColor=Day\nDaycustomColor:{}", x >> 8, x & 0xff, self.t.texte);
        let _ = writeln!(self.s, "DayXpm=\"{} {} {} 1\"", dessin[0].len(), dessin.len(), couleurs.len() + 1);
        for (c, v) in couleurs { let _ = writeln!(self.s, "\"{c} c {v}\""); }
        self.s += "\"  c none\"\n";
        for l in dessin { let _ = writeln!(self.s, "\"{l}\""); }
        self.s += "[end]\n";
    }
}

fn typ(t: &Theme, famille: u32) -> String {
    let mut y = Typ { s: format!("; -*- coding: UTF-8 -*-\n[_id]\nFID={famille}\nProductCode=1\nCodePage=1252\n[end]\n"), t };
    // Type de surface -> couleur ; l'ordre donne la priorité d'affichage.
    let plans: [(u32, &str, &[u32]); 9] = [
        (1, t.fond, &[0x4b, 0x3d]),
        (2, t.bati, &[0x01, 0x02, 0x03, 0x10, 0x0c, 0x0f, 0x12, 0x07, 0x08, 0x09, 0x04, 0x11, 0x0e]),
        (2, t.culture, &[0x26, 0x4e]),
        (2, t.prairie, &[0x1c, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x1d, 0x20, 0x22, 0x52, 0x53, 0x0b]),
        (3, t.broussaille, &[0x4f, 0x51]),
        (4, t.foret, &[0x50]),
        (5, t.eau, &[0x32, 0x3b, 0x3c, 0x3f, 0x41, 0x46, 0x47, 0x48, 0x4c, 0x4d]),
        (6, t.bati, &[0x05, 0x06, 0x0a, 0x21, 0x23, 0x24, 0x25]),
        (7, t.batiment, &[0x13]),
    ];
    y.s += "[_drawOrder]\n";
    for (n, _, types) in plans { for x in types { let _ = writeln!(y.s, "Type=0x{x:02x},{n}"); } }
    y.s += "[end]\n";
    for (_, c, types) in plans { for &x in types {
        let police = if x == 0x3c { "SmallFont" } else { "NoLabel" };
        let _ = writeln!(y.s, "[_polygon]\nType=0x{x:02x}\nExtendedLabels=Y\nFontStyle={police}\nCustomColor=No\nXpm=\"0 0 1 0\"\n\"1 c {c}\"\n[end]");
    } }

    let (r, b, muet, petit) = (t.epais_route, Some(t.bord_route), "NoLabel", "SmallFont");
    for x in [0x01, 0x02] { y.pleine(x, t.grande_route, r + 2, b, petit) }
    y.pleine(0x03, t.grande_route, r, b, petit);
    for x in [0x10801, 0x10802] { y.pleine(x, t.grande_route, r, b, muet) }
    y.pleine(0x04, t.route, r, b, petit);
    y.pleine(0x05, t.route, r - 1, b, petit);
    for x in [0x10803, 0x10804, 0x08, 0x09, 0x0b, 0x0c] { y.pleine(x, t.route, r - 1, b, muet) }
    y.pleine(0x06, t.petite_route, r - 2, b, petit);
    y.pleine(0x07, t.petite_route, (r - 4).max(2), b, petit);
    y.tirets(0x0a, t.piste, 3, "!!!!!!!!!!!!    ", petit);
    y.tirets(0x16, t.sentier, t.epais_sentier, "!!!!!   ", petit);
    y.tirets(0x11, t.cyclable, t.epais_sentier + 1, "!!!!!!!!!!!!!!  ", petit);
    y.tirets(0x14, t.batiment, 3, "!!!!    ", muet);
    y.tirets(0x10e01, if t.sombre { "#FF6FC8" } else { "#C4007A" }, t.epais_sentier + 2, "!!!!!!!!!!      ", petit);
    y.tirets(0x10e02, if t.sombre { "#4FC3FF" } else { "#0069C8" }, t.epais_sentier + 2, "!!!!!!!!!!      ", petit);
    y.pleine(0x18, t.cours_eau, 2, None, petit);
    y.pleine(0x1f, t.cours_eau, 4, None, petit);
    y.tirets(0x26, t.cours_eau, 2, "!!!!!!  ", petit);
    y.pleine(0x20, t.courbe, 1, None, muet);
    y.pleine(0x21, t.courbe, 2, None, petit);
    y.pleine(0x22, t.courbe_maitresse, 2, None, petit);
    for x in [0x17, 0x28, 0x29] { y.pleine(x, t.batiment, 1, None, muet) }
    for x in [0x1c, 0x1d, 0x1e] { y.tirets(x, t.batiment, 1, "!!!!!!  !!      ", muet) }

    for x in [0x0700, 0x0800, 0x0900, 0x0b00] {
        y.icone(x, &[" !!! ", "!!!!!", "!!!!!", "!!!!!", " !!! "], &[('!', t.texte)], if x == 0x0b00 { petit } else { "NormalFont" });
    }
    y.icone(0x6616, &["     !     ", "    !!!    ", "    !!!    ", "   !!!!!   ", "   !!!!!   ", "  !!!!!!!  ", "  !!!!!!!  ", " !!!!!!!!! ", " !!!!!!!!! ", "!!!!!!!!!!!"], &[('!', t.courbe_maitresse)], petit);
    let goutte = ["     !     ", "    !!!    ", "    !!!    ", "   !!!!!   ", "  !!!!!!!  ", " !!!!!!!!! ", " !!!!!!!!! ", " !!!!!!!!! ", "  !!!!!!!  ", "   !!!!!   "];
    y.icone(0x5000, &goutte, &[('!', "#1583E0")], petit);
    y.icone(0x6511, &goutte, &[('!', t.cours_eau)], petit);
    let maison = ["     !     ", "    !!!    ", "   !!!!!   ", "  !!!!!!!  ", " !!!!!!!!! ", "!!!!!!!!!!!", " !!!!!!!!! ", " !!!   !!! ", " !!!   !!! ", " !!!   !!! "];
    y.icone(0x2b02, &maison, &[('!', t.sentier)], petit);
    y.icone(0x2b06, &maison, &[('!', t.piste)], petit);
    y.icone(0x6601, &["!!       !!", " !!     !! ", "  !!   !!  ", "   !! !!   ", "    !!!    "], &[('!', t.courbe_maitresse)], petit);
    y.icone(0x2f0b, &["!!!!!!!!!!!", "!!!#####!!!", "!!!#!!!##!!", "!!!#!!!##!!", "!!!#####!!!", "!!!#!!!!!!!", "!!!#!!!!!!!", "!!!#!!!!!!!", "!!!!!!!!!!!"], &[('!', "#2563C9"), ('#', "#FFFFFF")], muet);
    let rond = ["  !!!!!  ", " !!!!!!! ", "!!!###!!!", "!!#####!!", "!!#####!!", "!!#####!!", "!!!###!!!", " !!!!!!! ", "  !!!!!  "];
    for x in [0x2c04, 0x2b03, 0x4a00, 0x2c02, 0x2f0c, 0x2e02, 0x2e05, 0x2a00, 0x2b01, 0x2f01, 0x2f13, 0x2f08, 0x2f17] {
        y.icone(x, &rond, &[('!', t.repere), ('#', "#FFFFFF")], petit);
    }
    for (x, a, b, d) in DESSINS { y.icone(x, d, &[('!', a), ('#', b), ('.', if t.sombre { "#F2F2F2" } else { "#FFFFFF" })], petit) }
    y.s
}
