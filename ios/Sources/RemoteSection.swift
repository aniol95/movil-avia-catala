import SwiftUI

/// "A distancia" in Su móvil: entry to the grandparent's apps (docs/REMOTE_ORDERS.md).
struct RemoteSection: View {
    @EnvironmentObject var store: FamilyStore
    @StateObject private var remote = RemoteStore()

    var body: some View {
        Section {
            NavigationLink {
                RemoteAppsView()
                    .environmentObject(remote)
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Apps de su móvil")
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "square.grid.2x2.fill").foregroundStyle(Brand.photosBlue)
                }
            }
            .accessibilityIdentifier("remote.apps")
            .task(id: store.selectedElderId) {
                remote.attach(store)
                await remote.reload()
            }
        } header: {
            Text("A distancia")
        } footer: {
            Text(footer)
        }
    }

    private var footer: String {
        let base = "Ábrele una app, ponle o quítale botones y oculta lo que le lía, sin tocar su móvil."
        return base
    }

    private var subtitle: String {
        if remote.isDemo { return "Ejemplo, hasta que conectes la nube" }
        if !remote.isPaired { return "Falta vincular con su móvil" }
        return remote.apps.isEmpty ? "Su móvil aún no ha enviado la lista" : "\(remote.apps.count) apps"
    }
}
