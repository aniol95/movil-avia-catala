import SwiftUI

/// How one home button looks in the preview and in the order list.
struct HomeTileLook: Identifiable {
    let id: String
    let label: String
    let symbol: String
    /// Same illustration the phone uses (nb_tile_*), "" for none.
    let art: String
    let color: Color

    @MainActor static func of(_ key: String, store: FamilyStore, elderId: String) -> HomeTileLook {
        switch key {
        case HomeOrder.phone: return HomeTileLook(id: key, label: "LLAMAR", symbol: "phone.fill", art: "nb_tile_phone", color: Brand.callGreen)
        case HomeOrder.ask: return HomeTileLook(id: key, label: "PREGUNTAR", symbol: "mic.fill", art: "nb_tile_ask", color: Brand.askGold)
        case HomeOrder.photos: return HomeTileLook(id: key, label: "FOTOS", symbol: "photo.fill", art: "nb_tile_photos", color: Brand.photosBlue)
        case HomeOrder.camera: return HomeTileLook(id: key, label: "CÁMARA", symbol: "camera.fill", art: "nb_tile_camera", color: Brand.cameraSlate)
        case HomeOrder.lupa: return HomeTileLook(id: key, label: "LUPA", symbol: "magnifyingglass", art: "nb_tile_lupa", color: Brand.cameraSlate)
        case HomeOrder.radio: return HomeTileLook(id: key, label: "RADIO", symbol: "radio.fill", art: "nb_tile_radio", color: Brand.radioWarm)
        case HomeOrder.bank: return HomeTileLook(id: key, label: "MI BANCO", symbol: "building.columns.fill", art: "nb_tile_bank", color: Brand.bankNavy)
        // The phone shows WhatsApp's own installed icon; here a bubble in WhatsApp green.
        case HomeOrder.whatsapp: return HomeTileLook(id: key, label: "WHATSAPP", symbol: "message.fill", art: "", color: Brand.whatsappGreen)
        case HomeOrder.sos: return HomeTileLook(id: key, label: "URGENCIA", symbol: "cross.case.fill", art: "nb_tile_sos", color: Brand.danger)
        case HomeOrder.more: return HomeTileLook(id: key, label: "MÁS COSAS", symbol: "square.grid.2x2.fill", art: "", color: Brand.photosBlue)
        default:
            let label = store.homeButtonLabel(elderId, key: key)
            return HomeTileLook(id: key, label: label.isEmpty ? "BOTÓN" : label, symbol: "app.fill", art: "", color: Brand.photosBlue)
        }
    }
}

/// «Su móvil»: which buttons she has, URGENCIA and who it calls, their order and the demo
/// profile switch (spec §6.1, §6.3, D15). Used inside PhoneTab's Form.
struct HomeButtonsSections: View {
    @EnvironmentObject var store: FamilyStore

    var body: some View {
        let elder = store.currentElder
        let settings = store.homeSettings(elder)
        Section {
            Toggle(isOn: store.binding(\.showRadioTile, column: "show_radio_tile")) {
                Label("Radio", systemImage: "radio.fill")
            }
            Toggle(isOn: store.binding(\.showBankTile, column: "show_bank_tile")) {
                Label("Mi banco", systemImage: "building.columns.fill")
            }
            Toggle(isOn: store.binding(\.showWhatsappTile, column: "show_whatsapp_tile")) {
                Label("WhatsApp", systemImage: "message.fill")
            }
            if let settings {
                Toggle(isOn: Binding(get: { settings.showSosTile }, set: { store.setSosTile($0) })) {
                    Label("Urgencia", systemImage: "cross.case.fill")
                }
                if settings.showSosTile {
                    UrgentContactPicker(elder: elder, selected: settings.urgentContactId)
                }
            }
        } header: {
            Text("Botones de su pantalla")
        } footer: {
            Text(settings == nil
                 ? "Llamar, Preguntar, Fotos y Cámara están siempre. WhatsApp viene puesto en su móvil y sale encendido."
                 : "Llamar, Preguntar, Fotos, Cámara y Lupa están siempre. WhatsApp sale encendido. Urgencia cuenta 3 segundos y llama a quien elijas (si no eliges, a la cara 1).")
        }

        if let settings {
            let order = store.homeOrder(elder)
            Section {
                ForEach(Array(order.enumerated()), id: \.element) { index, key in
                    OrderRow(look: HomeTileLook.of(key, store: store, elderId: elder.id), index: index, order: order)
                }
                if !settings.tileOrder.isEmpty {
                    Button {
                        store.setTileOrder([])
                    } label: {
                        Label("Volver al orden de siempre", systemImage: "arrow.counterclockwise")
                    }
                }
            } header: {
                Text("Orden de los botones")
            } footer: {
                Text("Su pantalla enseña 6 botones. Si tiene más, el sexto es MÁS COSAS y los demás van dentro. Caben \(HomeOrder.maxTiles) en total. Los nombres largos se cortan a \(FamilyLabels.max) letras.")
            }

            Section {
                Toggle(isOn: Binding(get: { settings.isDemo }, set: { store.setDemoProfile($0) })) {
                    Label("Perfil de demostración", systemImage: "person.crop.rectangle")
                }
            } header: {
                Text("Demostración")
            } footer: {
                Text("Márcalo solo en un perfil inventado, con contactos y fotos de ejemplo, para enseñar la app o grabar un vídeo. Nunca en el móvil de una persona real.")
            }
        }
    }
}

private struct OrderRow: View {
    @EnvironmentObject var store: FamilyStore
    let look: HomeTileLook
    let index: Int
    let order: [String]

    var body: some View {
        let page = HomeOrder.pageOf(index, total: order.count)
        let whereText = page == 1 ? "Pantalla de inicio" : page == 2 ? "Dentro de MÁS COSAS" : "No cabe: no se verá"
        HStack(spacing: 12) {
            TileThumb(look: look)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(index + 1). \(look.label)").font(.body.weight(.semibold))
                Text(whereText).font(.caption).foregroundStyle(page == 0 ? Color.orange : Color.secondary)
            }
            Spacer()
            Button { move(-1) } label: { Image(systemName: "chevron.up").frame(width: 36, height: 36) }
                .buttonStyle(.borderless)
                .disabled(index == 0)
                .accessibilityLabel("Subir \(look.label)")
            Button { move(1) } label: { Image(systemName: "chevron.down").frame(width: 36, height: 36) }
                .buttonStyle(.borderless)
                .disabled(index == order.count - 1)
                .accessibilityLabel("Bajar \(look.label)")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(index + 1), \(look.label), \(whereText)")
    }

    private func move(_ by: Int) {
        store.setTileOrder(HomeOrder.moved(order, from: index, to: index + by))
    }
}

struct TileThumb: View {
    let look: HomeTileLook

    var body: some View {
        Group {
            if let art = AbueloArt.image(look.art) {
                Image(uiImage: art).resizable().scaledToFit()
            } else {
                Image(systemName: look.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(look.color)
            }
        }
        .padding(3)
        .frame(width: 32, height: 32)
        .background(.white, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(look.color, lineWidth: 1.5))
        .accessibilityHidden(true)
    }
}

/// «Urgencia llama a»: face 1 by default, or one of her approved contacts with a number. Never
/// 112, 061 or 091: URGENCIA dials after a 3-second countdown, and an emergency call needs its
/// own tap (spec §6.6).
private struct UrgentContactPicker: View {
    @EnvironmentObject var store: FamilyStore
    let elder: ElderProfile
    let selected: String?

    var body: some View {
        let choices = store.contacts(for: elder.id).filter {
            $0.isApproved && !$0.phone.isEmpty && !HomeOrder.isEmergencyNumber($0.phone)
        }
        // Face 1 on her phone: the first of her first three approved contacts with a number.
        let faceOne = store.speedDial(for: elder.id).first { !$0.phone.trimmingCharacters(in: .whitespaces).isEmpty }
        Picker(selection: Binding(get: { selected ?? "" }, set: { store.setUrgentContact($0.isEmpty ? nil : $0) })) {
            Text("La cara 1 (\(faceOne.map { FamilyLabels.forDisplay($0.name) } ?? "nadie"))").tag("")
            ForEach(choices) { c in
                Text("\(FamilyLabels.forDisplay(c.name)) · \(c.phone)").tag(c.id)
            }
        } label: {
            Label("Urgencia llama a", systemImage: "phone.fill")
        }
    }
}

/// Estado card «Avisos que ya no ve» (spec D27): missed calls and messages that left her screens
/// in the last 7 days. Each row says who and when («Mensaje de Pilar · ayer 10:32»), never the
/// text: the cloud does not keep it. Tap a contact's row to call them from this iPhone; anyone
/// else is only «número desconocido», with no number to call.
struct ExpiredNoticesCard: View {
    @EnvironmentObject var store: FamilyStore
    let elder: ElderProfile
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let notices = store.expiredNotices[elder.id] {
            Card {
                CardHeader(title: "Avisos que ya no ve",
                           subtitle: "Llamadas perdidas y mensajes que ya se quitaron de su pantalla (últimos 7 días).",
                           systemImage: "bell.fill", tint: .orange)
                if notices.isEmpty {
                    Text("Ninguno en los últimos 7 días.").font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(notices) { n in
                    Divider()
                    row(n)
                }
            }
        }
    }

    private func row(_ n: ExpiredNotice) -> some View {
        Button {
            if let d = n.dialable, let url = URL(string: "tel:\(d)") { openURL(url) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: n.isCall ? "phone.arrow.down.left" : "message.fill")
                    .foregroundStyle(n.known ? Brand.callGreen : .orange)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(n.line()).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text(meta(n)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Not .disabled for a hidden number: that would also switch off «Quitar de la lista».
        .contextMenu {
            Button(role: .destructive) {
                store.deleteExpiredNotice(n, elderId: elder.id)
            } label: {
                Label("Quitar de la lista", systemImage: "trash")
            }
        }
    }

    private func meta(_ n: ExpiredNotice) -> String {
        (n.known ? "De sus contactos" : "Número que no conoce") + " · " + (n.seenAt != nil ? "Lo vio" : "No lo abrió")
    }
}
