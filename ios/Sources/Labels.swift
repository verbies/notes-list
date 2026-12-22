import UIKit
import PDFKit
import UniformTypeIdentifiers

/// Shipping labels: PDFs shared to Notes (or added from Files), kept on this phone.
/// Each page is rendered to an image for the Labels tab; sharing combines every label into one PDF to print.
enum LabelStore {
    struct Label: Codable {
        var id: String
        var name: String
        var added: Double
        var pages: Int
    }

    static var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("labels", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private static var indexURL: URL { dir.appendingPathComponent("index.json") }

    static func list() -> [Label] {
        guard let d = try? Data(contentsOf: indexURL), let l = try? JSONDecoder().decode([Label].self, from: d) else { return [] }
        return l
    }

    private static func save(_ l: [Label]) {
        if let d = try? JSONEncoder().encode(l) { try? d.write(to: indexURL, options: .atomic) }
    }

    /// Copies a PDF in and renders its pages. Returns how many labels (pages) were added.
    @discardableResult
    static func importPDF(_ url: URL) -> Int {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let doc = PDFDocument(data: data), doc.pageCount > 0 else { return 0 }
        let id = UUID().uuidString
        try? data.write(to: dir.appendingPathComponent("\(id).pdf"), options: .atomic)
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i), let jpg = render(page)?.jpegData(compressionQuality: 0.82) else { continue }
            try? jpg.write(to: dir.appendingPathComponent("\(id)-\(i).jpg"), options: .atomic)
        }
        var name = url.deletingPathExtension().lastPathComponent
        name = name.replacingOccurrences(of: "_", with: " ")
        var l = list()
        l.insert(Label(id: id, name: name, added: Date().timeIntervalSince1970 * 1000, pages: doc.pageCount), at: 0)
        save(l)
        // Files shared to the app land in its Inbox; tidy up the copy
        if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
        return doc.pageCount
    }

    /// Page as an image about 1100 px on its long side, on white, the right way up
    private static func render(_ page: PDFPage) -> UIImage? {
        let box = page.bounds(for: .mediaBox)
        let rotated = abs(page.rotation) % 180 == 90
        let size = rotated ? CGSize(width: box.height, height: box.width) : box.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = 1100 / max(size.width, size.height)
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: target, format: fmt).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: target))
            page.thumbnail(of: target, for: .mediaBox).draw(in: CGRect(origin: .zero, size: target))
        }
    }

    static func delete(_ id: String) {
        var l = list()
        guard let k = l.firstIndex(where: { $0.id == id }) else { return }
        let lb = l.remove(at: k)
        save(l)
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(id).pdf"))
        for i in 0..<lb.pages { try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(id)-\(i).jpg")) }
    }

    static func clearAll() {
        for lb in list() { delete(lb.id) }
    }

    static func move(_ id: String, by delta: Int) {
        var l = list()
        guard let k = l.firstIndex(where: { $0.id == id }) else { return }
        let n = max(0, min(l.count - 1, k + delta))
        l.insert(l.remove(at: k), at: n)
        save(l)
    }

    /// What the Labels tab shows: names, dates and each page as an image
    static func payload() -> [[String: Any]] {
        list().map { lb in
            var pages: [String] = []
            for i in 0..<lb.pages {
                if let d = try? Data(contentsOf: dir.appendingPathComponent("\(lb.id)-\(i).jpg")) {
                    pages.append("data:image/jpeg;base64," + d.base64EncodedString())
                }
            }
            return ["id": lb.id, "name": lb.name, "added": lb.added, "pages": pages]
        }
    }

    /// Every label, in order, as one PDF (original pages, so it prints sharp)
    static func combinedPDF() -> URL? {
        let out = PDFDocument()
        for lb in list() {
            guard let doc = PDFDocument(url: dir.appendingPathComponent("\(lb.id).pdf")) else { continue }
            for i in 0..<doc.pageCount {
                if let p = doc.page(at: i)?.copy() as? PDFPage { out.insert(p, at: out.pageCount) }
            }
        }
        guard out.pageCount > 0 else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Shipping labels.pdf")
        try? FileManager.default.removeItem(at: url)
        return out.write(to: url) ? url : nil
    }
}

extension WebViewController: UIDocumentPickerDelegate {
    func sendLabels() {
        send(["labels": LabelStore.payload()])
    }

    func handleLabelMessage(_ type: String, _ body: [String: Any]) {
        switch type {
        case "labels":
            sendLabels()
        case "deleteLabel":
            if let id = body["id"] as? String { LabelStore.delete(id) }
            sendLabels()
        case "clearLabels":
            LabelStore.clearAll()
            sendLabels()
        case "moveLabel":
            if let id = body["id"] as? String, let d = body["by"] as? Int { LabelStore.move(id, by: d) }
            sendLabels()
        case "pickLabel":
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf], asCopy: true)
            picker.allowsMultipleSelection = true
            picker.delegate = self
            present(picker, animated: true)
        case "shareLabels":
            guard let url = LabelStore.combinedPDF() else { return }
            let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            if let pop = share.popoverPresentationController {
                pop.sourceView = view
                pop.sourceRect = CGRect(x: view.bounds.width - 60, y: view.safeAreaInsets.top + 30, width: 1, height: 1)
            }
            present(share, animated: true)
        default: break
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let n = urls.reduce(0) { $0 + LabelStore.importPDF($1) }
        sendLabels()
        if n == 0 { send(["toast": "That file couldn't be read as a PDF"]) }
    }

    /// A PDF shared to Notes from another app
    static func receive(_ url: URL) -> Bool {
        guard url.isFileURL, url.pathExtension.lowercased() == "pdf" || UTType(filenameExtension: url.pathExtension)?.conforms(to: .pdf) == true else { return false }
        let n = LabelStore.importPDF(url)
        AppRouter.shared.open("labels")
        AppRouter.shared.web?.sendLabels()
        if n == 0 { AppRouter.shared.web?.send(["toast": "That file couldn't be read as a PDF"]) }
        return true
    }
}
