import Foundation
import Observation

/// Tocar una notificación abre el detalle del movimiento con la nota lista para escribir (C15,
/// C21). El delegate deja aquí el ID; la lista navega y el detalle enfoca el campo de nota.
@MainActor @Observable
final class NotificationRouter {
    static let shared = NotificationRouter()

    /// Lo pone el delegate y lo limpia `MovementListView` al navegar. Puede llegar antes de que
    /// exista la vista (arranque en frío desde la notificación).
    var movementToOpen: UUID?
    /// Lo limpia `MovementDetailView` al enfocar el campo de nota.
    var noteToEdit: UUID?
    /// Tocar el aviso de recuperados de la bandeja (Fase 7c) vuelve a la lista. Lo limpia
    /// `MovementListView`.
    var showList = false
}
