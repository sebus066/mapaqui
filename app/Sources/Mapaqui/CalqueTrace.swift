import MapKit
import TopoCore

/// Cartes d'internet libres et sans clé, chargées au fil de ce qui est affiché (jamais à l'avance).
final class Tuiles: MKTileOverlay {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.httpAdditionalHeaders = ["User-Agent": "Mapaqui/0.4"]
        c.urlCache = URLCache(memoryCapacity: 30_000_000, diskCapacity: 200_000_000)
                c.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: c)
    }()
    static let fonds: [Modele.Fond: Tuiles] = [
        .topo: Tuiles("https://tile.opentopomap.org/{z}/{x}/{y}.png", 17),
        .osm: Tuiles("https://tile.openstreetmap.org/{z}/{x}/{y}.png", 19),
        .velo: Tuiles("https://a.tile-cyclosm.openstreetmap.fr/cyclosm/{z}/{x}/{y}.png", 19),
        .ign: Tuiles("https://data.geopf.fr/wmts?SERVICE=WMTS&REQUEST=GetTile&VERSION=1.0.0&LAYER=GEOGRAPHICALGRIDSYSTEMS.PLANIGNV2&STYLE=normal&FORMAT=image/png&TILEMATRIXSET=PM&TILEMATRIX={z}&TILEROW={y}&TILECOL={x}", 18),
    ]
    /// Itinéraires balisés, dessinés par-dessus le fond.
    static let balises: [Modele.Balisage: Tuiles] = [
        .rando: Tuiles("https://tile.waymarkedtrails.org/hiking/{z}/{x}/{y}.png", 17, fond: false),
        .velo: Tuiles("https://tile.waymarkedtrails.org/cycling/{z}/{x}/{y}.png", 17, fond: false),
        .vtt: Tuiles("https://tile.waymarkedtrails.org/mtb/{z}/{x}/{y}.png", 17, fond: false),
    ]
    private init(_ u: String, _ z: Int, fond: Bool = true) { super.init(urlTemplate: u); canReplaceMapContent = fond; maximumZ = z }
    override func loadTile(at p: MKTileOverlayPath) async throws -> Data { try await Self.session.data(from: url(forTilePath: p)).0 }
}

/// Morceau du tracé, avec sa couleur de pente s'il en a une.
final class LigneCouleur: MKPolyline { var couleur: NSColor? }

extension NSColor {
    convenience init(hex: String) {
        let v = Int(hex.dropFirst(), radix: 16) ?? 0
        self.init(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
}

/// Trait du tracé, bordé de blanc pour rester lisible sur tous les fonds.
final class LigneBordee: MKPolylineRenderer {
    var couleur = NSColor(red: 0.77, green: 0, blue: 0.48, alpha: 1)
    override func draw(_ r: MKMapRect, zoomScale z: MKZoomScale, in c: CGContext) {
        guard let path else { return }
        c.setLineJoin(.round); c.setLineCap(.round)
        for (l, t) in [(8.0, NSColor.white), (4.5, couleur)] {
            c.addPath(path); c.setLineWidth(l / z); c.setStrokeColor(t.cgColor); c.strokePath()
        }
    }
}

/// Les étapes du tracé, que l'on glisse directement sur la carte.
final class CalqueTrace: NSView {
    private unowned let carte: MKMapView
    var deplacer: ((Int, PointTrace) -> Void)?, supprimer: ((Int) -> Void)?
    var etapes: [PointTrace] = [] { didSet { if etapes != oldValue { needsDisplay = true } } }
    var survol: PointTrace? { didSet { if survol != oldValue { needsDisplay = true } } }
    var actif = true
    private var prise: Int?, bouge = false, souris = NSPoint.zero

    init(carte: MKMapView) { self.carte = carte; super.init(frame: .zero); clipsToBounds = true }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private func ecran(_ p: PointTrace) -> NSPoint { carte.convert(CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon), toPointTo: self) }
    private func etape(en p: NSPoint) -> Int? {
        guard actif, !isHidden else { return nil }
        return etapes.indices.reversed().first { let q = ecran(etapes[$0]); return hypot(q.x - p.x, q.y - p.y) < 12 }
    }
    override func hitTest(_ p: NSPoint) -> NSView? { etape(en: convert(p, from: superview)) != nil ? self : nil }
    override func mouseDown(with e: NSEvent) { souris = convert(e.locationInWindow, from: nil); prise = etape(en: souris); bouge = false }
    override func mouseDragged(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        guard prise != nil, bouge || hypot(p.x - souris.x, p.y - souris.y) > 3 else { return }
        bouge = true; souris = p; needsDisplay = true
    }
    override func mouseUp(with e: NSEvent) {
        defer { prise = nil; bouge = false; needsDisplay = true }
        guard let i = prise, bouge else { return }
        let c = carte.convert(souris, toCoordinateFrom: self)
        deplacer?(i, PointTrace(lat: c.latitude, lon: c.longitude))
    }
    override func menu(for e: NSEvent) -> NSMenu? {
        guard let i = etape(en: convert(e.locationInWindow, from: nil)) else { return nil }
        let m = NSMenu(), x = NSMenuItem(title: "Supprimer ce point", action: #selector(oter(_:)), keyEquivalent: "")
        x.target = self; x.tag = i; m.addItem(x)
        return m
    }
    @objc private func oter(_ x: NSMenuItem) { supprimer?(x.tag) }

    override func draw(_ dirty: NSRect) {
        for (i, e) in etapes.enumerated() {
            let p = i == prise && bouge ? souris : ecran(e), r: CGFloat = i == 0 || i == etapes.count - 1 ? 8 : 6
            let o = NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            (i == 0 ? NSColor.systemGreen : i == etapes.count - 1 ? .systemRed : .white).setFill(); o.fill()
            o.lineWidth = 2.5; (i == 0 || i == etapes.count - 1 ? NSColor.white : NSColor(red: 0.77, green: 0, blue: 0.48, alpha: 1)).setStroke(); o.stroke()
        }
        if let s = survol {
            let p = ecran(s), o = NSBezierPath(ovalIn: NSRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14))
            NSColor.controlAccentColor.setFill(); o.fill(); o.lineWidth = 3; NSColor.white.setStroke(); o.stroke()
        }
    }
}
