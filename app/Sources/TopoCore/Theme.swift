import Foundation

/// Couleurs d'une carte. Le même thème sert à l'aperçu dans l'application et au fichier envoyé à la montre.
public struct Theme: Identifiable, Equatable, Sendable {
    public let id, nom, resume: String
    public let sombre: Bool
    public let fond, foret, broussaille, prairie, culture, bati, batiment, eau, coursEau: String
    public let courbe, courbeMaitresse, sentier, piste, cyclable: String
    public let grandeRoute, route, petiteRoute, bordRoute, texte, repere: String
    /// Épaisseurs en pixels sur l'écran de la montre.
    public let epaisSentier, epaisRoute: Int

    public static let rando = Theme(
        id: "rando", nom: "Rando", resume: "Relief lisible, sentiers bien rouges", sombre: false,
        fond: "#FBF8EF", foret: "#C5DFB0", broussaille: "#DCE6BE", prairie: "#EAF1D3", culture: "#F3EBCF",
        bati: "#E9E0D6", batiment: "#A8998A", eau: "#8CC8EA", coursEau: "#2F8CC8",
        courbe: "#D9B48A", courbeMaitresse: "#B07A3E", sentier: "#D3221F", piste: "#8A5A2B", cyclable: "#7A3CC2",
        grandeRoute: "#F08A3C", route: "#FFD467", petiteRoute: "#FFFFFF", bordRoute: "#7D7468", texte: "#2B2621", repere: "#1F6FB2",
        epaisSentier: 3, epaisRoute: 6)
    public static let trail = Theme(
        id: "trail", nom: "Trail", resume: "Contraste fort, lisible en courant", sombre: false,
        fond: "#FFFFFF", foret: "#D3EBC2", broussaille: "#E9F2DA", prairie: "#F5F9EC", culture: "#FFFFFF",
        bati: "#ECECEC", batiment: "#9A9A9A", eau: "#7CC4F5", coursEau: "#0A7ACC",
        courbe: "#E2C9AC", courbeMaitresse: "#BC8A55", sentier: "#E0004D", piste: "#5B3414", cyclable: "#6A1FD0",
        grandeRoute: "#FF9A3D", route: "#FFE08A", petiteRoute: "#FFFFFF", bordRoute: "#555555", texte: "#000000", repere: "#0A5FB0",
        epaisSentier: 4, epaisRoute: 6)
    public static let velo = Theme(
        id: "velo", nom: "Vélo", resume: "Routes et pistes cyclables en avant", sombre: false,
        fond: "#F6F6F2", foret: "#D6E8CB", broussaille: "#E4EDDA", prairie: "#EEF4E6", culture: "#F4F1E4",
        bati: "#E4E1E6", batiment: "#B3AEB8", eau: "#9BD0F0", coursEau: "#4A9FD4",
        courbe: "#E6D8C6", courbeMaitresse: "#CDB28F", sentier: "#A9745B", piste: "#94632F", cyclable: "#0E8F5B",
        grandeRoute: "#E5533D", route: "#FFB84A", petiteRoute: "#FFFFFF", bordRoute: "#6A6670", texte: "#222222", repere: "#7A2FB5",
        epaisSentier: 2, epaisRoute: 8)
    public static let nuit = Theme(
        id: "nuit", nom: "Nuit", resume: "Fond noir, doux pour les yeux", sombre: true,
        fond: "#000000", foret: "#0E2416", broussaille: "#141F12", prairie: "#10180E", culture: "#17150C",
        bati: "#1E1E24", batiment: "#4A4A55", eau: "#0B3A5E", coursEau: "#2C8FD6",
        courbe: "#4A3823", courbeMaitresse: "#8A6535", sentier: "#FF5A4F", piste: "#D99A52", cyclable: "#B98CFF",
        grandeRoute: "#FF9B45", route: "#E8C55A", petiteRoute: "#C9CDD6", bordRoute: "#26262C", texte: "#F2F2F2", repere: "#5BB8FF",
        epaisSentier: 3, epaisRoute: 6)

    public static let tous = [rando, trail, velo, nuit]
}

/// Écrit le style mkgmap (règles) et le fichier TYP (dessin) correspondant au thème.
struct StyleCarte {
    let theme: Theme, options: Options

    func ecrire(depuis modele: URL, dans dossier: URL, famille: Int) throws -> (style: URL, typ: URL) {
        let fm = FileManager.default, style = dossier.appendingPathComponent("style")
        try? fm.removeItem(at: style)
        try fm.copyItem(at: modele, to: style)

        try remplacer(style.appendingPathComponent("polygons")) { t in
            var t = t
            if !options[.batiments] { try remplacer(&t, "building=* & building!=no [0x13 resolution 24]", "") }
            if !options[.nature] {
                try remplacer(&t, "aeroway=airport [0x07", """
                landuse=forest | landuse=wood | landuse=farm | landuse=farmland | landuse=farmyard | landuse=meadow | landuse=grass | landuse=greenfield | landuse=allotments | landuse=vineyard | landuse=orchard | landuse=village_green {delete landuse}
                natural=wood | natural=scrub | natural=tundra | natural=beach | natural=sand | natural=heath | natural=grassland {delete natural}
                aeroway=airport [0x07
                """)
            } else {
                try remplacer(&t, "<finalize>", "natural=bare_rock | natural=scree [0x52 resolution 20]\nnatural=heath [0x4f resolution 20]\nnatural=grassland [0x1c resolution 20]\n<finalize>")
            }
            return t
        }
        try remplacer(style.appendingPathComponent("lines")) { t in
            // Les chemins visibles un cran plus tôt : utile sur un petit écran.
            var t = t
            try remplacer(&t, "highway=path [0x16 road_class=0 road_speed=0 resolution 23]", "highway=path [0x16 road_class=0 road_speed=0 resolution 22]")
            // Tracés posés par-dessus les chemins, d'après les itinéraires (fichier « relations »).
            var debut = ""
            if options[.balises] { debut += "topo:rando=yes {name '${topo:rando_nom}'} [0x10e01 resolution 20 continue]\n" }
            if options[.veloroutes] { debut += "topo:velo=yes {name '${topo:velo_nom}'} [0x10e02 resolution 19 continue]\n" }
            if !options[.sentiers] { debut += "highway=path | highway=footway | highway=bridleway | highway=trail | highway=byway {delete highway}\n" }
            if !options[.cyclables] { debut += "highway=cycleway {delete highway}\n" }
            try remplacer(&t, "# Roundabouts\n", debut + "# Roundabouts\n")
            if !options[.trains] { try remplacer(&t, "    [0x14 resolution 22]", "    {delete railway}") }
            if !options[.electricite] { try remplacer(&t, "power=line [0x29 resolution 21]", "") }
            if !options[.clotures] { try remplacer(&t, "barrier=wall | barrier=fence | barrier=hedge | barrier=ditch {add name='${barrier|subst:\"_=> \"}'} [0x17 resolution 24]", "") }
            if !options[.limites] { try remplacer(&t, "boundary=administrative {name '${mkgmap:boundary_name}'}", "boundary=* {delete boundary}") }
            if !options[.ruisseaux] { try remplacer(&t, "(waterway=river | waterway=stream | waterway=rapids", "waterway=stream | waterway=drain | waterway=ditch {delete waterway}\n(waterway=river | waterway=stream | waterway=rapids") }
            if !options[.nomsRues] { // les numéros de route (D117…) restent
                try remplacer(&t, "; addlabel '${name}'}", "}")
                try remplacer(&t, "\nname=* {name '${name}'}", "\nhighway!=* & name=* {name '${name}'}")
            }
            return t
        }
        try remplacer(style.appendingPathComponent("relations")) { t in
            var t = t
            if options[.balises] { t += "\ntype=route & (route=hiking | route=foot) { apply { add topo:rando=yes; add topo:rando_nom='${ref}' | '${name}'; } }\n" }
            if options[.veloroutes] { t += "\ntype=route & (route=bicycle | route=mtb) { apply { add topo:velo=yes; add topo:velo_nom='${ref}' | '${name}'; } }\n" }
            return t
        }
        try points.write(to: style.appendingPathComponent("points"), atomically: true, encoding: .utf8)
        let typ = dossier.appendingPathComponent("theme.txt")
        try texteTYP(famille).write(to: typ, atomically: true, encoding: .utf8)
        return (style, typ)
    }

    /// Une règle introuvable est une erreur : sinon une option resterait sans effet, sans que rien ne le dise.
    private func remplacer(_ t: inout String, _ a: String, _ b: String) throws {
        guard t.contains(a) else { throw Souci("Le style de carte a changé : règle introuvable « \(a.prefix(60)) ».") }
        t = t.replacingOccurrences(of: a, with: b)
    }

    private func remplacer(_ u: URL, _ f: (String) throws -> String) throws {
        try f(String(contentsOf: u, encoding: .utf8)).write(to: u, atomically: true, encoding: .utf8)
    }

    /// Élément, condition, nom par défaut, type Garmin, niveau de zoom.
    private static let remarquables: [(Element, String, String, Int, Int)] = [
        (.grottes, "natural=cave_entrance | (natural=sinkhole & name=*)", "Grotte", 0x660c, 22),
        (.cascades, "waterway=waterfall | natural=waterfall", "Cascade", 0x6508, 22),
        (.cascades, "natural=hot_spring | natural=geyser", "Source chaude", 0x6509, 23),
        (.rochers, "natural=arch | ((natural=rock | natural=stone) & name=*)", "Arche", 0x6614, 23),
        (.arbres, "natural=tree & (name=* | denotation=natural_monument | denotation=landmark)", "Arbre remarquable", 0x6618, 23),
        (.megalithes, "historic=archaeological_site | historic=megalith | historic=stone | historic=rock_art | historic=tomb", "Site ancien", 0x640a, 23),
        (.chapelles, "amenity=place_of_worship | amenity=monastery | building=chapel | building=church | historic=church | historic=chapel | historic=monastery", "Lieu de culte", 0x6404, 23),
        (.croix, "historic=wayside_cross | historic=wayside_shrine | man_made=cross", "Croix", 0x6406, 24),
        (.monuments, "historic=monument | (historic=memorial & memorial!=plaque & memorial!=stolperstein)", "Monument", 0x6402, 24),
        (.moulins, "man_made=lighthouse | man_made=windmill | man_made=watermill | historic=tower | (man_made=tower & (tower:type=observation | tower:type=watchtower | tower:type=defensive))", "Tour ou moulin", 0x6411, 23),
        (.moulins, "historic=mine | historic=mine_shaft | historic=mine_adit | man_made=mineshaft | man_made=adit", "Mine", 0x640c, 23),
    ]
    /// Dessins des points remarquables : type, « ! », « # », image.
    private static let dessins: [(Int, String, String, [String])] = [
        (0x660c, "#8A5A2B", "#000000", ["   .......   ", "  ..!!!!!..  ", " ..!!!!!!!.. ", "..!!!!!!!!!..", ".!!!!###!!!!.", ".!!!#####!!!.", ".!!#######!!.", ".!!#######!!.", ".!!#######!!.", ".!!#######!!.", "............."]),
        (0x6508, "#1583E0", "#7CC4F5", [".............", ".!!!!!!!!!!!.", ".!!!!!!!!!!!.", "...!!.!!.!!..", "  .!!.!!.!!. ", "  .!!.!!.!!. ", "  .!!.!!.!!. ", " ..!!.!!.!!. ", "..#########..", ".###########.", "..#########..", " ........... "]),
        (0x6509, "#D3421F", "#1583E0", ["  ... ...... ", " ..!...!..!. ", " .!...!..!.. ", " ..!...!..!. ", " .!...!..!.. ", ".............", ".###########.", ".###########.", "..#########..", " ........... "]),
        (0x6614, "#8E8578", "#5E564B", ["     ....    ", "    ..!!..   ", "   ..!!!!.   ", "   .!!!!!..  ", "  ..!!!!!!.  ", " ..!!!!!!#.. ", "..!!!!!!###..", ".!!!!!!!####.", ".!!!!!!#####.", "............."]),
        (0x6618, "#2E8B3D", "#7A4A1E", ["    .....    ", "  ...!!!...  ", " ..!!!!!!!.. ", " .!!!!!!!!!. ", " .!!!!!!!!!. ", " .!!!!!!!!!. ", " ..!!!!!!!.. ", "  ...###...  ", "   ..###..   ", "   .#####.   ", "   .......   "]),
        (0x640a, "#7B6A9A", "#7B6A9A", [".............", ".!!!!!!!!!!!.", ".!!!!!!!!!!!.", ".!!!!!!!!!!!.", "...!!...!!...", "  .!!. .!!.  ", "  .!!. .!!.  ", " ..!!. .!!.. ", " .!!!. .!!!. ", " ..... ..... "]),
        (0x6404, "#6B3FA0", "#FFFFFF", ["     ...     ", "    ..!..    ", "    .!!!.    ", "    ..!..    ", "   ..!!!..   ", "  ..!!!!!..  ", " ..!!!!!!!.. ", " .!!!!!!!!!. ", " .!!!!#!!!!. ", " .!!!###!!!. ", " .!!!###!!!. ", " ........... "]),
        (0x6406, "#6B3FA0", "#6B3FA0", ["   .....   ", "   .!!!.   ", "....!!!....", ".!!!!!!!!!.", ".!!!!!!!!!.", "....!!!....", "   .!!!.   ", "   .!!!.   ", "   .!!!.   ", "   .!!!.   ", "   .....   "]),
        (0x6402, "#A0522D", "#A0522D", ["     ...     ", "    ..!..    ", "    .!!!.    ", "    .!!!.    ", "    .!!!.    ", "    .!!!.    ", "    .!!!.    ", "   ..!!!..   ", " ...!!!!!... ", " .!!!!!!!!!. ", " ........... "]),
        (0x6411, "#A0522D", "#FFFFFF", [" ........... ", " .!!.!!!.!!. ", " .!!!!!!!!!. ", " ..!!!!!!!.. ", "  ..!!!!!..  ", "   .!!#!!.   ", "   .!!#!!.   ", "   .!!!!!.   ", "  ..!!!!!..  ", "  .!!!!!!!.  ", "  .........  "]),
        (0x640c, "#5E564B", "#8A5A2B", ["  .........  ", " ..!!!!!!!.. ", "..!!..#..!!..", ".!!...#...!!.", ".... .#. ....", "     .#.     ", "     .#.     ", "     .#.     ", "     .#.     ", "     ...     "]),
        (0x6405, "#E08A00", "#E08A00", ["     ...     ", "     .!.     ", "    ..!..    ", ".....!!!.....", ".!!!!!!!!!!!.", "..!!!!!!!!!..", " ..!!!!!!!.. ", " ..!!!!!!!.. ", " .!!!!!!!!!. ", " .!!!...!!!. ", " .!... ...!. ", " ...     ... "]),
    ]

    private var points: String {
        var t = """
        include 'inc/name';
        place=city & name=* [0x0700 resolution 18]
        place=town & name=* [0x0800 resolution 19]
        place=village & name=* [0x0900 resolution 21]
        (place=hamlet | place=suburb | place=isolated_dwelling) & name=* [0x0b00 resolution 23]

        """
        let regles: [(Element, String)] = [
            (.sommets, """
            natural=peak | natural=volcano {name '${name|def:} ${ele|height:m=>ft|def:}'} [0x6616 resolution 22]
            (mountain_pass=yes | natural=saddle) & name=* {name '${name} ${ele|height:m=>ft|def:}'} [0x6601 resolution 22]
            """),
            (.eau, """
            amenity=drinking_water [0x5000 resolution 23 default_name 'Eau potable']
            natural=spring [0x6511 resolution 23 default_name 'Source']
            """),
            (.abris, """
            tourism=alpine_hut [0x2b02 resolution 22]
            tourism=wilderness_hut | amenity=shelter [0x2b06 resolution 23 default_name 'Abri']
            """),
            (.vues, "tourism=viewpoint [0x2c04 resolution 23 default_name 'Point de vue']"),
            (.aires, """
            tourism=camp_site [0x2b03 resolution 23]
            tourism=picnic_site [0x4a00 resolution 24 default_name 'Pique-nique']
            """),
            (.patrimoine, "historic=castle | historic=ruins | historic=fort | historic=city_gate | historic=manor [0x2c02 resolution 23 default_name 'Ruines']"),
            (.toilettes, "amenity=toilets [0x2f0c resolution 24 default_name 'Toilettes']"),
            (.parkings, "amenity=parking & access!=private & access!=no [0x2f0b resolution 24 default_name 'Parking']"),
            (.trains, """
            railway=station | railway=halt [0x2f08 resolution 22]
            highway=bus_stop [0x2f17 resolution 24]
            """),
            (.alimentation, "shop=supermarket | shop=convenience | shop=bakery [0x2e02 resolution 24]"),
            (.sante, "amenity=pharmacy [0x2e05 resolution 24]"),
            (.restaurants, "amenity=restaurant | amenity=cafe | amenity=bar | amenity=fast_food [0x2a00 resolution 24]"),
            (.hebergements, "tourism=hotel | tourism=guest_house | tourism=hostel [0x2b01 resolution 24]"),
            (.carburant, "amenity=fuel [0x2f01 resolution 24]"),
            (.velo, "shop=bicycle [0x2f13 resolution 24]"),
        ]
        for (e, si, nom, type, niveau) in Self.remarquables where options[e] { t += "\(si) [0x\(hex(type)) resolution \(niveau) default_name '\(nom)']\n" }
        for (e, r) in regles where options[e] { t += r + "\n" }
        if options[.curiosites] {
            // Une grotte à visiter est aussi une « attraction » : décochée, elle ne doit pas revenir par là.
            for (e, si, _, _, _) in Self.remarquables where !options[e] { t += "\(si) {delete tourism}\n" }
            if !options[.patrimoine] { t += "historic=castle | historic=ruins | historic=fort | historic=city_gate | historic=manor {delete tourism}\n" }
            t += "tourism=museum | (tourism=attraction & name=*) [0x6405 resolution 24 default_name 'Musée']\n"
        }
        return t + "<finalize>\nname=* {name '${name}'}\n"
    }

    private func texteTYP(_ famille: Int) -> String {
        let t = theme
        var s = "; -*- coding: UTF-8 -*-\n[_id]\nFID=\(famille)\nProductCode=1\nCodePage=1252\n[end]\n"

        // Type de surface -> couleur ; l'ordre donne la priorité d'affichage.
        let plans: [(Int, String, [Int])] = [
            (1, t.fond, [0x4b, 0x3d]),
            (2, t.bati, [0x01, 0x02, 0x03, 0x10, 0x0c, 0x0f, 0x12, 0x07, 0x08, 0x09, 0x04, 0x11, 0x0e]),
            (2, t.culture, [0x26, 0x4e]),
            (2, t.prairie, [0x1c, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x1d, 0x20, 0x22, 0x52, 0x53, 0x0b]),
            (3, t.broussaille, [0x4f, 0x51]),
            (4, t.foret, [0x50]),
            (5, t.eau, [0x32, 0x3b, 0x3c, 0x3f, 0x41, 0x46, 0x47, 0x48, 0x4c, 0x4d]),
            (6, t.bati, [0x05, 0x06, 0x0a, 0x21, 0x23, 0x24, 0x25]),
            (7, t.batiment, [0x13]),
        ]
        s += "[_drawOrder]\n"
        for (n, _, types) in plans { for x in types { s += "Type=0x\(hex(x)),\(n)\n" } }
        s += "[end]\n"
        for (_, c, types) in plans { for x in types {
            s += "[_polygon]\nType=0x\(hex(x))\nExtendedLabels=Y\nFontStyle=\(x == 0x3c ? "SmallFont" : "NoLabel")\nCustomColor=No\nXpm=\"0 0 1 0\"\n\"1 c \(c)\"\n[end]\n"
        } }

        func pleine(_ x: Int, _ c: String, _ l: Int, bord: String? = nil, police: String = "SmallFont") {
            s += "[_line]\nType=0x\(hex(x))\nUseOrientation=N\nLineWidth=\(l)\n"
            if let b = bord { s += "BorderWidth=1\nXpm=\"0 0 2 0\"\n\"1 c \(c)\"\n\"2 c \(b)\"\n" }
            else { s += "BorderWidth=0\nXpm=\"0 0 1 0\"\n\"1 c \(c)\"\n" }
            s += etiquette(police)
        }
        func tirets(_ x: Int, _ c: String, _ l: Int, _ motif: String, police: String = "SmallFont") {
            let ligne = String(repeating: motif, count: 32 / motif.count)
            s += "[_line]\nType=0x\(hex(x))\nUseOrientation=N\nXpm=\"32 \(l) 2 1\"\n\"! c \(c)\"\n\"  c none\"\n"
            s += String(repeating: "\"\(ligne)\"\n", count: l) + etiquette(police)
        }
        let r = t.epaisRoute, b = t.bordRoute, muet = "NoLabel"
        for x in [0x01, 0x02] { pleine(x, t.grandeRoute, r + 2, bord: b) }
        pleine(0x03, t.grandeRoute, r, bord: b)
        for x in [0x10801, 0x10802] { pleine(x, t.grandeRoute, r, bord: b, police: muet) }
        pleine(0x04, t.route, r, bord: b)
        pleine(0x05, t.route, r - 1, bord: b)
        for x in [0x10803, 0x10804, 0x08, 0x09, 0x0b, 0x0c] { pleine(x, t.route, r - 1, bord: b, police: muet) }
        pleine(0x06, t.petiteRoute, r - 2, bord: b)
        pleine(0x07, t.petiteRoute, max(2, r - 4), bord: b)
        tirets(0x0a, t.piste, 3, "!!!!!!!!!!!!    ")
        tirets(0x16, t.sentier, t.epaisSentier, "!!!!!   ")
        tirets(0x11, t.cyclable, t.epaisSentier + 1, "!!!!!!!!!!!!!!  ")
        tirets(0x14, t.batiment, 3, "!!!!    ", police: muet)
        tirets(0x10e01, t.sombre ? "#FF6FC8" : "#C4007A", t.epaisSentier + 2, "!!!!!!!!!!      ")
        tirets(0x10e02, t.sombre ? "#4FC3FF" : "#0069C8", t.epaisSentier + 2, "!!!!!!!!!!      ")
        pleine(0x18, t.coursEau, 2)
        pleine(0x1f, t.coursEau, 4)
        tirets(0x26, t.coursEau, 2, "!!!!!!  ")
        pleine(0x20, t.courbe, 1, police: muet)
        pleine(0x21, t.courbe, 2)
        pleine(0x22, t.courbeMaitresse, 2)
        for x in [0x17, 0x28, 0x29] { pleine(x, t.batiment, 1, police: muet) }
        for x in [0x1c, 0x1d, 0x1e] { tirets(x, t.batiment, 1, "!!!!!!  !!      ", police: muet) }

        for x in [0x0700, 0x0800, 0x0900, 0x0b00] {
            icone(&s, x, [" !!! ", "!!!!!", "!!!!!", "!!!!!", " !!! "], ["!": t.texte], police: x == 0x0b00 ? "SmallFont" : "NormalFont")
        }
        let triangle = ["     !     ", "    !!!    ", "    !!!    ", "   !!!!!   ", "   !!!!!   ", "  !!!!!!!  ", "  !!!!!!!  ", " !!!!!!!!! ", " !!!!!!!!! ", "!!!!!!!!!!!"]
        icone(&s, 0x6616, triangle, ["!": t.courbeMaitresse])
        let goutte = ["     !     ", "    !!!    ", "    !!!    ", "   !!!!!   ", "  !!!!!!!  ", " !!!!!!!!! ", " !!!!!!!!! ", " !!!!!!!!! ", "  !!!!!!!  ", "   !!!!!   "]
        icone(&s, 0x5000, goutte, ["!": "#1583E0"])
        icone(&s, 0x6511, goutte, ["!": t.coursEau])
        let maison = ["     !     ", "    !!!    ", "   !!!!!   ", "  !!!!!!!  ", " !!!!!!!!! ", "!!!!!!!!!!!", " !!!!!!!!! ", " !!!   !!! ", " !!!   !!! ", " !!!   !!! "]
        icone(&s, 0x2b02, maison, ["!": t.sentier])
        icone(&s, 0x2b06, maison, ["!": t.piste])
        let col = ["!!       !!", " !!     !! ", "  !!   !!  ", "   !! !!   ", "    !!!    "]
        icone(&s, 0x6601, col, ["!": t.courbeMaitresse])
        let parking = ["!!!!!!!!!!!", "!!!#####!!!", "!!!#!!!##!!", "!!!#!!!##!!", "!!!#####!!!", "!!!#!!!!!!!", "!!!#!!!!!!!", "!!!#!!!!!!!", "!!!!!!!!!!!"]
        icone(&s, 0x2f0b, parking, ["!": "#2563C9", "#": "#FFFFFF"], police: muet)
        let rond = ["  !!!!!  ", " !!!!!!! ", "!!!###!!!", "!!#####!!", "!!#####!!", "!!#####!!", "!!!###!!!", " !!!!!!! ", "  !!!!!  "]
        for x in [0x2c04, 0x2b03, 0x4a00, 0x2c02, 0x2f0c, 0x2e02, 0x2e05, 0x2a00, 0x2b01, 0x2f01, 0x2f13, 0x2f08, 0x2f17] {
            icone(&s, x, rond, ["!": t.repere, "#": "#FFFFFF"])
        }
        for (x, a, b, d) in Self.dessins { icone(&s, x, d, ["!": a, "#": b, ".": t.sombre ? "#F2F2F2" : "#FFFFFF"]) }
        return s
    }

    private func hex(_ x: Int) -> String { String(format: "%02x", x) }

    private func etiquette(_ police: String) -> String {
        "ExtendedLabels=Y\nFontStyle=\(police)\nCustomColor=Day\nDaycustomColor:\(theme.texte)\n[end]\n"
    }

    private func icone(_ s: inout String, _ x: Int, _ dessin: [String], _ couleurs: [Character: String], police: String = "SmallFont") {
        s += "[_point]\nType=0x\(String(format: "%02x", x >> 8))\nSubType=0x\(hex(x & 0xff))\nExtendedLabels=Y\nFontStyle=\(police)\nCustomColor=Day\nDaycustomColor:\(theme.texte)\n"
        s += "DayXpm=\"\(dessin[0].count) \(dessin.count) \(couleurs.count + 1) 1\"\n"
        for (c, v) in couleurs.sorted(by: { $0.key < $1.key }) { s += "\"\(c) c \(v)\"\n" }
        s += "\"  c none\"\n" + dessin.map { "\"\($0)\"\n" }.joined() + "[end]\n"
    }
}
