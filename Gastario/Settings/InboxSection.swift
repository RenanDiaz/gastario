import GastarioCore
import SwiftUI
import UniformTypeIdentifiers

/// Ajustes → Bandeja de capturas (SPEC Fase 7c): la carpeta donde el atajo deja cada captura, la
/// última revisión y "Revisar ahora". Sin carpeta, en rojo: una captura que Gastario no pueda
/// guardar se pierde.
struct InboxSection: View {
    @State private var folder: URL?
    @State private var report: InboxReport?
    @State private var choosingFolder = false
    @State private var running = false
    @State private var folderError: String?

    private var service: InboxService { InboxService.shared }

    var body: some View {
        Section {
            if let folder {
                LabeledContent("Carpeta", value: folder.lastPathComponent)
            } else {
                Text("Sin bandeja, una captura que Gastario no pueda guardar se pierde.")
                    .foregroundStyle(.red)
            }
            Button(folder == nil ? "Elegir carpeta" : "Cambiar carpeta", systemImage: "folder") {
                choosingFolder = true
            }
            if let folderError {
                Text(folderError).foregroundStyle(.red)
            }

            if folder != nil {
                if let report {
                    ReportRows(report: report)
                }
                Button {
                    Task { await runNow() }
                } label: {
                    if running {
                        ProgressView()
                    } else {
                        Label("Revisar ahora", systemImage: "tray.and.arrow.down")
                    }
                }
                .disabled(running)
            }
        } header: {
            Text("Bandeja de capturas")
                .foregroundStyle(folder == nil ? Color.red : Color.secondary)
        } footer: {
            Text("El atajo guarda una copia de cada pago y cada Yappy en esta carpeta de iCloud Drive antes de llamar a Gastario. Lo que Gastario no alcanzó a guardar (por ejemplo, con la app vencida) se recupera al abrirla. Lo revisado pasa a Procesados y se borra a los 3 meses.")
        }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            choose(result)
        }
        .onAppear(perform: load)
    }

    private func load() {
        folder = service.state.resolveFolder()
        report = service.state.lastReport
    }

    private func choose(_ result: Result<URL, any Error>) {
        folderError = nil
        do {
            let url = try result.get()
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            try service.state.setFolder(url)
        } catch {
            folderError = "No se pudo usar esa carpeta: \(error.localizedDescription)"
        }
        load()
        Task { await runNow() }
    }

    /// Sin límite; la gracia de 10 minutos sigue.
    private func runNow() async {
        running = true
        await service.run()
        running = false
        load()
    }
}

private struct ReportRows: View {
    let report: InboxReport

    var body: some View {
        LabeledContent("Última revisión", value: MovementPresentation.timestampText(report.startedAt))
        if let error = report.folderError {
            Text("No se pudo abrir la carpeta: \(error)").foregroundStyle(.red)
        }
        if let error = report.storeError {
            Text("No se pudo guardar: \(error)").foregroundStyle(.red)
        }
        LabeledContent("Recuperados", value: "\(report.recovered.count)")
        LabeledContent("Ya estaban", value: "\(report.reconciled)")
        if report.pending + report.deferred > 0 {
            LabeledContent("En espera", value: "\(report.pending + report.deferred)")
        }
        if !report.unreadable.isEmpty {
            DisclosureGroup {
                ForEach(report.unreadable, id: \.self) { name in
                    Text(name).font(.caption.monospaced())
                }
            } label: {
                LabeledContent("Ilegibles", value: "\(report.unreadable.count)")
                    .foregroundStyle(.red)
            }
        }
    }
}
