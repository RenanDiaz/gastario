import Foundation
import GastarioParsing
import OSLog
import SwiftData

/// Concilia la bandeja de capturas con el store (SPEC Fase 7c, C20): recupera con
/// `CaptureService` lo que el atajo vio y Gastario no guardó, y mueve lo conciliado a
/// `Procesados/<año-mes>/`.
///
/// Nunca lanza: un problema con la carpeta o con el store queda en el informe, y los archivos
/// que no se pudieron conciliar se quedan para la próxima corrida. Nunca borra un archivo que no
/// esté en `Procesados/`.
///
/// La carpeta se lee y se modifica fuera del main actor, con `NSFileCoordinator` (iCloud Drive
/// puede estar escribiendo); el store se toca en el main actor, como en los intents.
@MainActor
public final class InboxReconciler {
    /// Un archivo más nuevo que esto se deja para después: le da tiempo al intent de terminar y
    /// guardar la captura con su ubicación y su notificación.
    public static let grace: TimeInterval = 10 * 60
    public nonisolated static let processedFolderName = "Procesados"
    /// Meses de `Procesados/` que se conservan, contando el actual (igual que la bitácora).
    public static let retainedMonths = CaptureLog.retainedMonths

    private let container: ModelContainer
    private let state: InboxFolder
    private let log: CaptureLog?
    private let parser: any CaptureParser
    private let logger = Logger(subsystem: "com.renandiaz.Gastario", category: "inbox")

    public init(
        container: ModelContainer, state: InboxFolder, log: CaptureLog? = nil,
        parser: any CaptureParser = DefaultCaptureParser()
    ) {
        self.container = container
        self.state = state
        self.log = log
        self.parser = parser
    }

    /// `limit`: cuántos archivos se concilian como máximo (20 al final de un intent). Lo demás
    /// queda en `deferred` para la próxima corrida.
    public func run(folder: URL, now: Date, limit: Int = .max) async -> InboxReport {
        var report = InboxReport(startedAt: now)
        let files: [InboxFile]
        do {
            files = try await Self.list(folder)
        } catch {
            report.folderError = error.localizedDescription
            logger.error("No se pudo leer la bandeja: \(error.localizedDescription, privacy: .public)")
            return report
        }

        var handled = 0
        for file in files {
            guard let data = file.data else {
                // Aún en la nube: se pidió la descarga al listar.
                report.pending += 1
                continue
            }
            let record = try? InboxRecordParser.parse(data)
            let date = record?.capturedAt ?? file.modifiedAt
            if now.timeIntervalSince(date) < Self.grace {
                report.pending += 1
                continue
            }
            guard let record else {
                report.unreadable.append(file.url.lastPathComponent)
                continue
            }
            guard handled < limit else {
                report.deferred += 1
                continue
            }
            handled += 1

            let outcome: InboxReconcileResult
            do {
                outcome = try await reconcile(record, capturedAt: date)
            } catch {
                // El store no responde: el archivo se queda y se reintenta.
                report.storeError = error.localizedDescription
                logger.error("No se pudo recuperar \(record.captureID, privacy: .public): \(error.localizedDescription, privacy: .public)")
                continue
            }
            if case .created(let id) = outcome {
                report.recovered.append(id)
            } else {
                report.reconciled += 1
            }
            let month = CaptureLog.monthKey(for: date)
            do {
                try await Self.move(file.url, toProcessed: folder, month: month)
            } catch {
                // Conciliado igual: la próxima corrida lo encuentra ya presente y lo vuelve a mover.
                logger.error("No se pudo mover \(file.url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }

        report.pruned = await Self.prune(folder, keepingFrom: Self.oldestRetainedMonth(now: now))
        state.pruneDeletions(now: now)
        return report
    }

    // MARK: Store

    private enum InboxReconcileResult {
        case created(UUID)
        case reconciled
    }

    private func reconcile(_ record: InboxRecord, capturedAt: Date) async throws -> InboxReconcileResult {
        let invocation = UUID()
        let src: Source = record.kind == .card ? .card : .yappy

        if state.wasDeleted(record.captureID) {
            log?.record(.recovered(invocation, captureID: record.captureID, src: src, movementID: nil, outcome: .deleted))
            return .reconciled
        }
        if let existing = try existingMovementID(captureID: record.captureID) {
            log?.record(.recovered(
                invocation, captureID: record.captureID, src: src, movementID: existing, outcome: .alreadyPresent))
            return .reconciled
        }

        // Sin notificación propia (una sola por corrida, la pone la app) y sin respaldo.
        let service = CaptureService(
            container: container, parser: parser,
            observer: log.map { CaptureLogObserver(log: $0, invocation: invocation) } ?? NoopCaptureObserver())
        let outcome = switch record.kind {
        case .card:
            try await service.captureCard(
                CardRawInputs(
                    merchant: record.merchant, amount: record.amount, cardName: record.cardName,
                    city: record.city, latitude: record.latitude, longitude: record.longitude),
                capturedAt: capturedAt, captureID: record.captureID)
        case .yappy:
            try await service.captureYappy(content: record.content, capturedAt: capturedAt, captureID: record.captureID)
        }

        switch outcome {
        case .created(let id):
            log?.record(.recovered(invocation, captureID: record.captureID, src: src, movementID: id, outcome: .created))
            return .created(id)
        case .duplicate(let existing):
            log?.record(.recovered(
                invocation, captureID: record.captureID, src: src, movementID: existing, outcome: .duplicate))
            return .reconciled
        }
    }

    private func existingMovementID(captureID: String) throws -> UUID? {
        let target: String? = captureID
        var descriptor = FetchDescriptor<Movement>(predicate: #Predicate { $0.captureID == target })
        descriptor.fetchLimit = 1
        return try ModelContext(container).fetch(descriptor).first?.id
    }

    // MARK: Carpeta

    /// Un `*.json` del primer nivel de la bandeja. `data == nil`: iCloud todavía no lo bajó.
    struct InboxFile: Sendable {
        let url: URL
        let modifiedAt: Date
        let data: Data?
    }

    /// `YYYY-MM` del mes más viejo que se conserva en `Procesados/`.
    static func oldestRetainedMonth(now: Date) -> String {
        let oldest = Calendar.panama.date(byAdding: .month, value: -(retainedMonths - 1), to: now) ?? now
        return CaptureLog.monthKey(for: oldest)
    }

    /// Los `*.json` del primer nivel, del más viejo al más nuevo. Un archivo que iCloud todavía
    /// no bajó (`.<nombre>.json.icloud`) se pide y se devuelve sin datos.
    @concurrent
    nonisolated static func list(_ folder: URL) async throws -> [InboxFile] {
        let fileManager = FileManager()
        var listError: NSError?
        var listing: Result<[URL], any Error> = .success([])
        NSFileCoordinator().coordinate(readingItemAt: folder, options: [], error: &listError) { url in
            listing = Result {
                try fileManager.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey])
            }
        }
        if let listError { throw listError }

        var files: [InboxFile] = []
        for url in try listing.get() {
            let name = url.lastPathComponent
            if name.hasPrefix("."), name.lowercased().hasSuffix(".json.icloud") {
                try? fileManager.startDownloadingUbiquitousItem(at: url)
                let realName = String(name.dropFirst().dropLast(".icloud".count))
                files.append(InboxFile(url: folder.appending(path: realName), modifiedAt: .distantPast, data: nil))
                continue
            }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard name.lowercased().hasSuffix(".json"), !name.hasPrefix("."), values?.isRegularFile == true else {
                continue
            }
            files.append(InboxFile(
                url: url, modifiedAt: values?.contentModificationDate ?? .distantPast, data: read(url)))
        }
        return files.sorted { ($0.modifiedAt, $0.url.lastPathComponent) < ($1.modifiedAt, $1.url.lastPathComponent) }
    }

    /// `nil` si no se pudo leer: el archivo se trata como ilegible (o pendiente, si es nuevo).
    private nonisolated static func read(_ url: URL) -> Data? {
        var error: NSError?
        var data: Data?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { url in
            data = try? Data(contentsOf: url)
        }
        // Un archivo que no se pudo leer cuenta como vacío: no parsea y se queda.
        return error == nil ? (data ?? Data()) : Data()
    }

    /// Mueve a `Procesados/<mes>/`. Nunca pisa: si el nombre ya existe, agrega un sufijo.
    @concurrent
    nonisolated static func move(_ file: URL, toProcessed folder: URL, month: String) async throws {
        let fileManager = FileManager()
        let directory = folder
            .appending(path: processedFolderName, directoryHint: .isDirectory)
            .appending(path: month, directoryHint: .isDirectory)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        var destination = directory.appending(path: file.lastPathComponent)
        var suffix = 2
        while fileManager.fileExists(atPath: destination.path(percentEncoded: false)) {
            let base = file.deletingPathExtension().lastPathComponent
            destination = directory.appending(path: "\(base)-\(suffix).\(file.pathExtension)")
            suffix += 1
        }

        var coordinationError: NSError?
        var moveError: (any Error)?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(
            writingItemAt: file, options: .forMoving, writingItemAt: destination, options: .forReplacing,
            error: &coordinationError
        ) { source, target in
            do {
                try fileManager.moveItem(at: source, to: target)
                coordinator.item(at: source, didMoveTo: target)
            } catch {
                moveError = error
            }
        }
        if let error = coordinationError ?? moveError { throw error }
    }

    /// Borra los meses de `Procesados/` anteriores a `oldestKept` y devuelve cuántos archivos
    /// tenían. Solo toca carpetas `YYYY-MM`.
    @concurrent
    nonisolated static func prune(_ folder: URL, keepingFrom oldestKept: String) async -> Int {
        let fileManager = FileManager()
        let processed = folder.appending(path: processedFolderName, directoryHint: .isDirectory)
        guard let months = try? fileManager.contentsOfDirectory(at: processed, includingPropertiesForKeys: nil) else {
            return 0
        }
        var removed = 0
        for month in months {
            let key = month.lastPathComponent
            guard isMonthKey(key), key < oldestKept else { continue }
            let count = (try? fileManager.contentsOfDirectory(atPath: month.path(percentEncoded: false)).count) ?? 0
            var error: NSError?
            NSFileCoordinator().coordinate(writingItemAt: month, options: .forDeleting, error: &error) { url in
                if (try? fileManager.removeItem(at: url)) != nil { removed += count }
            }
        }
        return removed
    }

    /// `2026-10` sí; `2026-1`, `Otros` o `2026-10-x` no.
    nonisolated static func isMonthKey(_ name: String) -> Bool {
        let parts = name.split(separator: "-", omittingEmptySubsequences: false)
        return parts.count == 2 && parts[0].count == 4 && parts[1].count == 2
            && parts.allSatisfy { $0.allSatisfy(\.isNumber) }
    }
}
