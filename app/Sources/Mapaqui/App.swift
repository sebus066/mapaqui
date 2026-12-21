import SwiftUI

@main
struct MapaquiApp: App {
    @StateObject private var modele = Modele()
    @StateObject private var maj = ModeleMaj()

    var body: some Scene {
        Window("Mapaqui", id: "principale") {
            Ecran()
                .environmentObject(modele).environmentObject(modele.tracage)
                .frame(minWidth: 980, minHeight: 680)
                .modifier(FenetreMaj(maj: maj))
                .task { maj.chercher(demandee: false) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Rechercher les mises à jour…") { maj.chercher(demandee: true) }.disabled(modele.occupe)
            }
            CommandGroup(replacing: .newItem) {
                Button("Créer la carte") { modele.onglet = .carte; modele.creer() }
                    .keyboardShortcut("n").disabled(!modele.peutCreer)
                Button("Envoyer \(modele.appareil.a)") { modele.envoyer() }
                    .keyboardShortcut("e").disabled(!modele.peutEnvoyer)
                Divider()
                Button("Importer un tracé…") { modele.onglet = .trace; modele.tracage.importer() }.keyboardShortcut("o")
            }
            MenuTrace(m: modele, t: modele.tracage)
        }
    }
}

private struct MenuTrace: Commands {
    @ObservedObject var m: Modele
    @ObservedObject var t: ModeleTrace
    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Button("Carte") { m.onglet = .carte }.keyboardShortcut("1")
            Button("Tracé") { m.onglet = .trace }.keyboardShortcut("2")
            Divider()
        }
        CommandMenu("Tracé") {
            Button("Annuler le dernier point") { t.annuler() }.keyboardShortcut("z", modifiers: [.command, .option]).disabled(m.onglet != .trace || !t.peutAnnuler)
            Button("Rétablir") { t.retablir() }.keyboardShortcut("z", modifiers: [.command, .option, .shift]).disabled(m.onglet != .trace || !t.peutRetablir)
        }
    }
}
