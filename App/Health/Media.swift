import AVFoundation
import PDFKit
import UIKit
import UniformTypeIdentifiers

/// Turns whatever someone hands over into something the coach can read.
enum Media {
    static let maxPDF = 20_000_000

    /// Photos shrink to what the model can use, which also strips location data.
    static func photo(_ image: UIImage, name: String = "Photo", maxSide: CGFloat = 1568) throws -> Attachment {
        let scale = min(1, maxSide / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.82) { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        return try AttachmentFiles.save(data, kind: .image, name: name, mime: "image/jpeg")
    }

    static let fileTypes: [UTType] = [.pdf, .image, .commaSeparatedText, .plainText, .json, .xml]

    static func file(_ url: URL) throws -> Attachment {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let type = try url.resourceValues(forKeys: [.contentTypeKey]).contentType ?? .data
        let data = try Data(contentsOf: url)
        if type.conforms(to: .pdf) {
            guard data.count <= maxPDF else { throw StoreError("That PDF is over 20 MB. Try exporting a smaller version.") }
            guard let doc = PDFDocument(data: data) else { throw StoreError("That PDF won't open.") }
            guard !doc.isLocked else { throw StoreError("That PDF has a password. Save an unlocked copy and send that.") }
            guard doc.pageCount <= 100 else { throw StoreError("That PDF is over 100 pages. Send just the pages that matter.") }
            return try AttachmentFiles.save(data, kind: .pdf, name: url.lastPathComponent, mime: "application/pdf")
        }
        if type.conforms(to: .image) {
            guard let i = UIImage(data: data) else { throw StoreError("That image won't open.") }
            return try photo(i, name: url.lastPathComponent)
        }
        guard data.count <= 400_000, let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw StoreError("That file is too big for me to read in one go. Try a smaller export.")
        }
        return try AttachmentFiles.save(Data(text.utf8), kind: .text, name: url.lastPathComponent, mime: "text/plain")
    }
}
