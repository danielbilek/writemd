/* What a paste or a drop brings that the editor handles itself, read from the pasteboard: pictures, as files or as
   their bytes, Markdown and text files to open, and a web address. Everything else is left to AppKit, as before. */
import AppKit
import UniformTypeIdentifiers

/// A picture to keep with the document: a file, or a picture's bytes on a pasteboard, which are read only when they are
/// written, so that a large one is not held any longer than that.
public enum PictureSource {
  case file(URL)
  case data(NSPasteboard, NSPasteboard.PasteboardType)
}

/// What a pasteboard holds, as far as the editor is concerned.
public struct PastedContent {
  /// The kinds of file a picture is kept as, by their extensions.
  public static let pictureExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "tif", "svg"]
  /// The kinds of file Write.md opens, as ⌘O does.
  public nonisolated static let documentExtensions: Set<String> = ["md", "markdown", "txt", "mdx"]
  /// A picture's bytes, in the order they are preferred: PNG and JPEG, kept as they are, then TIFF, HEIC and WebP,
  /// written as PNG. GIF comes last: an app that offers it beside the others may have made it of 256 colours, and it is
  /// taken before them only when it moves (DocumentPictures.jobs), or when it is all there is.
  public static let pictureDataTypes: [NSPasteboard.PasteboardType] = [
    .png, NSPasteboard.PasteboardType(UTType.jpeg.identifier), .tiff, NSPasteboard.PasteboardType(UTType.heic.identifier),
    NSPasteboard.PasteboardType(UTType.webP.identifier), NSPasteboard.PasteboardType(UTType.gif.identifier),
  ]
  /// What a view that takes pictures and files registers for.
  public static let draggedTypes: [NSPasteboard.PasteboardType] = [.fileURL, .URL] + pictureDataTypes
  /// What a file dragged from the app's Files view carries beside its address: it is to be linked where it is dropped,
  /// not opened as a Markdown file is.
  public static let linkFileType = NSPasteboard.PasteboardType("app.writemd.link-file")

  public var pictureFiles: [URL] = []
  public var documents: [URL] = []
  public var otherFiles: [URL] = []
  /// The files dragged from the app's Files view that are not pictures (those are linked as pictures are): linked where they are dropped.
  public var linkedFiles: [URL] = []
  /// The type of the picture's bytes, when there are some.
  public var pictureData: NSPasteboard.PasteboardType?
  /// The web address of a picture (its path ends in a picture's extension), with nothing else of a picture. The
  /// address of a page is not one: it is dropped as text, as AppKit drops it.
  public var webAddress: URL?
  public var hasText = false

  /// Reads the types and the files' addresses only, never a picture's bytes: it is cheap enough for each move of a drag.
  public init(_ pasteboard: NSPasteboard) {
    let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    let linked = pasteboard.types?.contains(Self.linkFileType) == true
    for url in urls {
      let kind = url.pathExtension.lowercased()
      if Self.pictureExtensions.contains(kind) { pictureFiles.append(url) }
      else if Self.documentExtensions.contains(kind) && !linked { documents.append(url) }
      else if linked { linkedFiles.append(url) }
      else { otherFiles.append(url) }
    }
    let types = pasteboard.types ?? []
    pictureData = Self.pictureDataTypes.first { types.contains($0) }
    hasText = pasteboard.availableType(from: [.string]) != nil
    if urls.isEmpty, let address = pasteboard.string(forType: .URL).flatMap(URL.init(string:)),
       ["http", "https"].contains(address.scheme?.lowercased() ?? ""), address.host?.isEmpty == false,
       Self.pictureExtensions.contains(address.pathExtension.lowercased()) {
      webAddress = address
    }
  }

  public var hasFiles: Bool { !(pictureFiles.isEmpty && documents.isEmpty && otherFiles.isEmpty) }

  /// What ⌘V puts in as pictures: copied picture files (Finder puts their names on the clipboard as text too), or a
  /// picture's bytes when there is no text. Text is pasted as text, whatever else is with it, and other files as
  /// AppKit pastes them. Empty for those.
  public func pastedPictures(from pasteboard: NSPasteboard) -> [PictureSource] {
    if hasFiles { return documents.isEmpty && otherFiles.isEmpty ? pictureFiles.map(PictureSource.file) : [] }
    guard !hasText, let pictureData else { return [] }
    return [.data(pasteboard, pictureData)]
  }

  /// What a drop puts in as pictures: the picture files dropped, or else a picture's bytes. Text with them does not
  /// matter here: a browser drags a picture's address with it.
  public func droppedPictures(from pasteboard: NSPasteboard) -> [PictureSource] {
    if hasFiles { return pictureFiles.map(PictureSource.file) }
    guard let pictureData else { return [] }
    return [.data(pasteboard, pictureData)]
  }
}
