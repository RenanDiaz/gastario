import Foundation
import GastarioCore
import OSLog
import UserNotifications

/// Bandeja de capturas (SPEC Fase 7c, C20): abre la carpeta elegida en Ajustes, corre la
/// conciliación y avisa si recuperó algo. Corre al pasar la app a `active` y al final de cada
/// intent (paso 7), después de guardar y notificar la captura actual.
///
/// Una sola corrida a la vez por proceso: si ya hay una, la nueva no hace nada.
@MainActor
final class InboxService {
    static let shared = InboxService()

    let state = InboxFolder(defaults: SharedModelContainer.defaults)
    private(set) var isRunning = false

    /// Corre la conciliación. `nil` si no hay carpeta o si ya había una corrida.
    @discardableResult
    func run(limit: Int = .max) async -> InboxReport? {
        guard !isRunning, let folder = state.resolveFolder() else { return nil }
        isRunning = true
        defer { isRunning = false }

        // La carpeta viene del selector de archivos: sin esto iOS no deja leerla.
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }

        let report = await InboxReconciler(
            container: SharedModelContainer.container, state: state, log: SharedCaptureLog.log
        ).run(folder: folder, now: .now, limit: limit)
        state.lastReport = report
        Logger.app.info(
            "Bandeja: \(report.recovered.count, privacy: .public) recuperados, \(report.reconciled, privacy: .public) conciliados, \(report.unreadable.count, privacy: .public) ilegibles")

        if let body = report.notificationBody {
            await Self.notifyRecovered(body: body)
        }
        return report
    }

    /// Una por corrida, con identificador fijo: reemplaza el aviso anterior. Sin "Responder": los
    /// recuperados quedan en "Sin nota". Tocarla abre la lista.
    private nonisolated static func notifyRecovered(body: String) async {
        let content = UNMutableNotificationContent()
        content.title = "Revisar movimiento"
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: NotificationIDs.inboxRecovered, content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
        } catch {
            Logger.app.error("No se pudo avisar de los recuperados: \(error.localizedDescription, privacy: .public)")
        }
    }
}
