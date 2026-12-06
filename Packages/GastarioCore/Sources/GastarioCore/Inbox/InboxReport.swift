import Foundation

/// Resultado de una conciliación de la bandeja de capturas (SPEC Fase 7c). Se guarda en el
/// `UserDefaults` del App Group para que Ajustes muestre la última.
public struct InboxReport: Codable, Equatable, Sendable {
    public var startedAt: Date
    /// Movimientos creados a partir de un archivo: no estaban en el store.
    public var recovered: [UUID] = []
    /// Archivos cuyo movimiento ya estaba (o se borró desde la app): se movieron a `Procesados/`.
    public var reconciled: Int = 0
    /// Archivos fuera de la gracia que no se pudieron leer. Se quedan donde están.
    public var unreadable: [String] = []
    /// Archivos dentro de la gracia de 10 minutos, o que iCloud todavía no bajó.
    public var pending: Int = 0
    /// Archivos que quedaron para la próxima corrida por el límite.
    public var deferred: Int = 0
    /// Archivos de `Procesados/` borrados por la retención.
    public var pruned: Int = 0
    /// La carpeta no se pudo abrir o listar.
    public var folderError: String?
    /// El store lanzó al recuperar: esos archivos se quedan para la próxima corrida.
    public var storeError: String?

    public init(startedAt: Date) {
        self.startedAt = startedAt
    }

    /// Texto de la notificación de recuperados (`INTENT.md`, Notificaciones). `nil` si no hubo.
    public var notificationBody: String? {
        switch recovered.count {
        case 0: nil
        case 1: "Recuperé 1 movimiento que no se guardó a tiempo."
        case let count: "Recuperé \(count) movimientos que no se guardaron a tiempo."
        }
    }
}
