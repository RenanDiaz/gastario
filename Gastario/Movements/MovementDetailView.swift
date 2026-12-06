import GastarioCore
import SwiftData
import SwiftUI
import UIKit

/// Detalle con edición, re-parseo y cuerpo crudo (SPEC Fase 4). Sin nota, la sección "Nota" es
/// un campo para escribirla ahí mismo; con nota, se cambia con "Editar". Al llegar desde una
/// notificación, el cursor va a ese campo (C21).
struct MovementDetailView: View {
    @Environment(\.modelContext) private var context
    let movement: Movement
    @State private var editing = false
    @State private var reparseResult: String?
    @State private var attachmentFlow = AttachmentFlow()
    @State private var copiedAt: Date?
    @State private var noteDraft = ""
    @FocusState private var noteFieldFocused: Bool
    private let router = NotificationRouter.shared

    var body: some View {
        List {
            if movement.source == .yappy && movement.confirmation == nil {
                Section {
                    Label(
                        "Este Yappy no tiene confirmación: si se capturó dos veces, no se detecta el duplicado. Bórralo a mano si sobra.",
                        systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }

            Section {
                LabeledContent("Monto", value: MovementPresentation.amountText(for: movement))
                LabeledContent("Tipo", value: movement.direction == .outflow ? "Salida" : "Entrada")
                LabeledContent("Contraparte", value: movement.counterparty ?? "—")
                if let message = movement.yappyMessage, !message.isEmpty {
                    LabeledContent("Mensaje", value: message)
                }
                if let confirmation = movement.confirmation {
                    LabeledContent("Confirmación", value: confirmation)
                }
                if let cardName = movement.cardName {
                    LabeledContent("Tarjeta", value: cardName)
                }
                LabeledContent("Fecha", value: MovementPresentation.timestampText(movement.occurredAt))
            } header: {
                Text("Movimiento")
            } footer: {
                if !movement.editedFields.isEmpty {
                    Text("Editado a mano: \(editedText). El re-parseo no lo cambia.")
                }
            }

            if let mapsURL {
                Section {
                    Link(destination: mapsURL) {
                        Label(movement.city ?? "Ver en Mapas", systemImage: "map")
                    }
                }
            }

            Section("Nota") {
                if movement.hasNote {
                    Text(movement.note ?? "")
                    if let notedAt = movement.notedAt {
                        LabeledContent("Anotada", value: MovementPresentation.timestampText(notedAt))
                    }
                } else {
                    // Se guarda al tocar "Listo", al salir del campo o al salir del detalle.
                    TextField("¿En qué fue?", text: $noteDraft, axis: .vertical)
                        .focused($noteFieldFocused)
                        .onChange(of: noteFieldFocused) { _, focused in
                            if !focused { commitNote() }
                        }
                }
            }

            AttachmentsSection(movement: movement, flow: attachmentFlow)

            Section("Captura") {
                LabeledContent("Fuente", value: sourceText)
                LabeledContent("Estado", value: movement.parseStatus.rawValue)
                if !movement.parseIssues.isEmpty {
                    LabeledContent(
                        "No se pudo leer",
                        value: movement.parseIssues.map(\.rawValue).sorted().joined(separator: ", "))
                }
                LabeledContent("Capturado", value: MovementPresentation.timestampText(movement.capturedAt))
                if movement.source != .manual {
                    Button("Re-parsear", systemImage: "arrow.clockwise") { reparse() }
                    if let reparseResult {
                        Text(reparseResult).foregroundStyle(.secondary)
                    }
                }
            }

            if let raw = movement.rawContent ?? movement.rawInputs {
                Section {
                    Button(
                        copiedAt == nil ? "Copiar" : "Copiado",
                        systemImage: copiedAt == nil ? "doc.on.doc" : "checkmark"
                    ) {
                        UIPasteboard.general.string = raw
                        copiedAt = .now
                    }
                    .sensoryFeedback(.success, trigger: copiedAt) { _, new in new != nil }
                    .task(id: copiedAt) {
                        // Un toque nuevo cancela la espera y la reinicia.
                        guard copiedAt != nil, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
                        copiedAt = nil
                    }
                    Text(raw)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                } header: {
                    Text(movement.rawContent != nil ? "Cuerpo crudo" : "Datos recibidos")
                } footer: {
                    Text("\(raw.count) caracteres")
                }
            }
        }
        .navigationTitle(movement.counterparty ?? "Movimiento")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem {
                Button("Editar") {
                    commitNote()
                    editing = true
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                if noteFieldFocused {
                    Spacer()
                    Button("Listo") { noteFieldFocused = false }
                }
            }
        }
        .onDisappear { commitNote() }
        .sheet(isPresented: $editing) {
            EditMovementView(movement: movement)
        }
        .task(id: router.noteToEdit) {
            // C21: desde la notificación, el cursor va al campo de nota del detalle. Con nota ya
            // escrita no hay campo: queda el detalle.
            guard router.noteToEdit == movement.id else { return }
            // Un foco puesto a mitad del push se pierde: se espera a que termine.
            guard (try? await Task.sleep(for: .milliseconds(500))) != nil else { return }
            if !movement.hasNote { noteFieldFocused = true }
            // Se limpia al final: cambiar el id de este `.task` lo cancela.
            router.noteToEdit = nil
        }
        .attachmentPresenters(attachmentFlow, movement: movement)
    }

    private var sourceText: String {
        switch movement.source {
        case .card: "Tarjeta"
        case .yappy: "Yappy"
        case .manual: "Manual"
        }
    }

    private var editedText: String {
        movement.editedFields.map { field in
            switch field {
            case .amount: "monto"
            case .counterparty: "contraparte"
            case .occurredAt: "fecha"
            }
        }
        .sorted()
        .joined(separator: ", ")
    }

    private var mapsURL: URL? {
        guard let latitude = movement.latitude, let longitude = movement.longitude else { return nil }
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [
            URLQueryItem(name: "ll", value: "\(latitude),\(longitude)"),
            URLQueryItem(name: "q", value: movement.counterparty ?? "Pago"),
        ]
        return components?.url
    }

    /// Guarda lo escrito en el campo de nota con `MovementEditor.addNote`, que no pisa una nota
    /// que ya exista. Va antes de abrir la hoja "Editar", para que la hoja lo traiga.
    private func commitNote() {
        if MovementEditor.addNote(noteDraft, to: movement) {
            try? context.save()
        }
        if movement.hasNote { noteDraft = "" }
    }

    /// Funciona en cualquier estado y respeta `editedFields` (`INTENT.md`, Re-parseo).
    private func reparse() {
        let changed = ReparseService().reparse(movement)
        try? context.save()
        reparseResult = changed ? "Actualizado con el parser actual." : "Sin cambios."
    }
}
