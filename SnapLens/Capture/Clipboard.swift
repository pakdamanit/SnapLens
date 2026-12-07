import AppKit

enum Clipboard {
    /// Writes image data and/or a file reference to the clipboard in one batch,
    /// so pasting drops an image into a chat AND lets Finder paste the file.
    static func copy(image: NSImage?, fileURL: URL?,
                     copyImage: Bool, copyFile: Bool) {
        guard copyImage || copyFile else { return }
        let pb = NSPasteboard.general
        pb.clearContents()

        var types: [NSPasteboard.PasteboardType] = []
        var dataMap: [NSPasteboard.PasteboardType: Data] = [:]
        var stringMap: [NSPasteboard.PasteboardType: String] = [:]

        if copyImage, let image = image {
            if let tiff = image.tiffRepresentation {
                types.append(.tiff)
                dataMap[.tiff] = tiff
            }
            if let png = CaptureStorage.pngData(of: image) {
                types.append(.png)
                dataMap[.png] = png
            }
        }

        if copyFile, let url = fileURL {
            types.append(.fileURL)
            stringMap[.fileURL] = url.absoluteString
            types.append(.string)
            stringMap[.string] = url.path
        }

        guard !types.isEmpty else { return }
        pb.declareTypes(types, owner: nil)
        for type in types {
            if let data = dataMap[type] {
                pb.setData(data, forType: type)
            } else if let string = stringMap[type] {
                pb.setString(string, forType: type)
            }
        }
    }
}
