// Übernommen aus Paper to me (ScanCore/TextRecognizer.swift, Stand paper-to-me@18c4191).
import CoreGraphics
import Foundation
import ImageIO
import Vision

/// Eine erkannte Textzeile. `box` ist normalisiert (0…1) mit Ursprung unten links, wie Vision sie liefert.
public struct RecognizedLine: Codable, Equatable, Sendable {
    public var text: String
    public var box: CGRect

    public init(text: String, box: CGRect) {
        self.text = text
        self.box = box
    }
}

/// Der erkannte Text einer Seite.
public struct RecognizedPage: Codable, Equatable, Sendable {
    public var lines: [RecognizedLine]
    /// Neigung des Textes in Radiant, gegen den Uhrzeigersinn; 0 bei geraden Seiten oder ohne lange Zeilen.
    /// Wird nicht mitgespeichert und zählt beim Vergleich nicht, damit eine geladene Seite der erkannten gleicht.
    public var skew: CGFloat = 0

    private enum CodingKeys: CodingKey { case lines }

    public init(lines: [RecognizedLine], skew: CGFloat = 0) {
        self.lines = lines
        self.skew = skew
    }

    public static func == (a: RecognizedPage, b: RecognizedPage) -> Bool { a.lines == b.lines }

    public var text: String { lines.map(\.text).joined(separator: "\n") }
}

public enum TextRecognizerError: Error, LocalizedError, Equatable {
    case unreadableImage(String)
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .unreadableImage(let name): return loc("Seite \(name) ist nicht lesbar.", "Page \(name) cannot be read.")
        case .timedOut:
            // Neutral formuliert; was der Nutzer als Nächstes tun kann, ergänzt die jeweilige App.
            return loc("Die Texterkennung von macOS hat nicht reagiert.",
                       "The macOS text recognition did not respond.")
        }
    }
}

/// Lässt genau einen Aufrufer durch (Ergebnis oder Zeitablauf, je nachdem, was zuerst kommt).
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    init() {}
    func claim() -> Bool { lock.withLock { if done { return false }; done = true; return true } }
}

/// Führt blockierende Arbeit auf einem eigenen Thread aus und gibt nach `seconds` auf. Gebraucht für Vision:
/// Am 16.11.2026 blieb `VNImageRequestHandler.perform` einmal unbegrenzt in einem internen Semaphor hängen.
/// Der hängende Thread lässt sich nicht abbrechen; die App meldet den Fehler aber und bleibt bedienbar.
public func runWithTimeout<T: Sendable>(seconds: TimeInterval, timeoutError: Error,
                                        _ work: @escaping @Sendable () throws -> T) async throws -> T {
    let once = OnceFlag()
    return try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try work() }
            if once.claim() { continuation.resume(with: result) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
            if once.claim() { continuation.resume(throwing: timeoutError) }
        }
    }
}

/// Lokale Texterkennung mit Apple Vision. Läuft auf dem Mac, ohne Netz und ohne Kosten.
public enum TextRecognizer {
    /// Voreinstellung, wenn die App keine Sprachen übergibt.
    public static let languages = ["de-DE", "en-US"]

    /// Alle Sprachen, die Vision auf diesem Mac erkennt, als Kennungen wie „de-DE“.
    public static func supportedLanguages() -> [String] {
        (try? request(languages: languages).supportedRecognitionLanguages()) ?? languages
    }

    /// Normal dauert eine Seite unter 2 Sekunden.
    public static let pageTimeout: TimeInterval = 60

    /// Wie `recognize(jpegURL:)`, aber mit Zeitgrenze (siehe `runWithTimeout`).
    public static func recognize(jpegURL url: URL, timeout: TimeInterval) async throws -> RecognizedPage {
        try await runWithTimeout(seconds: timeout, timeoutError: TextRecognizerError.timedOut) {
            try recognize(jpegURL: url)
        }
    }

    public static func recognize(jpegURL url: URL) throws -> RecognizedPage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw TextRecognizerError.unreadableImage(url.lastPathComponent) }
        return try recognize(image)
    }

    public static func recognize(_ image: CGImage) throws -> RecognizedPage {
        try recognize(image, languages: languages)
    }

    /// Mit Zeitgrenze (siehe `runWithTimeout`) und gewählten Sprachen, die wichtigste zuerst.
    public static func recognize(_ image: CGImage, languages: [String],
                                 timeout: TimeInterval) async throws -> RecognizedPage {
        try await runWithTimeout(seconds: timeout, timeoutError: TextRecognizerError.timedOut) {
            try recognize(image, languages: languages)
        }
    }

    /// `languages` nennt die wichtigste Sprache zuerst. Unbekannte Kennungen werden übergangen; bleibt keine übrig,
    /// gilt die Voreinstellung.
    public static func recognize(_ image: CGImage, languages: [String]) throws -> RecognizedPage {
        let supported = supportedLanguages()
        let known = languages.filter(supported.contains)
        let request = request(languages: known.isEmpty ? Self.languages : known)
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let lines = (request.results ?? []).compactMap { observation -> RecognizedLine? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : RecognizedLine(text: text, box: observation.boundingBox)
        }
        return RecognizedPage(lines: sortedInReadingOrder(lines),
                              skew: skew(of: request.results ?? [], in: CGSize(width: image.width, height: image.height)))
    }

    /// Mittlere Neigung der Zeilen über mindestens ein Viertel der Breite; bei kürzeren streut der Winkel zu stark.
    private static func skew(of lines: [VNRecognizedTextObservation], in size: CGSize) -> CGFloat {
        let angles = lines.filter { $0.boundingBox.width > 0.25 }.map {
            atan2(($0.topRight.y - $0.topLeft.y) * size.height, ($0.topRight.x - $0.topLeft.x) * size.width)
        }.sorted()
        return angles.isEmpty ? 0 : angles[angles.count / 2]
    }

    private static func request(languages: [String]) -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = languages
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = needsDetection(languages)
        return request
    }

    /// Vision liest sonst nur die Schrift der ersten Sprache: Japanisch nach Deutsch bliebe leer, Deutsch nach
    /// Japanisch verlöre die Umlaute.
    static func needsDetection(_ languages: [String]) -> Bool {
        languages.count > 1 && languages.contains { Locale.Language(identifier: $0).script != .latin }
    }

    /// Von oben nach unten, innerhalb einer Zeile von links nach rechts.
    public static func sortedInReadingOrder(_ lines: [RecognizedLine]) -> [RecognizedLine] {
        lines.sorted { a, b in
            let sameRow = abs(a.box.midY - b.box.midY) < min(a.box.height, b.box.height) / 2
            return sameRow ? a.box.minX < b.box.minX : a.box.midY > b.box.midY
        }
    }
}
