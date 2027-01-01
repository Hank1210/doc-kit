import CoreGraphics
@testable import DocKit
import XCTest

final class TextRecognizerTests: XCTestCase {
    override func tearDown() {
        Localization.current = .de
        super.tearDown()
    }

    func testRecognizesGermanTestPage() throws {
        try requireTextRecognition()
        let page = try TextRecognizer.recognize(TestImages.page(heading: "Stromrechnung Mai", line: "Test-Scanner Seite 1"))
        XCTAssertTrue(page.text.contains("Stromrechnung"), page.text)
        XCTAssertTrue(page.text.contains("Test-Scanner"), page.text)
        // Überschrift oben steht vor der kleineren Zeile darunter.
        XCTAssertTrue(page.lines.first?.text.contains("Stromrechnung") ?? false)
        // Kästen sind normalisiert, Ursprung unten links: die Überschrift liegt in der oberen Hälfte.
        let box = try XCTUnwrap(page.lines.first?.box)
        XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).contains(box))
        XCTAssertGreaterThan(box.midY, 0.5)
    }

    func testRecognizesJPEGFileWithTimeout() async throws {
        try requireTextRecognition()
        let url = try TestImages.jpegFile(TestImages.page(heading: "Kontoauszug", line: "Seite 2"))
        defer { try? FileManager.default.removeItem(at: url) }
        let page = try await TextRecognizer.recognize(jpegURL: url, timeout: TextRecognizer.pageTimeout)
        XCTAssertTrue(page.text.contains("Kontoauszug"), page.text)
    }

    func testChosenLanguages() async throws {
        try requireTextRecognition()
        let image = TestImages.page(heading: "今日は天気がいい", line: "Größe der Straße")
        let page = try await TextRecognizer.recognize(image, languages: ["de-DE", "ja-JP"], timeout: 180)
        XCTAssertTrue(page.text.contains("天気"), page.text)
        XCTAssertTrue(page.text.contains("Größe der Straße"), page.text)
    }

    func testSkewOfTiltedPage() throws {
        try requireTextRecognition()
        let line = "Die Gemeinde hat mehrere Wege erneuert und Bäume gepflanzt"
        for degrees in [-2.0, 0, 2] {
            let page = try TextRecognizer.recognize(TestImages.page(heading: "", line: line, degrees: degrees))
            XCTAssertEqual(Double(page.skew) * 180 / .pi, degrees, accuracy: 0.6)
        }
    }

    /// Gespeicherte Seiten behalten ihr Format.
    func testSkewIsNotStored() throws {
        let data = try JSONEncoder().encode(RecognizedPage(lines: [], skew: 0.1))
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #"{"lines":[]}"#)
        XCTAssertEqual(try JSONDecoder().decode(RecognizedPage.self, from: data), RecognizedPage(lines: [], skew: 0.1))
    }

    func testUnknownLanguagesFallBack() throws {
        try requireTextRecognition()
        let page = try TextRecognizer.recognize(TestImages.page(heading: "Rechnung", line: "Zeile"), languages: ["xx-XX"])
        XCTAssertTrue(page.text.contains("Rechnung"), page.text)
    }

    func testSupportedLanguagesIncludeDefaults() {
        XCTAssertTrue(Set(TextRecognizer.supportedLanguages()).isSuperset(of: TextRecognizer.languages))
    }

    func testDetectionOnlyForOtherScripts() {
        XCTAssertFalse(TextRecognizer.needsDetection(TextRecognizer.languages))
        XCTAssertFalse(TextRecognizer.needsDetection(["ja-JP"]))
        for other in ["ja-JP", "ko-KR", "zh-Hans", "yue-Hant", "ru-RU", "ars-SA", "th-TH", "hi-IN"] {
            XCTAssertTrue(TextRecognizer.needsDetection(["de-DE", other]), other)
        }
    }

    func testUnreadableImage() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).jpg")
        XCTAssertThrowsError(try TextRecognizer.recognize(jpegURL: url)) {
            XCTAssertEqual($0 as? TextRecognizerError, .unreadableImage(url.lastPathComponent))
        }
    }

    func testReadingOrder() {
        let lines = [RecognizedLine(text: "unten", box: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.02)),
                     RecognizedLine(text: "oben rechts", box: CGRect(x: 0.6, y: 0.9, width: 0.2, height: 0.02)),
                     RecognizedLine(text: "oben links", box: CGRect(x: 0.1, y: 0.905, width: 0.2, height: 0.02))]
        XCTAssertEqual(TextRecognizer.sortedInReadingOrder(lines).map(\.text), ["oben links", "oben rechts", "unten"])
    }

    func testPageTextJoinsLines() {
        let page = RecognizedPage(lines: [RecognizedLine(text: "a", box: .zero), RecognizedLine(text: "b", box: .zero)])
        XCTAssertEqual(page.text, "a\nb")
    }

    /// Die Meldungen nennen keine Bedienelemente einer bestimmten App.
    func testMessagesAreAppNeutral() {
        Localization.current = .de
        XCTAssertEqual(TextRecognizerError.timedOut.errorDescription, "Die Texterkennung von macOS hat nicht reagiert.")
        XCTAssertEqual(TextRecognizerError.unreadableImage("3.jpg").errorDescription, "Seite 3.jpg ist nicht lesbar.")
        Localization.current = .en
        XCTAssertEqual(TextRecognizerError.timedOut.errorDescription, "The macOS text recognition did not respond.")
        XCTAssertEqual(TextRecognizerError.unreadableImage("3.jpg").errorDescription, "Page 3.jpg cannot be read.")
    }
}

final class TimeoutTests: XCTestCase {
    func testHangingWorkGivesUpInTime() async {
        let start = Date()
        do {
            _ = try await runWithTimeout(seconds: 0.3, timeoutError: TextRecognizerError.timedOut) { () -> Int in
                Thread.sleep(forTimeInterval: 3); return 1
            }
            XCTFail("hätte aufgeben müssen")
        } catch {
            XCTAssertEqual(error as? TextRecognizerError, .timedOut)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    func testResultAndErrorsPassThrough() async throws {
        let value = try await runWithTimeout(seconds: 5, timeoutError: TextRecognizerError.timedOut) { 42 }
        XCTAssertEqual(value, 42)
        do {
            _ = try await runWithTimeout(seconds: 5, timeoutError: TextRecognizerError.timedOut) { () -> Int in
                throw TextRecognizerError.unreadableImage("x")
            }
            XCTFail("Fehler hätte durchgereicht werden müssen")
        } catch {
            XCTAssertEqual(error as? TextRecognizerError, .unreadableImage("x"))
        }
    }
}
