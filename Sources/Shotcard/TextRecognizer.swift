import Foundation
import Vision
import os

/// What Vision found in a screenshot.
struct Recognition: Sendable, Equatable {
    var text: String
    var lineCount: Int
    /// The first web link in a QR code, if any.
    var link: URL?
    /// The rows of a table in the picture, tab-separated, worked out from where each piece of text sits.
    var table: String?

    static let empty = Recognition(text: "", lineCount: 0, link: nil)
    var hasText: Bool { lineCount > 0 }
}

/// On-device text and QR recognition with Vision. Nothing leaves the Mac.
enum TextRecognizer {
    private static let log = Logger(subsystem: "info.gabrimatic.shotcard", category: "vision")

    static func recognize(url: URL) async -> Recognition {
        var text = RecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.automaticallyDetectsLanguage = true
        text.usesLanguageCorrection = true
        var barcodes = DetectBarcodesRequest()
        barcodes.symbologies = [.qr]
        let textRequest = text, barcodeRequest = barcodes
        async let lines = run { try await textRequest.perform(on: url) }
        async let codes = run { try await barcodeRequest.perform(on: url) }
        let observations = await lines ?? []
        let found = observations.compactMap { $0.topCandidates(1).first?.string }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let placed = observations.compactMap { line -> TablePiece? in
            guard let string = line.topCandidates(1).first?.string else { return nil }
            let box = line.boundingBox.cgRect
            return TablePiece(text: string.trimmingCharacters(in: .whitespaces), x: box.minX, y: box.midY, height: box.height)
        }
        let link = (await codes ?? []).lazy.compactMap { $0.payloadString }.compactMap(webLink).first
        return Recognition(text: found.joined(separator: "\n"), lineCount: found.count, link: link, table: table(from: placed))
    }

    struct TablePiece: Sendable {
        var text: String
        var x: CGFloat
        var y: CGFloat
        var height: CGFloat
    }

    /// Vision reads a table column by column, so rows come from position: pieces at the same height
    /// form a row, left to right. The table is the rows sharing the most common column count, which
    /// leaves out a title or a toolbar above it.
    static func table(from pieces: [TablePiece]) -> String? {
        var rows: [[TablePiece]] = []
        for piece in pieces.filter({ !$0.text.isEmpty }).sorted(by: { $0.y > $1.y }) {
            if let last = rows.last?.first, abs(last.y - piece.y) < max(last.height, piece.height) * 0.6 {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        var counts: [Int: Int] = [:]
        for row in rows where row.count >= 2 { counts[row.count, default: 0] += 1 }
        guard let columns = counts.max(by: { ($0.value, $0.key) < ($1.value, $1.key) }), columns.value >= 2 else { return nil }
        return rows.filter { $0.count == columns.key }
            .map { $0.sorted { $0.x < $1.x }.map(\.text).joined(separator: "\t") }
            .joined(separator: "\n")
    }

    /// Only http and https links count. Anything else in a QR code (a Wi-Fi password, a
    /// custom scheme that could launch an app) is not offered as a link.
    static func webLink(_ payload: String) -> URL? {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    private static func run<T: Sendable>(_ body: @Sendable () async throws -> T) async -> T? {
        do { return try await body() } catch {
            log.error("vision request failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
