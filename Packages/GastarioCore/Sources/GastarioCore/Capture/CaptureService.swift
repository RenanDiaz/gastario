import Foundation
import GastarioParsing
import OSLog
import SwiftData

/// Pipeline de captura de los App Intents (SPEC Fase 2). Orden obligatorio (`INTENT.md`):
/// 1. guardar el crudo; 2. parsear; 3. actualizar campos y estado; 4. guardar;
/// 5. notificar; 6. respaldo si corresponde.
///
/// Con `captureID` (Fase 7c), si ya hay un movimiento con ese ID la captura es `.duplicate`
/// **antes** del paso 1: lo crudo ya está en el store, guardado por el intent o por la
/// conciliación de la bandeja, el que haya llegado primero. La verificación y el primer `save()`
/// van sin `await` entre ellos, así dos capturas con el mismo ID no pasan las dos.
///
/// La deduplicación de Yappy se hace **después** de guardar el crudo y parsear: necesita la
/// confirmación, que sale del parser, y un parser que falle antes de guardar perdería la
/// captura (principio 2). Si resulta duplicado, se borra el recién insertado.
///
/// `@MainActor`: las capturas del proceso se serializan, así dos correos iguales que llegan
/// juntos no pasan los dos la deduplicación.
@MainActor
public final class CaptureService {
    private let container: ModelContainer
    private let parser: any CaptureParser
    private let notifier: any MovementNotifier
    private let backup: any BackupTrigger
    private let observer: any CaptureObserver
    private let logger = Logger(subsystem: "com.renandiaz.Gastario", category: "capture")

    public init(
        container: ModelContainer,
        parser: any CaptureParser = DefaultCaptureParser(),
        notifier: any MovementNotifier = NoopNotifier(),
        backup: any BackupTrigger = NoopBackupTrigger(),
        observer: any CaptureObserver = NoopCaptureObserver()
    ) {
        self.container = container
        self.parser = parser
        self.notifier = notifier
        self.backup = backup
        self.observer = observer
    }

    /// Solo lanza si el store no responde; un fallo de parseo se guarda como `partial`/`failed`.
    public func captureCard(
        _ inputs: CardRawInputs, capturedAt: Date = .now, captureID: String? = nil
    ) async throws -> CaptureOutcome {
        let context = ModelContext(container)
        let captureID = Self.normalized(captureID)
        if let existing = try existing(captureID: captureID, in: context) {
            return await alreadyCaptured(existing)
        }

        // 1. Crudo, con estado provisional `failed` por si lo que sigue falla.
        let movement = Movement(
            source: .card, direction: .outflow, amount: 0, occurredAt: capturedAt, capturedAt: capturedAt,
            parseStatus: .failed, parseIssues: [.amount, .counterparty])
        movement.rawInputs = Self.json(inputs)
        movement.captureID = captureID
        context.insert(movement)
        try context.save()
        observer.rawSaved(movementID: movement.id)

        // 2–3.
        do {
            ParseApplier.apply(try parser.parseCard(inputs), to: movement)
        } catch {
            logger.error("Parseo de tarjeta falló, queda failed: \(error.localizedDescription, privacy: .public)")
        }

        // 4.
        try context.save()
        observer.saved(
            movementID: movement.id, outcome: .created(movement.id),
            status: movement.parseStatus, issues: movement.parseIssues)

        await finish(movement.id)
        return .created(movement.id)
    }

    /// Solo lanza si el store no responde; un fallo de parseo se guarda como `partial`/`failed`.
    public func captureYappy(
        content: String, capturedAt: Date = .now, captureID: String? = nil
    ) async throws -> CaptureOutcome {
        let context = ModelContext(container)
        let captureID = Self.normalized(captureID)
        if let existing = try existing(captureID: captureID, in: context) {
            return await alreadyCaptured(existing)
        }

        // 1.
        let movement = Movement(
            source: .yappy, direction: .outflow, amount: 0, occurredAt: capturedAt, capturedAt: capturedAt,
            parseStatus: .failed, parseIssues: Set(ParseIssue.allCases))
        movement.rawContent = content
        movement.captureID = captureID
        context.insert(movement)
        try context.save()
        observer.rawSaved(movementID: movement.id)

        // 2–3.
        do {
            ParseApplier.apply(try parser.parseYappy(content), to: movement)
        } catch {
            logger.error("Parseo de Yappy falló, queda failed: \(error.localizedDescription, privacy: .public)")
        }

        // Deduplicación por confirmación + dirección (SPEC §2, C11). Sin confirmación o sin
        // dirección no hay dedup (C3).
        if let existing = try duplicate(of: movement, in: context) {
            // Se leen antes de borrar: un modelo borrado ya no se puede leer.
            let (id, status, issues) = (movement.id, movement.parseStatus, movement.parseIssues)
            context.delete(movement)
            try context.save()
            observer.saved(movementID: id, outcome: .duplicate(existing: existing), status: status, issues: issues)
            await backup.runIfDue()
            return .duplicate(existing: existing)
        }

        // 4.
        try context.save()
        observer.saved(
            movementID: movement.id, outcome: .created(movement.id),
            status: movement.parseStatus, issues: movement.parseIssues)

        await finish(movement.id)
        return .created(movement.id)
    }

    /// El movimiento que ya tiene ese `captureID`, si hay.
    private func existing(captureID: String?, in context: ModelContext) throws -> Movement? {
        guard let captureID else { return nil }
        let target: String? = captureID
        var descriptor = FetchDescriptor<Movement>(
            predicate: #Predicate { $0.captureID == target },
            sortBy: [SortDescriptor(\.capturedAt)])
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// Sin insertar, sin tocar el existente y sin notificar. La bitácora lo ve como un duplicado
    /// del existente.
    private func alreadyCaptured(_ existing: Movement) async -> CaptureOutcome {
        let id = existing.id
        observer.saved(
            movementID: id, outcome: .duplicate(existing: id),
            status: existing.parseStatus, issues: existing.parseIssues)
        await backup.runIfDue()
        return .duplicate(existing: id)
    }

    /// Un ID vacío (el atajo pasó la variable sin valor) es lo mismo que no tener ID.
    static func normalized(_ captureID: String?) -> String? {
        guard let trimmed = captureID?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private func duplicate(of movement: Movement, in context: ModelContext) throws -> UUID? {
        guard
            let confirmation = movement.confirmation,
            !movement.parseIssues.contains(.direction)
        else { return nil }
        let target: String? = confirmation
        let directionRaw = movement.directionRaw
        let newID = movement.id
        var descriptor = FetchDescriptor<Movement>(
            predicate: #Predicate {
                $0.confirmation == target && $0.directionRaw == directionRaw && $0.id != newID
            },
            sortBy: [SortDescriptor(\.capturedAt)]
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first?.id
    }

    // 5–6.
    private func finish(_ id: UUID) async {
        await notifier.notify(movementID: id)
        await backup.runIfDue()
    }

    private static func json(_ inputs: CardRawInputs) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(inputs)).flatMap { String(data: $0, encoding: .utf8) }
    }
}
