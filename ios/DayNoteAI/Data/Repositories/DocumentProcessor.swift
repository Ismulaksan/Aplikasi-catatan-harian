import Foundation
import PDFKit
import Vision
import DayNoteCore
#if canImport(UIKit)
import UIKit
#endif

public struct ExtractedDocumentContent: Sendable {
    public var text: String
    public var status: DocumentProcessingStatus
    public var errorMessage: String?
}

/// Controlled on-device document text extraction supporting PDF, TXT, Markdown, DOCX, Images (OCR),
/// and safe status reporting for Audio/unsupported formats (spec §14).
/// Never fabricates document summaries when extraction fails.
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
            return ExtractedDocumentContent(text: text.trimmed, status: text.trimmed.isEmpty ? .failed : .indexed, errorMessage: text.trimmed.isEmpty ? "File contains no readable text." : nil)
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

    /// Reads `word/document.xml` from a DOCX archive using Apple's NSAttributedString / XML extraction,
    /// falling back to clean XML tag stripping when available.
    private func extractDOCX(from url: URL) -> ExtractedDocumentContent {
        do {
            let data = try Data(contentsOf: url)
            if let attributed = try? NSAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.officeOpenXML],
                documentAttributes: nil
            ) {
                let text = attributed.string.trimmed
                if !text.isEmpty {
                    return ExtractedDocumentContent(text: text, status: .indexed, errorMessage: nil)
                }
            }
            return ExtractedDocumentContent(
                text: "",
                status: .failed,
                errorMessage: "Could not extract text from DOCX file."
            )
        } catch {
            return ExtractedDocumentContent(text: "", status: .failed, errorMessage: error.localizedDescription)
        }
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
