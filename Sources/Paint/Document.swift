import AppKit

final class Document: NSDocument {
    static let defaultWidth = 800
    static let defaultHeight = 600

    var image = PixelImage(width: Document.defaultWidth, height: Document.defaultHeight, fill: .white)
    let state = EditorState()
    let status = StatusState()

    /// Called whenever `image` is swapped wholesale (open, undo, resize...).
    var onImageChanged: (() -> Void)?

    override class var autosavesInPlace: Bool { false }

    override func makeWindowControllers() {
        addWindowController(DocumentWindowController(document: self))
    }

    // MARK: Reading & writing

    private static let pngTypes: Set<String> = ["public.png", "png"]
    private static let bmpTypes: Set<String> = ["com.microsoft.bmp", "bmp"]

    override func data(ofType typeName: String) throws -> Data {
        let t = typeName.lowercased()
        let data: Data?
        if Document.bmpTypes.contains(t) {
            data = image.bmpData()
        } else {
            data = image.pngData()
        }
        guard let data else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                          userInfo: [NSLocalizedDescriptionKey: "Could not encode the image."])
        }
        return data
    }

    override func read(from data: Data, ofType typeName: String) throws {
        guard let img = PixelImage(imageData: data) else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadCorruptFileError,
                          userInfo: [NSLocalizedDescriptionKey: "The file is not a readable PNG or BMP image."])
        }
        image = img
        onImageChanged?()
    }

    // MARK: Undo

    /// Registers an undo step that restores `old`. Call after the pixels have
    /// already been modified in place.
    func registerUndo(restoring old: PixelImage, actionName: String) {
        undoManager?.registerUndo(withTarget: self) { doc in
            let current = doc.image
            doc.image = old
            doc.registerUndo(restoring: current, actionName: actionName)
            doc.onImageChanged?()
        }
        undoManager?.setActionName(actionName)
    }

    /// Replaces the image with undo support.
    func replaceImage(_ new: PixelImage, actionName: String) {
        let old = image
        image = new
        registerUndo(restoring: old, actionName: actionName)
        onImageChanged?()
    }
}
