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

    override var fileURL: URL? {
        didSet {
            guard fileURL != oldValue else { return }
            // Save As / rename on the front document: remember the new location.
            if windowControllers.contains(where: { $0.window?.isMainWindow == true }) {
                rememberAsLastOpened()
            }
        }
    }

    /// The self-test and snapshot runs open scratch documents; they must not overwrite
    /// the user's remembered image.
    private static let remembersLastOpened: Bool = {
        let env = ProcessInfo.processInfo.environment
        return env["PAINT_SELFTEST"] == nil && env["PAINT_SNAPSHOT"] == nil
    }()

    /// Records this document as the one to reopen at next launch. Untitled documents
    /// clear the memory so a blank, unsaved canvas is never restored.
    func rememberAsLastOpened() {
        guard Document.remembersLastOpened else { return }
        UserDefaults.standard.lastOpenedImageURL = fileURL
    }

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

    /// Replaces this document's contents with the file at `url`, as if that file had been
    /// opened in this window: the image, file name, type and modification date come from the
    /// file, and the undo history and unsaved-changes flag are reset.
    func load(from url: URL) throws {
        let type = try NSDocumentController.shared.typeForContents(of: url)
        try read(from: url, ofType: type)
        fileURL = url
        fileType = type
        fileModificationDate = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        undoManager?.removeAllActions()
        updateChangeCount(.changeCleared)
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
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
