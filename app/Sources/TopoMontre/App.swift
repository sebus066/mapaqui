import SwiftUI

@main
struct TopoMontreApp: App {
    @StateObject private var modele = Modele()

    var body: some Scene {
        Window("Topo Montre", id: "principale") {
            Ecran()
                .environmentObject(modele)
                .frame(minWidth: 980, minHeight: 680)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Créer la carte") { modele.creer() }
                    .keyboardShortcut("n").disabled(!modele.peutCreer)
                Button("Envoyer \(modele.appareil.a)") { modele.envoyer() }
                    .keyboardShortcut("e").disabled(!modele.peutEnvoyer)
            }
        }
    }
}
