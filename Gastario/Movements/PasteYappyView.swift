import GastarioCore
import SwiftUI

/// "Pegar correo de Yappy" (SPEC Fase 7c, AC-39): el cuerpo copiado de Mail se captura como si
/// hubiera llegado por el atajo, con su parseo, su deduplicación y su notificación. Cubre los
/// Yappy perdidos antes de la bandeja, porque el correo sigue en Mail.
struct PasteYappyView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var content = ""
    @State private var saving = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $content)
                        .frame(minHeight: 240)
                        .font(.callout)
                    PasteButton(payloadType: String.self) { strings in
                        guard let pasted = strings.first else { return }
                        Task { @MainActor in content = pasted }
                    }
                } footer: {
                    Text("En Mail, abre el correo de Yappy, selecciona todo el texto y cópialo. Si ese Yappy ya está en Gastario, no se duplica.")
                }
                if let message {
                    Section {
                        Text(message)
                    }
                }
            }
            .navigationTitle("Pegar correo de Yappy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") { Task { await save() } }
                        .disabled(saving || content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    /// Sin `captureID`: no viene de la bandeja. Tampoco va a la bitácora, que es de los intents.
    private func save() async {
        saving = true
        defer { saving = false }
        do {
            let outcome = try await SharedModelContainer
                .captureService(observer: NoopCaptureObserver())
                .captureYappy(content: content)
            switch outcome {
            case .created:
                dismiss()
            case .duplicate:
                message = "Ese Yappy ya estaba en Gastario. No se agregó otra vez."
            }
        } catch {
            message = "No se pudo guardar: \(error.localizedDescription)"
        }
    }
}
