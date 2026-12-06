import Foundation

/// Estado de la bandeja de capturas en el `UserDefaults` del App Group (SPEC Fase 7c; C4): el
/// bookmark de la carpeta, los `captureID` borrados desde la app y el informe de la última
/// conciliación. Fuera de SwiftData, como el respaldo.
public struct InboxFolder {
    private let defaults: UserDefaults

    private enum Key {
        static let bookmark = "inbox.bookmark"
        static let deletedCaptureIDs = "inbox.deletedCaptureIDs"
        static let lastReport = "inbox.lastReport"
    }

    /// Meses que se recuerdan los borrados, igual que la bitácora y `Procesados/`.
    public static let retainedMonths = 3

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    // MARK: Carpeta

    public var hasBookmark: Bool { defaults.data(forKey: Key.bookmark) != nil }

    /// Guarda la carpeta elegida con `.fileImporter`. Quien llama ya abrió el acceso con
    /// `startAccessingSecurityScopedResource()`: sin eso iOS no deja crear el bookmark.
    public func setFolder(_ url: URL) throws {
        defaults.set(try url.bookmarkData(), forKey: Key.bookmark)
    }

    public func clearFolder() {
        defaults.removeObject(forKey: Key.bookmark)
    }

    /// La carpeta guardada. `nil` sin bookmark o si ya no resuelve (carpeta borrada). Un bookmark
    /// viejo que todavía resuelve se renueva.
    public func resolveFolder() -> URL? {
        guard let data = defaults.data(forKey: Key.bookmark) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale) else { return nil }
        if stale {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            if let fresh = try? url.bookmarkData() { defaults.set(fresh, forKey: Key.bookmark) }
        }
        return url
    }

    // MARK: Borrados

    /// Un movimiento con `captureID` borrado desde la app no se vuelve a recuperar de la bandeja
    /// (AC-40). Se recuerda 3 meses.
    public func recordDeletion(captureID: String, at date: Date = .now) {
        var deleted = deletedCaptureIDs
        deleted[captureID] = date
        store(deleted)
    }

    public func wasDeleted(_ captureID: String) -> Bool {
        deletedCaptureIDs[captureID] != nil
    }

    /// Olvida los borrados de hace más de 3 meses.
    public func pruneDeletions(now: Date) {
        guard let threshold = Calendar.panama.date(byAdding: .month, value: -Self.retainedMonths, to: now) else {
            return
        }
        store(deletedCaptureIDs.filter { $0.value >= threshold })
    }

    var deletedCaptureIDs: [String: Date] {
        (defaults.dictionary(forKey: Key.deletedCaptureIDs) as? [String: Date]) ?? [:]
    }

    private func store(_ deleted: [String: Date]) {
        defaults.set(deleted, forKey: Key.deletedCaptureIDs)
    }

    // MARK: Última conciliación

    public var lastReport: InboxReport? {
        get {
            defaults.data(forKey: Key.lastReport).flatMap { try? JSONDecoder().decode(InboxReport.self, from: $0) }
        }
        nonmutating set {
            defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.lastReport)
        }
    }
}

extension Calendar {
    /// Gregoriano en `America/Panama`.
    static var panama: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = CaptureLogCoding.panama
        return calendar
    }
}
