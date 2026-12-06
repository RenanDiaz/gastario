import Foundation
import GastarioParsing
import SwiftData
import Testing
@testable import GastarioCore

/// Bandeja de capturas (SPEC Fase 7c): `captureID` en `CaptureService` y la conciliación.
@MainActor
struct InboxTests {
    let container = GastarioStore.makeContainer(inMemory: true)
    let notifier = SpyNotifier()
    let backup = SpyBackup()
    let folder = FileManager.default.temporaryDirectory.appending(path: "InboxTests-\(UUID().uuidString)")
    let defaults: UserDefaults
    let state: InboxFolder
    /// "Ahora" de las corridas.
    let now = ISO8601DateFormatter().date(from: "2026-12-06T12:00:00-05:00")!
    /// Fuera de la gracia.
    var old: Date { now.addingTimeInterval(-3600) }

    init() throws {
        let suite = "InboxTests-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        state = InboxFolder(defaults: defaults)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func service() -> CaptureService {
        CaptureService(container: container, notifier: notifier, backup: backup)
    }

    func reconciler(log: CaptureLog? = nil) -> InboxReconciler {
        InboxReconciler(container: container, state: state, log: log)
    }

    func movements() throws -> [Movement] {
        try ModelContext(container).fetch(FetchDescriptor<Movement>(sortBy: [SortDescriptor(\.capturedAt)]))
    }

    func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "America/Panama")
        return formatter.string(from: date)
    }

    /// Escribe un archivo como lo haría el atajo, con su fecha de modificación.
    @discardableResult
    func writeCard(
        id: String, at: Date? = nil, merchant: String = "M/S Betty", amount: String = "$3.10",
        card: String = "Visa", modified: Date? = nil
    ) throws -> URL {
        var object: [String: Any] = ["v": 1, "id": id, "src": "card", "merchant": merchant, "amount": amount, "card": card]
        if let at = at ?? Optional(old) { object["at"] = iso(at) }
        return try write("card-\(id).json", JSONSerialization.data(withJSONObject: object), modified: modified ?? at ?? old)
    }

    @discardableResult
    func writeYappy(id: String, content: String, at: Date? = nil) throws -> URL {
        let object: [String: Any] = ["v": 1, "id": id, "src": "yappy", "at": iso(at ?? old), "content": content]
        return try write("yappy-\(id).json", JSONSerialization.data(withJSONObject: object), modified: at ?? old)
    }

    @discardableResult
    func write(_ name: String, _ data: Data, modified: Date) throws -> URL {
        let url = folder.appending(path: name)
        try data.write(to: url)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path(percentEncoded: false))
        return url
    }

    func exists(_ relativePath: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.appending(path: relativePath).path(percentEncoded: false))
    }

    // MARK: - CaptureService

    @Test func captureIDRepetidoEsDuplicadoSinTocarNada() async throws {
        let inputs = CardRawInputs(merchant: "SUPER 99", amount: "$3.80", cardName: "Visa")
        let first = try await service().captureCard(inputs, captureID: "abc")
        let saved = try #require(try movements().first)
        #expect(saved.captureID == "abc")
        saved.note = "Leche"
        try saved.modelContext?.save()

        let second = try await service().captureCard(inputs, captureID: "abc")
        let yappy = try await service().captureYappy(content: YappyBodies.sent(), captureID: "abc")

        guard case .created(let id) = first else { Issue.record("no se creó"); return }
        #expect(second == .duplicate(existing: id))
        #expect(yappy == .duplicate(existing: id))
        let all = try movements()
        #expect(all.count == 1)
        #expect(all[0].note == "Leche")
        #expect(notifier.notified == [id])
    }

    @Test func sinCaptureIDCapturaIgualQueHoy() async throws {
        let inputs = CardRawInputs(merchant: "SUPER 99", amount: "$3.80", cardName: "Visa")
        _ = try await service().captureCard(inputs)
        _ = try await service().captureCard(inputs, captureID: nil)
        _ = try await service().captureCard(inputs, captureID: "  ")
        let all = try movements()
        #expect(all.count == 3)
        #expect(all.allSatisfy { $0.captureID == nil })
        #expect(notifier.notified.count == 3)
    }

    @Test func yappyGuardaSuCaptureID() async throws {
        _ = try await service().captureYappy(content: YappyBodies.sent(), captureID: "y-1")
        #expect(try movements().first?.captureID == "y-1")
    }

    // MARK: - Conciliación

    /// AC-35.
    @Test func archivoSinMovimientoSeRecupera() async throws {
        try writeCard(id: "c-1", at: old)
        let report = await reconciler().run(folder: folder, now: now)

        let all = try movements()
        #expect(all.count == 1)
        let movement = try #require(all.first)
        #expect(report.recovered == [movement.id])
        #expect(report.notificationBody == "Recuperé 1 movimiento que no se guardó a tiempo.")
        #expect(movement.captureID == "c-1")
        #expect(movement.capturedAt == old)
        #expect(movement.occurredAt == old)
        #expect(movement.counterparty == "M/S Betty")
        #expect(movement.amount == Decimal(string: "3.10"))
        #expect(movement.cardName == "Visa")
        #expect(movement.latitude == nil && movement.city == nil)
        #expect(!movement.hasNote)
        #expect(notifier.notified.isEmpty)
        #expect(!exists("card-c-1.json"))
        #expect(exists("Procesados/2026-12/card-c-1.json"))
    }

    /// AC-36.
    @Test func archivoConMovimientoNoCreaOtro() async throws {
        _ = try await service().captureCard(
            CardRawInputs(merchant: "M/S Betty", amount: "$3.10", cardName: "Visa", city: "Panamá"), captureID: "c-1")
        try writeCard(id: "c-1")
        let report = await reconciler().run(folder: folder, now: now)

        #expect(try movements().count == 1)
        #expect(try movements().first?.city == "Panamá")
        #expect(report.recovered.isEmpty)
        #expect(report.reconciled == 1)
        #expect(report.notificationBody == nil)
        #expect(exists("Procesados/2026-12/card-c-1.json"))
    }

    /// Prueba C: si el atajo reescribió el archivo con la ubicación, se recupera con ella.
    @Test func recuperaConUbicacionSiElArchivoLaTrae() async throws {
        let data = Data(#"{"v":1,"id":"c-1","src":"card","merchant":"A","amount":"$1.00","card":"Visa","city":"Panamá","latitude":8.98,"longitude":-79.52}"#.utf8)
        try write("card-c-1.json", data, modified: old)
        _ = await reconciler().run(folder: folder, now: now)
        let movement = try #require(try movements().first)
        #expect(movement.city == "Panamá")
        #expect(movement.latitude == 8.98)
        #expect(movement.longitude == -79.52)
    }

    @Test func dentroDeLaGraciaNoSeToca() async throws {
        try writeCard(id: "c-1", at: now.addingTimeInterval(-9 * 60))
        let report = await reconciler().run(folder: folder, now: now)
        #expect(try movements().isEmpty)
        #expect(report.pending == 1)
        #expect(exists("card-c-1.json"))
    }

    @Test func sinFechaUsaLaDeModificacion() async throws {
        let data = Data(#"{"v":1,"id":"c-1","src":"card","amount":"$1.00"}"#.utf8)
        try write("card-c-1.json", data, modified: now.addingTimeInterval(-60))
        #expect(await reconciler().run(folder: folder, now: now).pending == 1)

        try write("card-c-1.json", data, modified: old)
        let report = await reconciler().run(folder: folder, now: now)
        #expect(report.recovered.count == 1)
        #expect(try movements().first?.capturedAt == old)
    }

    /// AC-37.
    @Test func dosTarjetasIdenticasSonDosMovimientos() async throws {
        try writeCard(id: "c-1")
        try writeCard(id: "c-2")
        let report = await reconciler().run(folder: folder, now: now)
        #expect(report.recovered.count == 2)
        #expect(report.notificationBody == "Recuperé 2 movimientos que no se guardaron a tiempo.")
        #expect(try movements().count == 2)
    }

    /// AC-38.
    @Test func yappyPerdidoSeRecuperaYSiExisteNoSeDuplica() async throws {
        _ = try await service().captureYappy(content: YappyBodies.sent(confirmation: "AAAAA-11111111"))
        let existing = try #require(try movements().first)
        existing.note = "Cuerdas"
        try existing.modelContext?.save()

        try writeYappy(id: "y-1", content: YappyBodies.sent(confirmation: "AAAAA-11111111"))
        try writeYappy(id: "y-2", content: YappyBodies.sent(confirmation: "BBBBB-22222222"))
        let report = await reconciler().run(folder: folder, now: now)

        #expect(report.recovered.count == 1)
        #expect(report.reconciled == 1)
        let all = try movements()
        #expect(all.count == 2)
        #expect(all.first { $0.confirmation == "AAAAA-11111111" }?.note == "Cuerdas")
        let recovered = try #require(all.first { $0.confirmation == "BBBBB-22222222" })
        #expect(recovered.counterparty == "Ana Morales")
        #expect(recovered.amount == 40)
        #expect(recovered.parseStatus == .ok)
        #expect(recovered.captureID == "y-2")
        #expect(exists("Procesados/2026-12/yappy-y-1.json"))
        #expect(exists("Procesados/2026-12/yappy-y-2.json"))
    }

    /// AC-40.
    @Test func loBorradoNoVuelve() async throws {
        state.recordDeletion(captureID: "c-1", at: now)
        try writeCard(id: "c-1")
        let report = await reconciler().run(folder: folder, now: now)
        #expect(try movements().isEmpty)
        #expect(report.reconciled == 1)
        #expect(exists("Procesados/2026-12/card-c-1.json"))
    }

    @Test func ilegibleSeQuedaYLosDemasSeProcesan() async throws {
        try write("card-roto.json", Data("{\"v\":1,\"id\":".utf8), modified: old)
        try write("card-nuevo-roto.json", Data("{".utf8), modified: now)
        try write("notas.txt", Data("hola".utf8), modified: old)
        try writeCard(id: "c-1")
        let report = await reconciler().run(folder: folder, now: now)

        #expect(report.unreadable == ["card-roto.json"])
        #expect(report.pending == 1)
        #expect(report.recovered.count == 1)
        #expect(exists("card-roto.json"))
        #expect(exists("card-nuevo-roto.json"))
        #expect(exists("notas.txt"))
    }

    @Test func carpetaInexistenteDaErrorSinLanzar() async throws {
        let report = await reconciler().run(folder: folder.appending(path: "no-existe"), now: now)
        #expect(report.folderError != nil)
        #expect(report.recovered.isEmpty)
    }

    @Test func respetaElLimite() async throws {
        for index in 1...5 {
            try writeCard(id: "c-\(index)", at: old.addingTimeInterval(TimeInterval(index)))
        }
        let first = await reconciler().run(folder: folder, now: now, limit: 2)
        #expect(first.recovered.count == 2)
        #expect(first.deferred == 3)
        // Primero los más viejos.
        #expect(try movements().compactMap(\.captureID).sorted() == ["c-1", "c-2"])

        let second = await reconciler().run(folder: folder, now: now)
        #expect(second.recovered.count == 3)
        #expect(second.deferred == 0)
    }

    @Test func procesadosVaAlMesDeLaCapturaEnPanama() async throws {
        // 30/11 a las 23:30 en Panamá es 1/12 en UTC.
        let lateNovember = ISO8601DateFormatter().date(from: "2026-11-30T23:30:00-05:00")!
        try writeCard(id: "c-1", at: lateNovember)
        _ = await reconciler().run(folder: folder, now: now)
        #expect(exists("Procesados/2026-11/card-c-1.json"))
    }

    @Test func nuncaPisaEnProcesados() async throws {
        try FileManager.default.createDirectory(
            at: folder.appending(path: "Procesados/2026-12"), withIntermediateDirectories: true)
        try write("Procesados/2026-12/card-c-1.json", Data("anterior".utf8), modified: old)
        try writeCard(id: "c-1")
        _ = await reconciler().run(folder: folder, now: now)
        #expect(try String(contentsOf: folder.appending(path: "Procesados/2026-12/card-c-1.json"), encoding: .utf8) == "anterior")
        #expect(exists("Procesados/2026-12/card-c-1-2.json"))
    }

    @Test func retencionDeProcesados() async throws {
        let fileManager = FileManager.default
        for month in ["2026-08", "2026-09", "2026-10", "2026-12", "Otros"] {
            let directory = folder.appending(path: "Procesados/\(month)")
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: directory.appending(path: "a.json"))
        }
        let report = await reconciler().run(folder: folder, now: now)
        #expect(report.pruned == 2)
        #expect(!exists("Procesados/2026-08"))
        #expect(!exists("Procesados/2026-09"))
        #expect(exists("Procesados/2026-10/a.json"))
        #expect(exists("Procesados/2026-12/a.json"))
        #expect(exists("Procesados/Otros/a.json"))
    }

    @Test func noLeeSubcarpetas() async throws {
        try FileManager.default.createDirectory(at: folder.appending(path: "Otra"), withIntermediateDirectories: true)
        try write("Otra/card-c-9.json", Data(#"{"v":1,"id":"c-9","src":"card"}"#.utf8), modified: old)
        let report = await reconciler().run(folder: folder, now: now)
        #expect(report.recovered.isEmpty)
        #expect(try movements().isEmpty)
    }

    // MARK: - Estado

    @Test func borradosSeOlvidanALosTresMeses() {
        state.recordDeletion(captureID: "viejo", at: now.addingTimeInterval(-100 * 24 * 3600))
        state.recordDeletion(captureID: "nuevo", at: now.addingTimeInterval(-10 * 24 * 3600))
        state.pruneDeletions(now: now)
        #expect(!state.wasDeleted("viejo"))
        #expect(state.wasDeleted("nuevo"))
    }

    @Test func guardaElUltimoInforme() {
        var report = InboxReport(startedAt: now)
        report.recovered = [UUID()]
        report.unreadable = ["x.json"]
        state.lastReport = report
        #expect(state.lastReport == report)
    }

    @Test func bookmarkDeLaCarpeta() throws {
        #expect(!state.hasBookmark)
        #expect(state.resolveFolder() == nil)
        try state.setFolder(folder)
        #expect(state.resolveFolder()?.standardizedFileURL.resolvingSymlinksInPath()
            == folder.standardizedFileURL.resolvingSymlinksInPath())
        state.clearFolder()
        #expect(state.resolveFolder() == nil)
    }

    // MARK: - Bitácora

    @Test func laRecuperacionQuedaEnLaBitacoraAparte() async throws {
        let logDirectory = FileManager.default.temporaryDirectory.appending(path: "InboxLog-\(UUID().uuidString)")
        let log = CaptureLog(directory: logDirectory, version: "0", build: "0")
        _ = try await service().captureCard(
            CardRawInputs(merchant: "A", amount: "$1.00", cardName: "Visa"), captureID: "c-1")
        try writeCard(id: "c-1")
        try writeCard(id: "c-2")
        state.recordDeletion(captureID: "c-3", at: now)
        try writeCard(id: "c-3")
        _ = await reconciler(log: log).run(folder: folder, now: now)

        let summary = CaptureLogReader.summarize(log.lines())
        #expect(summary.invocations.isEmpty)
        let outcomes = Dictionary(uniqueKeysWithValues: summary.recoveries.compactMap { invocation in
            invocation.recovery.map { ($0.captureID ?? "", $0.outcome ?? "") }
        })
        #expect(outcomes == ["c-1": "alreadyPresent", "c-2": "created", "c-3": "deleted"])
        let created = try #require(summary.recoveries.first { $0.recovery?.captureID == "c-2" })
        #expect(created.events.map(\.ev) == [.rawSaved, .saved, .recovered])
    }
}
