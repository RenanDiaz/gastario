#if DEBUG
import Foundation
import SwiftUI

/// Interruptor de Debug para probar la bandeja de capturas (Fase 7c) con el atajo real: con las
/// capturas desactivadas, los intents fallan después de `received`, como con la app vencida. El
/// atajo se detiene en la acción de Gastario y la captura solo queda en la bandeja; al abrir la
/// app pasada la gracia, la conciliación la recupera. No toca el store.
///
/// Vive en el `UserDefaults` del App Group: el intent corre en su propio proceso.
enum CaptureSwitch {
    static let key = "debug.capturesDisabled"

    @MainActor
    static var isDisabled: Bool { SharedModelContainer.defaults.bool(forKey: key) }

    struct Disabled: LocalizedError {
        var errorDescription: String? { "Capturas desactivadas desde el menú Debug de Gastario." }
    }
}

/// Aviso arriba de la lista mientras las capturas están desactivadas: es fácil olvidarlo.
struct CaptureSwitchBanner: View {
    @AppStorage(CaptureSwitch.key, store: SharedModelContainer.defaults) private var disabled = false

    var body: some View {
        if disabled {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Capturas desactivadas (Debug)", systemImage: "exclamationmark.octagon.fill")
                        .font(.headline)
                        .foregroundStyle(.red)
                    Text("Los pagos y Yappy solo quedan en la bandeja. Se recuperan al abrir la app, 10 minutos después.")
                        .font(.footnote)
                    Button("Reactivar capturas") { disabled = false }
                }
            }
        }
    }
}
#endif
