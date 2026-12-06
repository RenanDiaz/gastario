import Foundation
import Testing
@testable import GastarioParsing

/// Archivos de la bandeja de capturas (SPEC Fase 7c).
struct InboxRecordParserTests {
    private func parse(_ json: String) throws -> InboxRecord {
        try InboxRecordParser.parse(Data(json.utf8))
    }

    @Test func compactCard() throws {
        let record = try parse(#"{"v":1,"id":"20261206-101500-123-4821","src":"card","at":"2026-12-06T10:15:00-05:00","merchant":"M/S Betty","amount":"$46.55","card":"Visa"}"#)
        #expect(record == InboxRecord(
            captureID: "20261206-101500-123-4821", kind: .card, capturedAt: panama("2026-12-06T10:15:00-05:00"),
            merchant: "M/S Betty", amount: "$46.55", cardName: "Visa"))
    }

    @Test func prettyPrintedWithVersionAsText() throws {
        let record = try parse("""
            {
              "v" : "1",
              "id" : "abc",
              "src" : "yappy",
              "content" : "Enviaste por Yappy"
            }
            """)
        #expect(record.kind == .yappy)
        #expect(record.captureID == "abc")
        #expect(record.content == "Enviaste por Yappy")
    }

    @Test func versionAsDecimalNumber() throws {
        #expect(try parse(#"{"v":1.0,"id":"a","src":"card"}"#).captureID == "a")
    }

    @Test func missingKeysAreEmpty() throws {
        let card = try parse(#"{"v":1,"id":"a","src":"card"}"#)
        #expect(card.merchant == "")
        #expect(card.amount == "")
        #expect(card.cardName == "")
        #expect(card.capturedAt == nil)
        let yappy = try parse(#"{"v":1,"id":"a","src":"yappy","merchant":null}"#)
        #expect(yappy.content == "")
        #expect(yappy.merchant == "")
    }

    @Test func amountAsNumberBecomesText() throws {
        #expect(try parse(#"{"v":1,"id":"a","src":"card","amount":46.55}"#).amount == "46.55")
    }

    /// Prueba C: el segundo `Save File`, después de `Current Location`, agrega la ubicación.
    @Test func ubicacionOpcional() throws {
        let numbers = try parse(#"{"v":1,"id":"a","src":"card","city":"Panamá","latitude":8.98,"longitude":-79.52}"#)
        #expect(numbers.city == "Panamá")
        #expect(numbers.latitude == 8.98)
        #expect(numbers.longitude == -79.52)
        let texts = try parse(#"{"v":1,"id":"a","src":"card","city":"","latitude":"8,98","longitude":" -79.52 "}"#)
        #expect(texts.city == nil)
        #expect(texts.latitude == 8.98)
        #expect(texts.longitude == -79.52)
        let missing = try parse(#"{"v":1,"id":"a","src":"card","latitude":"","longitude":"lejos"}"#)
        #expect(missing.city == nil && missing.latitude == nil && missing.longitude == nil)
    }

    @Test func idIsTrimmed() throws {
        #expect(try parse(#"{"v":1,"id":" a-1\n","src":"card"}"#).captureID == "a-1")
    }

    @Test func emptyIDThrows() {
        #expect(throws: InboxRecordError.missingCaptureID) { try parse(#"{"v":1,"id":"  ","src":"card"}"#) }
        #expect(throws: InboxRecordError.missingCaptureID) { try parse(#"{"v":1,"src":"card"}"#) }
    }

    @Test func unknownSourceThrows() {
        #expect(throws: InboxRecordError.unknownSource) { try parse(#"{"v":1,"id":"a","src":"manual"}"#) }
        #expect(throws: InboxRecordError.unknownSource) { try parse(#"{"v":1,"id":"a"}"#) }
    }

    @Test func otherVersionThrows() {
        #expect(throws: InboxRecordError.unsupportedVersion) { try parse(#"{"v":2,"id":"a","src":"card"}"#) }
        #expect(throws: InboxRecordError.unsupportedVersion) { try parse(#"{"id":"a","src":"card"}"#) }
    }

    @Test func notJSONThrows() {
        #expect(throws: InboxRecordError.notJSON) { try parse("v=1 id=a") }
        #expect(throws: InboxRecordError.notJSON) { try parse(#"{"v":1,"id":"a","src":"ca"#) }
        #expect(throws: InboxRecordError.notJSON) { try parse(#"[1, 2]"#) }
        #expect(throws: InboxRecordError.notJSON) { try InboxRecordParser.parse(Data()) }
    }

    @Test func dateWithAndWithoutFraction() throws {
        let plain = try parse(#"{"v":1,"id":"a","src":"card","at":"2026-12-06T10:15:00-05:00"}"#)
        #expect(plain.capturedAt == panama("2026-12-06T10:15:00-05:00"))
        let fraction = try parse(#"{"v":1,"id":"a","src":"card","at":"2026-12-06T10:15:00.250-05:00"}"#)
        #expect(fraction.capturedAt == panama("2026-12-06T10:15:00-05:00").addingTimeInterval(0.25))
        let utc = try parse(#"{"v":1,"id":"a","src":"card","at":"2026-12-06T15:15:00Z"}"#)
        #expect(utc.capturedAt == panama("2026-12-06T10:15:00-05:00"))
    }

    @Test func unreadableDateIsNil() throws {
        #expect(try parse(#"{"v":1,"id":"a","src":"card","at":"6 dic 2026, 10:15"}"#).capturedAt == nil)
        #expect(try parse(#"{"v":1,"id":"a","src":"card","at":12345}"#).capturedAt == nil)
    }

    @Test func byteOrderMarkIsIgnored() throws {
        let data = Data([0xEF, 0xBB, 0xBF]) + Data(#"{"v":1,"id":"a","src":"card"}"#.utf8)
        #expect(try InboxRecordParser.parse(data).captureID == "a")
    }

    /// El HTML de un Yappy sale intacto: comillas, saltos, tabuladores, U+00A0 y U+202F.
    @Test func htmlContentIsIntact() throws {
        let content = "<p class=\"monto\">Pagaste \"$1.23\"</p>\r\n<td>07 oct 2026 12:30 p.\u{00A0}m.</td>\n\tFecha\u{202F}x\\y"
        let object: [String: Any] = ["v": 1, "id": "a", "src": "yappy", "content": content]
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted])
        #expect(try InboxRecordParser.parse(data).content == content)
    }

    /// Q9: lo que escribió `Save File` con un `Dictionary` en el iPhone (6/12): JSON compacto,
    /// claves en otro orden, `v` como número, `/` escapada como `\/` y comillas tipográficas.
    @Test func archivoRealDeAtajos() throws {
        let record = try InboxRecordParser.parse(try Fixture.inbox("shortcuts-card.json"))
        #expect(record == InboxRecord(
            captureID: "20261206-103327-686-4564", kind: .card, capturedAt: panama("2026-12-06T10:33:27-05:00"),
            merchant: "Café \u{201C}Prueba\u{201D}", amount: "$1.23", cardName: "Prueba",
            content: "<p class=\"monto\">Pagaste \"$1.23\" a Café Ñandú</p>\nlínea 2\tcon tabulador y espacio duro: a b"))
    }

    @Test func realYappyBodyRoundTrips() throws {
        let body = try Fixture.yappy("sent-with-message.html")
        let data = try JSONSerialization.data(withJSONObject: ["v": 1, "id": "a", "src": "yappy", "content": body])
        #expect(try InboxRecordParser.parse(data).content == body)
    }
}
