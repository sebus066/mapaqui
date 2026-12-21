import SwiftUI
import TopoCore

extension Color {
    init(hexa: String) {
        let v = UInt32(hexa.dropFirst(), radix: 16) ?? 0
        self.init(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
}

/// Paysage type dessiné avec les couleurs du thème : montre le style, pas la zone réelle.
struct Paysage: View {
    let theme: Theme, options: Options

    var body: some View {
        Canvas { c, t in
            c.scaleBy(x: t.width / 200, y: t.width / 200)
            let k = 200 / t.width * (t.width / 230) // épaisseurs de la montre ramenées à l'aperçu
            func col(_ h: String) -> GraphicsContext.Shading { .color(Color(hexa: h)) }
            func courbe(_ p: [(CGFloat, CGFloat)], ferme: Bool = false) -> Path {
                Path { q in
                    let pts = p.map { CGPoint(x: $0.0, y: $0.1) }
                    if ferme {
                        let m = { (a: CGPoint, b: CGPoint) in CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
                        q.move(to: m(pts[pts.count - 1], pts[0]))
                        for i in pts.indices { q.addQuadCurve(to: m(pts[i], pts[(i + 1) % pts.count]), control: pts[i]) }
                        q.closeSubpath()
                    } else {
                        q.move(to: pts[0])
                        for i in 1..<(pts.count - 1) {
                            let f = i == pts.count - 2 ? pts[i + 1] : CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
                            q.addQuadCurve(to: f, control: pts[i])
                        }
                    }
                }
            }
            c.fill(Path(CGRect(x: 0, y: 0, width: 200, height: 200)), with: col(theme.fond))
            if options[.nature] {
            c.fill(courbe([(-20, -20), (120, -20), (130, 40), (90, 80), (40, 70), (-20, 100)], ferme: true), with: col(theme.foret))
            c.fill(courbe([(110, 10), (220, -10), (220, 80), (150, 75)], ferme: true), with: col(theme.broussaille))
            c.fill(courbe([(-10, 130), (60, 120), (80, 170), (40, 220), (-20, 210)], ferme: true), with: col(theme.culture))
            }
            c.fill(courbe([(110, 120), (170, 112), (190, 150), (150, 172), (108, 160)], ferme: true), with: col(theme.bati))
            if options.courbes {
                for i in 0..<6 {
                    let r = CGFloat(i) * 11 + 9
                    let p = courbe([(62 - r, 42), (58 - r * 0.6, 42 - r * 0.8), (66 + r * 0.5, 38 - r * 0.9), (70 + r * 1.2, 40), (64 + r * 0.8, 46 + r * 0.8), (52 - r * 0.4, 44 + r * 0.7)], ferme: true)
                    c.stroke(p, with: col(i == 2 || i == 5 ? theme.courbeMaitresse : theme.courbe), lineWidth: (i == 2 || i == 5 ? 1.6 : 0.9) * k)
                }
            }
            c.stroke(courbe([(210, 60), (160, 88), (120, 92), (84, 112), (70, 150), (90, 210)]), with: col(theme.coursEau), lineWidth: 3 * k)
            c.fill(courbe([(20, 150), (42, 142), (54, 156), (36, 168), (18, 164)], ferme: true), with: col(theme.eau))
            func route(_ p: Path, _ couleur: String, _ l: CGFloat) {
                c.stroke(p, with: col(theme.bordRoute), style: .init(lineWidth: (l + 2) * k, lineCap: .round))
                c.stroke(p, with: col(couleur), style: .init(lineWidth: l * k, lineCap: .round))
            }
            let r = CGFloat(theme.epaisRoute)
            route(courbe([(118, 150), (150, 140), (186, 146)]), theme.petiteRoute, r - 2)
            route(courbe([(146, 118), (150, 140), (142, 168)]), theme.petiteRoute, r - 2)
            route(courbe([(-10, 118), (50, 112), (100, 132), (150, 104), (210, 108)]), theme.route, r)
            route(courbe([(100, 210), (128, 176), (170, 180), (210, 164)]), theme.grandeRoute, r)
            if options[.batiments] {
                for (x, y) in [(124, 128), (134, 127), (158, 124), (168, 130), (124, 156), (158, 152), (168, 154)] as [(CGFloat, CGFloat)] {
                    c.fill(Path(CGRect(x: x, y: y, width: 6, height: 5)), with: col(theme.batiment))
                }
            }
            c.stroke(courbe([(100, 132), (108, 100), (140, 60), (190, 30)]), with: col(theme.piste), style: .init(lineWidth: 2.6 * k, dash: [10, 3]))
            if options[.cyclables] { c.stroke(courbe([(186, 146), (180, 170), (196, 210)]), with: col(theme.cyclable), style: .init(lineWidth: CGFloat(theme.epaisSentier + 1) * k, dash: [11, 2])) }
            let chemin = courbe([(50, 112), (30, 84), (44, 60), (62, 42), (96, 34), (128, 70)])
            if options[.balises] { c.stroke(chemin, with: col(theme.sombre ? "#FF6FC8" : "#C4007A"), style: .init(lineWidth: CGFloat(theme.epaisSentier + 2) * k, dash: [10, 6])) }
            if options[.veloroutes] { c.stroke(courbe([(-10, 118), (50, 112), (100, 132), (150, 104), (210, 108)]), with: col(theme.sombre ? "#4FC3FF" : "#0069C8"), style: .init(lineWidth: CGFloat(theme.epaisSentier + 2) * k, dash: [10, 6])) }
            if options[.sentiers], !options[.balises] { c.stroke(chemin, with: col(theme.sentier), style: .init(lineWidth: CGFloat(theme.epaisSentier) * k, dash: [5, 3])) }
            if options[.sommets] {
                c.fill(Path { p in p.move(to: .init(x: 62, y: 34)); p.addLine(to: .init(x: 68, y: 44)); p.addLine(to: .init(x: 56, y: 44)); p.closeSubpath() }, with: col(theme.courbeMaitresse))
                c.draw(Text("Pech 913").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color(hexa: theme.texte)), at: .init(x: 84, y: 26))
            }
            c.draw(Text("Village").font(.system(size: 11, weight: .bold)).foregroundStyle(Color(hexa: theme.texte)), at: .init(x: 146, y: 162))
        }
        .accessibilityHidden(true)
    }
}

struct ApercuMontre: View {
    let theme: Theme, options: Options
    var body: some View {
        Paysage(theme: theme, options: options)
            .clipShape(Circle())
            .overlay {
                Image(systemName: "location.north.fill")
                    .font(.system(size: 15)).foregroundStyle(.blue)
                    .shadow(color: .white, radius: 1).rotationEffect(.degrees(28)).offset(x: -26, y: 22)
            }
            .padding(9)
            .background(Circle().fill(.black))
            .overlay(Circle().strokeBorder(LinearGradient(colors: [Color(white: 0.62), Color(white: 0.24)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 4))
            .shadow(color: .black.opacity(0.25), radius: 10, y: 5)
            .animation(.easeInOut(duration: 0.2), value: theme.id)
    }
}
