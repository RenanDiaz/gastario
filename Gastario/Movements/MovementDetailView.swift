import GastarioCore
import OSLog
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
    /// Si el teclado está en pantalla: lo usa C21 para saber si el foco pegó de verdad.
    @State private var keyboardVisible = false
    @Environment(\.scenePhase) private var scenePhase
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
        .task(id: NoteFocusRequest(movementID: router.noteToEdit, active: scenePhase == .active)) {
            await focusNoteFromNotification()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
            keyboardVisible = false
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

    /// C21: desde la notificación, el cursor va al campo de nota del detalle. Con nota ya escrita
    /// no hay campo: queda el detalle.
    ///
    /// iOS ignora el foco pedido a mitad del push o con la app todavía inactiva, y en el iPhone, al
    /// arrancar desde la notificación, el campo a veces reporta el foco y el teclado nunca sale.
    /// Por eso se espera a que la escena esté activa y se da por hecho solo cuando el teclado
    /// aparece: si no aparece en un segundo, se quita el foco y se vuelve a pedir.
    private func focusNoteFromNotification() async {
        guard router.noteToEdit == movement.id, scenePhase == .active else { return }
        // El push termina antes del primer intento.
        guard (try? await Task.sleep(for: .milliseconds(400))) != nil else { return }
        var attempts = 0
        while !movement.hasNote, !(noteFieldFocused && keyboardVisible), attempts < 5 {
            attempts += 1
            if noteFieldFocused {
                noteFieldFocused = false
                guard (try? await Task.sleep(for: .milliseconds(100))) != nil else { return }
            }
            noteFieldFocused = true
            for _ in 0..<10 where !keyboardVisible {
                guard (try? await Task.sleep(for: .milliseconds(100))) != nil else { return }
            }
        }
        Logger.app.info(
            "C21: teclado en la nota \(keyboardVisible ? "visible" : "no visible", privacy: .public) tras \(attempts) intento(s)")
        // Se limpia al final: cambiar el id del `.task` lo cancela.
        router.noteToEdit = nil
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

/// Lo que dispara el foco desde la notificación (C21): el movimiento pedido y si la escena está
/// activa. Cambiar cualquiera de los dos reinicia el `.task`.
private struct NoteFocusRequest: Equatable {
    let movementID: UUID?
    let active: Bool
}
