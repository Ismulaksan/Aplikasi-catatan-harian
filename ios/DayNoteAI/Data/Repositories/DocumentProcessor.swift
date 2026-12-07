import Foundation
import Compression
import PDFKit
import Vision
import DayNoteCore

public struct ExtractedDocumentContent: Sendable {
    public var text: String
    public var status: DocumentProcessingStatus
    public var errorMessage: String?
}

/// Controlled on-device document text extraction supporting PDF, TXT, Markdown, DOCX (pure-Swift
/// ZIP + zlib `word/document.xml` reader compatible with iOS & macOS), and Images (Vision OCR).
/// Never fabricates document summaries when extraction fails (spec §14).
public final class DocumentProcessor: Sendable {
    public init() {}

    public func extractText(from fileURL: URL) async -> ExtractedDocumentContent {
        let ext = fileURL.pathExtension.lowercased()
        switch ext {
        case "txt", "md", "markdown", "csv", "json":
            return extractPlainText(from: fileURL)
        case "pdf":
            return extractPDF(from: fileURL)
        case "docx":
            return extractDOCX(from: fileURL)
        case "png", "jpg", "jpeg", "heic", "tiff":
            return await extractImageOCR(from: fileURL)
        case "m4a", "wav", "mp3", "aac":
            return ExtractedDocumentContent(
                text: "",
                status: .unsupported,
                errorMessage: "Audio imported. On-device transcription requires Speech recognition permission and audio transcription flow."
            )
        default:
            return ExtractedDocumentContent(
                text: "",
                status: .unsupported,
                errorMessage: "Unsupported document format (.\(ext)). Supported: PDF, DOCX, TXT, Markdown, Image."
            )
        }
    }

    private func extractPlainText(from url: URL) -> ExtractedDocumentContent {
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            return ExtractedDocumentContent(
                text: text.trimmed,
                status: text.trimmed.isEmpty ? .failed : .indexed,
                errorMessage: text.trimmed.isEmpty ? "File contains no readable text." : nil
            )
        } catch {
            return ExtractedDocumentContent(text: "", status: .failed, errorMessage: error.localizedDescription)
        }
    }

    private func extractPDF(from url: URL) -> ExtractedDocumentContent {
        guard let doc = PDFDocument(url: url) else {
            return ExtractedDocumentContent(text: "", status: .failed, errorMessage: "Unable to open PDF document.")
        }
        var pages: [String] = []
        for idx in 0 ..< doc.pageCount {
            if let page = doc.page(at: idx), let text = page.string?.trimmed, !text.isEmpty {
                pages.append(text)
            }
        }
        let combined = pages.joined(separator: "\n\n")
        if combined.isEmpty {
            return ExtractedDocumentContent(
                text: "",
                status: .failed,
                errorMessage: "No selectable text found in PDF (it may be a scanned image PDF)."
            )
        }
        return ExtractedDocumentContent(text: combined, status: .indexed, errorMessage: nil)
    }

    /// Reads `word/document.xml` from a standard OOXML `.docx` ZIP archive on both iOS and macOS.
    private func extractDOCX(from url: URL) -> ExtractedDocumentContent {
        guard let data = try? Data(contentsOf: url),
              let xmlData = Self.extractZipEntry(named: "word/document.xml", from: data),
              let xmlString = String(data: xmlData, encoding: .utf8)
        else {
            return ExtractedDocumentContent(
                text: "",
                status: .failed,
                errorMessage: "Could not read word/document.xml from DOCX archive."
            )
        }
        let plain = xmlString
            .replacingOccurrences(of: "</w:p>", with: "\n")
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .trimmed

        if plain.isEmpty {
            return ExtractedDocumentContent(text: "", status: .failed, errorMessage: "DOCX contains no readable text.")
        }
        return ExtractedDocumentContent(text: plain, status: .indexed, errorMessage: nil)
    }

    /// Minimal ZIP Central Directory reader + raw DEFLATE decompression via Apple's `Compression` framework.
    private static func extractZipEntry(named target: String, from archive: Data) -> Data? {
        let bytes = [UInt8](archive)
        let count = bytes.count
        guard count >= 22 else { return nil }

        // Locate End of Central Directory signature (0x06054b50)
        var eocdOffset: Int?
        let searchStart = max(0, count - 65_557)
        for i in stride(from: count - 22, through: searchStart, by: -1) {
            if bytes[i] == 0x50, bytes[i + 1] == 0x4B, bytes[i + 2] == 0x05, bytes[i + 3] == 0x06 {
                eocdOffset = i
                break
            }
        }
        guard let eocd = eocdOffset else { return nil }
        let cdOffset = Int(readUInt32(bytes, eocd + 16))
        let totalEntries = Int(readUInt16(bytes, eocd + 10))
        var cursor = cdOffset

        for _ in 0 ..< totalEntries {
            guard cursor + 46 <= count,
                  bytes[cursor] == 0x50, bytes[cursor + 1] == 0x4B,
                  bytes[cursor + 2] == 0x01, bytes[cursor + 3] == 0x02
            else { break }

            let compressionMethod = readUInt16(bytes, cursor + 10)
            let compressedSize = Int(readUInt32(bytes, cursor + 20))
            let uncompressedSize = Int(readUInt32(bytes, cursor + 24))
            let nameLen = Int(readUInt16(bytes, cursor + 28))
            let extraLen = Int(readUInt16(bytes, cursor + 30))
            let commentLen = Int(readUInt16(bytes, cursor + 32))
            let localHeaderOffset = Int(readUInt32(bytes, cursor + 42))

            let nameStart = cursor + 46
            guard nameStart + nameLen <= count else { break }
            let entryName = String(bytes: bytes[nameStart ..< (nameStart + nameLen)], encoding: .utf8) ?? ""
            cursor = nameStart + nameLen + extraLen + commentLen

            if entryName == target {
                guard localHeaderOffset + 30 <= count else { return nil }
                let localNameLen = Int(readUInt16(bytes, localHeaderOffset + 26))
                let localExtraLen = Int(readUInt16(bytes, localHeaderOffset + 28))
                let payloadStart = localHeaderOffset + 30 + localNameLen + localExtraLen
                let payloadEnd = payloadStart + compressedSize
                guard payloadEnd <= count else { return nil }
                let compressed = Data(bytes[payloadStart ..< payloadEnd])

                if compressionMethod == 0 {
                    return compressed
                } else if compressionMethod == 8 {
                    let capacity = max(uncompressedSize, compressedSize * 4, 4096)
                    var output = Data(count: capacity)
                    let decodedCount = output.withUnsafeMutableBytes { dstPtr -> Int in
                        compressed.withUnsafeBytes { srcPtr -> Int in
                            guard let dst = dstPtr.bindMemory(to: UInt8.self).baseAddress,
                                  let src = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                            return compression_decode_buffer(dst, capacity, src, compressed.count, nil, COMPRESSION_ZLIB)
                        }
                    }
                    guard decodedCount > 0 else { return nil }
                    output.count = decodedCount
                    return output
                }
                return nil
            }
        }
        return nil
    }

    private static func readUInt16(_ b: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(b[offset]) | (UInt16(b[offset + 1]) << 8)
    }

    private static func readUInt32(_ b: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(b[offset])
            | (UInt32(b[offset + 1]) << 8)
            | (UInt32(b[offset + 2]) << 16)
            | (UInt32(b[offset + 3]) << 24)
    }

    private func extractImageOCR(from url: URL) async -> ExtractedDocumentContent {
        await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { req, error in
                if let error {
                    continuation.resume(returning: ExtractedDocumentContent(text: "", status: .failed, errorMessage: error.localizedDescription))
                    return
                }
                let observations = (req.results as? [VNRecognizedTextObservation]) ?? []
                let lines = observations.compactMap { $0.topCandidates(1).first?.string }
                let text = lines.joined(separator: "\n").trimmed
                if text.isEmpty {
                    continuation.resume(returning: ExtractedDocumentContent(text: "", status: .failed, errorMessage: "No text detected in image."))
                } else {
                    continuation.resume(returning: ExtractedDocumentContent(text: text, status: .indexed, errorMessage: nil))
                }
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["id-ID", "en-US"]

            let handler = VNImageRequestHandler(url: url, options: [:])
            do {
                try handler.perform([request])
            } catch {
                continuation.resume(returning: ExtractedDocumentContent(text: "", status: .failed, errorMessage: error.localizedDescription))
            }
        }
    }
}
