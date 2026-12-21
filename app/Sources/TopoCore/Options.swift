import Foundation

/// Tout ce que l'on peut afficher ou masquer sur la carte.
public enum Element: String, CaseIterable, Codable, Sendable, Identifiable {
    case sentiers, balises, cyclables, veloroutes, nomsRues
    case nature, ruisseaux, batiments
    case sommets, eau, abris, aires, parkings, toilettes
    case vues, patrimoine, grottes, cascades, rochers, arbres, megalithes, chapelles, croix, monuments, moulins, curiosites
    case trains, electricite, clotures, limites
    case alimentation, restaurants, hebergements, sante, velo, carburant
    public var id: String { rawValue }

    public enum Groupe: String, CaseIterable, Sendable, Identifiable {
        case chemins = "Chemins et itinéraires", paysage = "Paysage", reperes = "Repères utiles", remarquables = "Points remarquables", infra = "Lignes et limites", services = "Commerces et services"
        public var id: String { rawValue }
        public var elements: [Element] { Element.allCases.filter { $0.groupe == self } }
    }
    public var groupe: Groupe {
        switch self {
        case .sentiers, .balises, .cyclables, .veloroutes, .nomsRues: .chemins
        case .nature, .ruisseaux, .batiments: .paysage
        case .sommets, .eau, .abris, .aires, .parkings, .toilettes: .reperes
        case .vues, .patrimoine, .grottes, .cascades, .rochers, .arbres, .megalithes, .chapelles, .croix, .monuments, .moulins, .curiosites: .remarquables
        case .trains, .electricite, .clotures, .limites: .infra
        case .alimentation, .restaurants, .hebergements, .sante, .velo, .carburant: .services
        }
    }
    public var titre: String {
        switch self {
        case .sentiers: "Sentiers"
        case .balises: "Randonnées balisées (GR, PR…)"
        case .cyclables: "Pistes cyclables"
        case .veloroutes: "Itinéraires vélo balisés"
        case .nomsRues: "Noms des rues et chemins"
        case .nature: "Forêts, prairies et cultures"
        case .ruisseaux: "Petits cours d'eau"
        case .batiments: "Bâtiments"
        case .sommets: "Sommets et cols"
        case .eau: "Eau potable et sources"
        case .abris: "Refuges et abris"
        case .vues: "Points de vue"
        case .patrimoine: "Châteaux, forts et ruines"
        case .grottes: "Grottes et gouffres"
        case .cascades: "Cascades et sources chaudes"
        case .rochers: "Rochers et arches"
        case .arbres: "Arbres remarquables"
        case .megalithes: "Mégalithes et sites anciens"
        case .chapelles: "Chapelles et églises"
        case .croix: "Croix et calvaires"
        case .monuments: "Monuments et mémoriaux"
        case .moulins: "Moulins, phares, tours et mines"
        case .curiosites: "Musées et curiosités"
        case .aires: "Campings et pique-nique"
        case .parkings: "Parkings"
        case .toilettes: "Toilettes"
        case .trains: "Voies ferrées, gares, arrêts de bus"
        case .electricite: "Lignes électriques"
        case .clotures: "Murs, haies et clôtures"
        case .limites: "Limites administratives"
        case .alimentation: "Alimentation"
        case .restaurants: "Restaurants et cafés"
        case .hebergements: "Hôtels et gîtes"
        case .sante: "Pharmacies"
        case .velo: "Magasins de vélos"
        case .carburant: "Stations-service"
        }
    }
}

public struct Options: Equatable, Codable, Sendable {
    public var courbes = true
    public var equidistance = 10
    public var affiches: Set<Element> = Options.randonnee

    public init() {}
    public subscript(_ e: Element) -> Bool {
        get { affiches.contains(e) }
        set { if newValue { affiches.insert(e) } else { affiches.remove(e) } }
    }

    public static let essentiel: Set<Element> = [.sentiers, .cyclables, .nature, .sommets, .eau]
    public static let randonnee: Set<Element> = Set(Element.allCases).subtracting([.veloroutes, .limites, .alimentation, .restaurants, .hebergements, .sante, .velo, .carburant])
    public static let cyclisme: Set<Element> = [.sentiers, .cyclables, .veloroutes, .nomsRues, .nature, .batiments, .sommets, .eau, .aires, .toilettes, .trains, .alimentation, .restaurants, .velo]
    public static let tout = Set(Element.allCases)

    /// Des choix enregistrés avant l'arrivée des points remarquables : on les coche si les châteaux l'étaient déjà.
    public mutating func completer() { if self[.patrimoine] { affiches.formUnion(Element.Groupe.remarquables.elements.filter { $0 != .vues }) } }
}
