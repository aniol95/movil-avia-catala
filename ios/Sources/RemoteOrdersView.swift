import SwiftUI

/// "Últimas órdenes": what was sent, what the phone answered, and Cancelar while still pending.
struct RemoteOrdersSection: View {
    @EnvironmentObject var remote: RemoteStore

    var body: some View {
        Section {
            if remote.commands.isEmpty {
                Text("Aún no has enviado nada.").foregroundStyle(.secondary)
            }
            ForEach(remote.commands) { command in
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(command.summary).lineLimit(2)
                        Text(command.statusText)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(command.statusColor)
                        if !command.result.isEmpty {
                            Text(command.result).font(.caption).foregroundStyle(.secondary)
                        }
                        if let at = command.createdAt {
                            Text(Fmt.relative(at)).font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                    Spacer()
                    if command.isPending {
                        Button("Cancelar") { Task { await remote.cancel(command) } }
                            .buttonStyle(.bordered)
                            .tint(Brand.danger)
                            .accessibilityIdentifier("remote.cancel")
                    }
                }
                .accessibilityElement(children: .contain)
            }
        } header: {
            Text("Últimas órdenes")
        }
    }
}

/// Pairing with the grandparent's phone: the code it shows becomes this iPhone's signing key.
struct RemotePairingSection: View {
    @EnvironmentObject var remote: RemoteStore
    @State private var code = ""
    @State private var invalid = false

    var body: some View {
        Section {
            TextField("ABCD-EFGH-JKLM-NPQR", text: $code)
                .font(.system(.title3, design: .monospaced))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .accessibilityIdentifier("remote.pairing.code")
            Button("Vincular") {
                invalid = !remote.pair(code)
                guard !invalid else { return }
                code = ""
                // The first order proves the code: a mistyped one shows up as rejected in Últimas órdenes.
                Task { await remote.send(.refreshApps) }
            }
            .disabled(code.isEmpty)
            .accessibilityIdentifier("remote.pairing.save")
            if invalid {
                Text("Ese código no es válido. Son 16 letras y números, como sale en su móvil.")
                    .font(.footnote)
                    .foregroundStyle(Brand.danger)
            }
        } header: {
            Text("Vincular con su móvil")
        } footer: {
            Text("En su móvil, mantén pulsada 4 segundos la fecha de arriba a la derecha para abrir la pantalla FAMILIA y toca «Vincular la app de la familia». Escribe aquí el código que sale. Así su móvil solo obedece a tu familia.")
        }
    }
}
