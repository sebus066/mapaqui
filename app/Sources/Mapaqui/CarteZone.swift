import SwiftUI
import MapKit
import TopoCore

/// Carte Apple avec un cadre que l'on déplace et redimensionne directement.
struct CarteZone: NSViewRepresentable {
    @EnvironmentObject var modele: Modele
    @EnvironmentObject var tracage: ModeleTrace

    func makeCoordinator() -> Coordinateur { Coordinateur() }

    func makeNSView(context: Context) -> NSView {
        // Le cadre est posé à côté de la carte, pas dedans : sinon les gestes de la carte passent avant lui.
        let boite = NSView()
        let v = MKMapView()
        v.autoresizingMask = [.width, .height]
        boite.addSubview(v)
        context.coordinator.carte = v
        v.showsCompass = false
        v.showsScale = false
        v.isPitchEnabled = false
        v.isRotateEnabled = false
        v.delegate = context.coordinator
        let c = Cadre(carte: v)
        c.frame = v.bounds
        c.autoresizingMask = [.width, .height]
        c.changement = { [weak modele] z in modele?.zone = z }
        boite.addSubview(c)
        context.coordinator.cadre = c
        let t = CalqueTrace(carte: v)
        t.frame = v.bounds
        t.autoresizingMask = [.width, .height]
        t.deplacer = { [weak tracage] i, p in tracage?.deplacer(i, vers: p) }
        t.supprimer = { [weak tracage] i in tracage?.supprimer(i) }
        boite.addSubview(t)
        context.coordinator.calque = t
        context.coordinator.clic = { [weak modele, weak tracage] p in if modele?.onglet == .trace { tracage?.ajouter(p) } }
        let g = NSClickGestureRecognizer(target: context.coordinator, action: #selector(Coordinateur.cliquer(_:)))
        g.delegate = context.coordinator
        v.addGestureRecognizer(g)
        tracage.cadrer = { [weak v] z in v?.montrer(z, anime: true) }
        modele.cadrer = { [weak v] z in v?.montrer(z, anime: true) }
        modele.zoneVisible = { [weak v] in
            guard let v, v.bounds.width > 0 else { return nil }
            let a = v.convert(NSPoint(x: 0, y: 0), toCoordinateFrom: v)
            let b = v.convert(NSPoint(x: v.bounds.maxX, y: v.bounds.maxY), toCoordinateFrom: v)
            return Zone(ouest: a.longitude, sud: a.latitude, est: b.longitude, nord: b.latitude)
        }
        return boite
    }

    func updateNSView(_ boite: NSView, context: Context) {
        let k = context.coordinator
        guard let v = k.carte else { return }
        if k.fond != modele.fond {
            k.fond = modele.fond
            v.preferredConfiguration = modele.fond == .satellite
                ? MKHybridMapConfiguration(elevationStyle: .flat)
                : MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .default)
        }
        if k.tuiles?.0 != modele.fond || k.tuiles?.1 != modele.balisage {
            k.tuiles = (modele.fond, modele.balisage)
            v.removeOverlays(v.overlays.filter { $0 is Tuiles })
            // Le fond dessous, puis les itinéraires balisés, puis le tracé.
            for t in [modele.balisage.flatMap { Tuiles.balises[$0] }, Tuiles.fonds[modele.fond]].compactMap({ $0 }) { v.insertOverlay(t, at: 0, level: .aboveLabels) }
        }
        let trace = modele.onglet == .trace
        k.cadre?.isHidden = trace
        k.calque?.isHidden = !trace
        k.calque?.etapes = tracage.etat.etapes
        k.calque?.actif = !tracage.calcul
        k.calque?.survol = tracage.survol.flatMap { tracage.trace.points.indices.contains($0) ? tracage.trace.points[$0] : nil }
        k.montrer(trace ? tracage.trace.points : [], pentes: trace && tracage.pentes ? tracage.trace.pentes : nil)
        k.cadre?.actif = !modele.occupe
        k.cadre?.alerte = modele.tropGrande
        k.cadre?.zone = modele.zone
        if k.region != modele.region {
            k.region = modele.region
            k.cadre?.anneaux = modele.region?.contours.map { $0.map { CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]) } } ?? []
        }
        if !k.cadree, v.bounds.width > 0 {
            k.cadree = true
            v.montrer(modele.zone, anime: false)
        } else if !k.cadree {
            let z = modele.zone
            DispatchQueue.main.async { if !k.cadree { k.cadree = true; v.montrer(z, anime: false) } }
        }
    }

    final class Coordinateur: NSObject, MKMapViewDelegate, NSGestureRecognizerDelegate {
        weak var calque: CalqueTrace?
        var clic: ((PointTrace) -> Void)?
        private var points: [PointTrace] = [], colore = false, lignes: [MKPolyline] = []

        /// Avec `pentes`, le tracé est coupé en morceaux de la couleur de leur pente.
        func montrer(_ p: [PointTrace], pentes: [Double]?) {
            guard p != points || colore != (pentes != nil), let carte else { return }
            points = p; colore = pentes != nil
            carte.removeOverlays(lignes); lignes = []
            guard p.count > 1 else { return }
            func ligne(_ r: ArraySlice<PointTrace>, _ c: NSColor?) {
                let l = LigneCouleur(coordinates: r.map { .init(latitude: $0.lat, longitude: $0.lon) }, count: r.count); l.couleur = c; lignes.append(l)
            }
            if let pentes {
                var debut = 0
                let k = (0..<p.count - 1).map { Trace.classe(pente: (pentes[$0] + pentes[$0 + 1]) / 2) }
                for i in 1...k.count where i == k.count || k[i] != k[debut] { ligne(p[debut...i], NSColor(hex: Trace.couleursPentes[k[debut]])); debut = i }
            } else { ligne(p[...], nil) }
            carte.addOverlays(lignes, level: .aboveLabels)
        }
        func mapView(_ mapView: MKMapView, rendererFor o: any MKOverlay) -> MKOverlayRenderer {
            if let t = o as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: t) }
            guard let l = o as? LigneCouleur else { return MKOverlayRenderer(overlay: o) }
            let r = LigneBordee(polyline: l); r.couleur = l.couleur ?? r.couleur
            return r
        }
        @objc func cliquer(_ g: NSClickGestureRecognizer) {
            guard let carte, g.state == .ended else { return }
            let c = carte.convert(g.location(in: carte), toCoordinateFrom: carte)
            clic?(PointTrace(lat: c.latitude, lon: c.longitude))
        }
        // Un double clic agrandit la carte : il ne doit pas aussi poser un point.
        func gestureRecognizer(_ g: NSGestureRecognizer, shouldRequireFailureOf o: NSGestureRecognizer) -> Bool { (o as? NSClickGestureRecognizer)?.numberOfClicksRequired == 2 }
        func gestureRecognizer(_ g: NSGestureRecognizer, shouldRecognizeSimultaneouslyWith o: NSGestureRecognizer) -> Bool { (o as? NSClickGestureRecognizer)?.numberOfClicksRequired != 2 }

        weak var cadre: Cadre?
        weak var carte: MKMapView?
        var fond: Modele.Fond?
        var tuiles: (Modele.Fond, Modele.Balisage?)?
        var region: Region?
        var cadree = false
        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) { cadre?.needsDisplay = true; calque?.needsDisplay = true }
    }
}

extension MKMapView {
    func montrer(_ z: Zone, anime: Bool) {
        let a = MKMapPoint(.init(latitude: z.nord, longitude: z.ouest)), b = MKMapPoint(.init(latitude: z.sud, longitude: z.est))
        setVisibleMapRect(MKMapRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y),
                          edgePadding: NSEdgeInsets(top: 110, left: 70, bottom: 80, right: 70), animated: anime)
    }
}

final class Cadre: NSView {
    private unowned let carte: MKMapView
    var changement: ((Zone) -> Void)?
    var zone = Zone(ouest: 0, sud: 0, est: 1, nord: 1) { didSet { if zone != oldValue { needsDisplay = true } } }
    /// Contours d'une région : remplacent le cadre quand il y en a.
    var anneaux: [[CLLocationCoordinate2D]] = [] { didSet { needsDisplay = true } }
    var actif = true { didSet { if actif != oldValue { needsDisplay = true } } }
    var alerte = false { didSet { if alerte != oldValue { needsDisplay = true } } }

    private enum Prise { case coin(gauche: Bool, haut: Bool), centre }
    private var prise: Prise?
    private var depart = (souris: NSPoint.zero, cadre: NSRect.zero)

    init(carte: MKMapView) { self.carte = carte; super.init(frame: .zero); clipsToBounds = true }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private var rect: NSRect {
        let a = carte.convert(CLLocationCoordinate2D(latitude: zone.nord, longitude: zone.ouest), toPointTo: self)
        let b = carte.convert(CLLocationCoordinate2D(latitude: zone.sud, longitude: zone.est), toPointTo: self)
        return NSRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    private func prise(en p: NSPoint) -> Prise? {
        guard actif, anneaux.isEmpty else { return nil }
        let r = rect
        for g in [true, false] { for h in [true, false] {
            if hypot(p.x - (g ? r.minX : r.maxX), p.y - (h ? r.minY : r.maxY)) < 16 { return .coin(gauche: g, haut: h) }
        } }
        return hypot(p.x - r.midX, p.y - r.minY) < 22 ? .centre : nil
    }

    // La poignée de déplacement est sur le bord haut, pour ne pas cacher le centre de la zone.
    // Partout ailleurs que sur les poignées, la souris va à la carte.
    override func hitTest(_ point: NSPoint) -> NSView? {
        prise(en: convert(point, from: superview)) != nil ? self : nil
    }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        prise = prise(en: p); depart = (p, rect)
        if case .centre = prise { NSCursor.closedHand.push() } else { NSCursor.crosshair.push() }
    }

    override func mouseDragged(with e: NSEvent) {
        guard let prise else { return }
        let p = convert(e.locationInWindow, from: nil)
        let dx = p.x - depart.souris.x, dy = p.y - depart.souris.y, c = depart.cadre
        var g = c.minX, d = c.maxX, h = c.minY, b = c.maxY
        switch prise {
        case .centre: g += dx; d += dx; h += dy; b += dy
        case .coin(let gauche, let haut):
            if gauche { g = min(g + dx, d - 40) } else { d = max(d + dx, g + 40) }
            if haut { h = min(h + dy, b - 40) } else { b = max(b + dy, h + 40) }
        }
        let no = carte.convert(NSPoint(x: g, y: h), toCoordinateFrom: self), se = carte.convert(NSPoint(x: d, y: b), toCoordinateFrom: self)
        let z = Zone(ouest: no.longitude, sud: se.latitude, est: se.longitude, nord: no.latitude)
        zone = z
        changement?(z)
    }

    override func mouseUp(with event: NSEvent) { prise = nil; NSCursor.pop() }

    override func draw(_ dirty: NSRect) {
        if !anneaux.isEmpty {
            let forme = NSBezierPath()
            for a in anneaux where a.count > 2 {
                forme.move(to: carte.convert(a[0], toPointTo: self))
                for c in a.dropFirst() { forme.line(to: carte.convert(c, toPointTo: self)) }
                forme.close()
            }
            let voile = NSBezierPath(rect: bounds); voile.append(forme); voile.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(0.28).setFill(); voile.fill()
            forme.lineJoinStyle = .round
            forme.lineWidth = 5; NSColor.white.withAlphaComponent(0.9).setStroke(); forme.stroke()
            forme.lineWidth = 2.5; NSColor.controlAccentColor.setStroke(); forme.stroke()
            return
        }
        let r = rect, teinte: NSColor = alerte ? .systemRed : .controlAccentColor
        let voile = NSBezierPath(rect: bounds)
        voile.append(NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6))
        voile.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.28).setFill(); voile.fill()

        let bord = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
        bord.lineWidth = 5; NSColor.white.withAlphaComponent(0.9).setStroke(); bord.stroke()
        bord.lineWidth = 2.5; teinte.setStroke(); bord.stroke()
        guard actif else { return }

        for x in [r.minX, r.maxX] { for y in [r.minY, r.maxY] {
            let o = NSBezierPath(ovalIn: NSRect(x: x - 8, y: y - 8, width: 16, height: 16))
            NSColor.white.setFill(); o.fill()
            o.lineWidth = 3; teinte.setStroke(); o.stroke()
        } }
        let c = NSRect(x: r.midX - 17, y: r.minY - 17, width: 34, height: 34)
        teinte.setFill(); NSBezierPath(ovalIn: c).fill()
        let conf = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold).applying(.init(paletteColors: [.white]))
        if let i = NSImage(systemSymbolName: "arrow.up.and.down.and.arrow.left.and.right", accessibilityDescription: "Déplacer la zone")?.withSymbolConfiguration(conf) {
            i.draw(in: NSRect(x: r.midX - i.size.width / 2, y: r.minY - i.size.height / 2, width: i.size.width, height: i.size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}
