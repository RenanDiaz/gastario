import Foundation

/// Un archivo de la bandeja de capturas (SPEC Fase 7c, C20): lo que el atajo vio, escrito
/// **antes** de llamar a Gastario.
public struct InboxRecord: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable {
        case card
        case yappy
    }

    /// Opaco: la app no lo interpreta, solo lo compara.
    public var captureID: String
    public var kind: Kind
    /// `Current Date` del atajo. `nil` si falta o no se lee: el conciliador usa la fecha de
    /// modificación del archivo.
    public var capturedAt: Date?
    /// Tarjeta: de Wallet, tal cual. `""` si falta, igual que un parámetro `nil` en el intent.
    public var merchant: String
    public var amount: String
    public var cardName: String
    /// Tarjeta: de `Current Location`, si el atajo reescribió el archivo después de obtenerla
    /// (segundo `Save File`). `nil` si falta o está vacía.
    public var city: String?
    public var latitude: Double?
    public var longitude: Double?
    /// Yappy: `Content` del correo, tal cual. `""` si falta.
    public var content: String

    public init(
        captureID: String, kind: Kind, capturedAt: Date? = nil,
        merchant: String = "", amount: String = "", cardName: String = "",
        city: String? = nil, latitude: Double? = nil, longitude: Double? = nil, content: String = ""
    ) {
        self.captureID = captureID
        self.kind = kind
        self.capturedAt = capturedAt
        self.merchant = merchant
        self.amount = amount
        self.cardName = cardName
        self.city = city
        self.latitude = latitude
        self.longitude = longitude
        self.content = content
    }
}

public enum InboxRecordError: Error, Equatable, Sendable {
    /// No es JSON, o no es un objeto.
    case notJSON
    /// `v` falta o no es 1.
    case unsupportedVersion
    /// `id` falta o está vacío.
    case missingCaptureID
    /// `src` falta o no es `card` ni `yappy`.
    case unknownSource
}

/// Lee un archivo de la bandeja. Tolerante con lo que Atajos pueda escribir: JSON compacto o con
/// saltos de línea, `v` como número o como texto, y valores de texto que lleguen como número.
public enum InboxRecordParser {
    public static func parse(_ data: Data) throws -> InboxRecord {
        let object = try? JSONSerialization.jsonObject(with: withoutBOM(data))
        guard let dictionary = object as? [String: Any] else { throw InboxRecordError.notJSON }

        guard let version = text(dictionary["v"]).flatMap({ Double($0) }), version == 1 else {
            throw InboxRecordError.unsupportedVersion
        }
        guard let id = text(dictionary["id"])?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
            throw InboxRecordError.missingCaptureID
        }
        guard let kind = text(dictionary["src"]).flatMap(InboxRecord.Kind.init(rawValue:)) else {
            throw InboxRecordError.unknownSource
        }

        return InboxRecord(
            captureID: id,
            kind: kind,
            capturedAt: text(dictionary["at"]).flatMap(date),
            merchant: text(dictionary["merchant"]) ?? "",
            amount: text(dictionary["amount"]) ?? "",
            cardName: text(dictionary["card"]) ?? "",
            city: text(dictionary["city"]).flatMap { $0.isEmpty ? nil : $0 },
            latitude: coordinate(dictionary["latitude"]),
            longitude: coordinate(dictionary["longitude"]),
            content: text(dictionary["content"]) ?? "")
    }

    /// Texto tal cual; un número se convierte a texto (Atajos podría escribir `amount` o `v` como
    /// número). `null`, objetos y listas → `nil`. En Linux `JSONSerialization` puede devolver
    /// `Int` o `Double` en vez de `NSNumber`.
    private static func text(_ value: Any?) -> String? {
        switch value {
        case let string as String: string
        case let number as NSNumber: number.stringValue
        case let int as Int: String(int)
        case let double as Double: String(double)
        default: nil
        }
    }

    /// Número, o texto con punto o coma decimal (`8.98`, `"8,98"`). Vacío o ilegible → `nil`: una
    /// coordenada inventada es peor que ninguna.
    private static func coordinate(_ value: Any?) -> Double? {
        guard let raw = text(value)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        guard let number = Double(raw.replacingOccurrences(of: ",", with: ".")), number.isFinite else { return nil }
        return number
    }

    /// ISO 8601 con hora, con o sin fracción de segundo.
    private static func date(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for options: ISO8601DateFormatter.Options in [
            [.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds],
        ] {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = options
            if let date = formatter.date(from: trimmed) { return date }
        }
        return nil
    }

    private static func withoutBOM(_ data: Data) -> Data {
        data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data
    }
}
