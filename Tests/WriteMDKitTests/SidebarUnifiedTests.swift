import AppKit
import Foundation
import Testing
@testable import WriteMDKit

/// The four views of the sidebar look made by one hand: the same header row (label, height, inset, font) and the same
/// empty state (a title in the secondary colour, one hint in the faint colour, at the same sizes and place). The sidebar
/// is laid out off screen; no window is shown.
@MainActor struct SidebarUnifiedTests {
  let root: URL
  let store: SettingsStore

  init() {
    _ = NSApplication.shared
    root = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    store = SettingsStore(fileURL: root.appendingPathComponent("settings/config.json"))
  }

  func sidebar(width: CGFloat = 220, palette: Palette = Palette(theme: .dark, resolvedTheme: .dark)) -> SidebarColumnView {
    let column = SidebarColumnView(store: store)
    column.frame = NSRect(x: 0, y: 0, width: width, height: 500)
    column.apply(palette)
    return column
  }

  /// Each view's header and empty state, laid out as it is shown.
  func parts(_ column: SidebarColumnView) -> [(name: String, view: NSView, bar: SidebarHeader, empty: SidebarEmptyState)] {
    var out: [(String, NSView, SidebarHeader, SidebarEmptyState)] = []
    for kind in SidebarViewKind.allCases {
      column.show(kind, visible: true)
      column.layoutSubtreeIfNeeded()
      switch kind {
      case .outline: out.append(("outline", column.outline, column.outline.bar, column.outline.emptyState))
      case .files: out.append(("files", column.files, column.files.bar, column.files.emptyState))
      case .search: out.append(("search", column.search, column.search.bar, column.search.emptyState))
      case .review: out.append(("review", column.review, column.review.bar, column.review.emptyState))
      }
    }
    return out
  }

  @Test func everyViewHasTheSameHeaderRow() throws {
    let column = sidebar()
    let all = parts(column)
    try #require(all.count == 4)
    let first = all[0]
    for part in all {
      let frame = part.view.convert(part.bar.frame, from: part.bar.superview)
      let firstFrame = first.view.convert(first.bar.frame, from: first.bar.superview)
      #expect(frame.height == SidebarHeader.height, "\(part.name)")
      #expect(frame.minY == firstFrame.minY && frame.minX == 0 && frame.width == part.view.bounds.width, "\(part.name)")
      let label = part.bar.label
      #expect(!label.isHidden, "\(part.name)")
      #expect(label.alignmentRect(forFrame: label.frame).minX == SidebarHeader.leading, "\(part.name) \(label.frame) \(part.bar.bounds) \(part.view.bounds)")
      let font = label.attributedStringValue.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
      #expect(font?.pointSize == 11, "\(part.name)")
      #expect(abs(label.frame.midY - part.bar.bounds.midY) <= 1, "\(part.name)")
    }
    #expect(all.map { $0.bar.words } == ["OUTLINE", "FILES", "SEARCH", "REVIEW"])
    // Files' + and Review's switch sit in the row, at its right edge
    for (accessory, bar) in [(column.files.plus as NSView, column.files.bar), (column.review.modes as NSView, column.review.bar)] {
      #expect(accessory.superview === bar)
      #expect(abs(accessory.frame.maxX - (bar.bounds.width - SidebarHeader.trailing)) <= 0.5)
      #expect(abs(accessory.frame.midY - bar.bounds.midY) <= 1)
    }
  }

  @Test func everyEmptyStateIsTheSame() throws {
    let column = sidebar()
    let all = parts(column)
    let texts = all.map { "\($0.empty.title.stringValue) / \($0.empty.hint.stringValue)" }
    #expect(texts == [
      "No headings / Start a line with # to add one.",
      "No folder open / Choose File > Open Folder…",
      "No folder open / Choose File > Open Folder…",
      "No suggestions / An agent can propose edits here.",
    ])
    let palette = Palette(theme: .dark, resolvedTheme: .dark)
    let firstTop = all[0].view.convert(all[0].empty.frame, from: all[0].empty.superview).maxY
    for part in all {
      #expect(!part.empty.isHidden, "\(part.name)")
      #expect(part.empty.title.font?.pointSize == SidebarEmptyState.titleSize, "\(part.name)")
      #expect(part.empty.hint.font?.pointSize == SidebarEmptyState.hintSize, "\(part.name)")
      #expect(part.empty.title.textColor == palette.textSecondary, "\(part.name)")
      #expect(part.empty.hint.textColor == palette.textMuted, "\(part.name)")
      let frame = part.view.convert(part.empty.frame, from: part.empty.superview)
      #expect(frame.minX == SidebarHeader.leading, "\(part.name)")
      #expect(frame.maxY == firstTop, "\(part.name) \(frame) \(firstTop)")
    }
    // History, behind Review's switch, says it the same way
    column.show(.review, visible: true)
    column.review.modes.historyButton.performClick(nil)
    column.layoutSubtreeIfNeeded()
    let history = column.review.history.emptyState
    #expect(!history.isHidden && column.review.emptyState.isHidden)
    #expect("\(history.title.stringValue) / \(history.hint.stringValue)" == "No changes by agents / Edits an agent makes show here.")
    #expect(column.review.convert(history.frame, from: history.superview).maxY == column.review.emptyState.frame.maxY)
    #expect(history.title.textColor == palette.textSecondary && history.hint.textColor == palette.textMuted)
  }

  @Test func theReviewSwitchIsInTheHeaderNotARowOfItsOwn() throws {
    let column = sidebar()
    column.show(.review, visible: true)
    column.layoutSubtreeIfNeeded()
    let review = column.review
    #expect(review.modes.superview === review.bar)
    #expect(review.modes.frame.height == ReviewModeSwitch.height)
    // the empty state comes straight after the header row, as in the other views
    let gap = review.emptyState.frame.maxY < review.bar.frame.minY
      ? review.bar.frame.minY - review.emptyState.frame.maxY : review.emptyState.frame.minY - review.bar.frame.maxY
    #expect(gap <= 10)
    review.modes.historyButton.performClick(nil)
    #expect(review.mode == .history)
    review.modes.suggestionsButton.performClick(nil)
    #expect(review.mode == .suggestions)
  }

  /// At the sidebar's narrowest the switch stays whole and the label gives way; at the usual width both show.
  @Test func aNarrowSidebarKeepsTheSwitchWhole() throws {
    for width in [200.0, 220.0, 300.0] {
      let column = sidebar(width: CGFloat(width))
      column.show(.review, visible: true)
      column.review.modes.count = 12
      column.layoutSubtreeIfNeeded()
      column.review.bar.layoutSubtreeIfNeeded()
      let modes = column.review.modes, bar = column.review.bar
      #expect(modes.frame.minX >= 0 && modes.frame.maxX <= bar.bounds.width, "\(width)")
      for part in [modes.suggestionsButton, modes.historyButton] {
        #expect(part.frame.width >= part.attributedTitle.size().width, "\(width)")
      }
      if !bar.label.isHidden {
        #expect(bar.label.alignmentRect(forFrame: bar.label.frame).maxX <= modes.frame.minX, "\(width)")
        #expect(bar.label.frame.width >= bar.label.attributedStringValue.size().width - 0.5, "\(width): the label whole")
      }
      if width >= 220 { #expect(!bar.label.isHidden, "\(width): REVIEW shows at the usual width") }
    }
  }

  /// A long folder name in Files is cut short beside its +, never hidden.
  @Test func aLongFolderNameIsCutNotHidden() throws {
    let folder = root.appendingPathComponent("A very long folder name that does not fit at all", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let column = sidebar()
    column.files.show(folder: folder)
    column.show(.files, visible: true)
    column.layoutSubtreeIfNeeded()
    let bar = column.files.bar
    #expect(!bar.label.isHidden)
    #expect(bar.label.alignmentRect(forFrame: bar.label.frame).maxX <= column.files.plus.frame.minX)
    #expect(bar.words == folder.lastPathComponent.uppercased())
  }
}
