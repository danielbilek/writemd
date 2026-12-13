/* the operators, vim.js 2714–2950 */
import Foundation

extension Vim {
  func setUpOperators() {
    operators["change"] = { [unowned self] in self.operator_change($0, $1, $2, $3, $4) }
    operators["delete"] = { [unowned self] in self.operator_delete($0, $1, $2, $3, $4) }
    operators["indent"] = { [unowned self] in self.operator_indent($0, $1, $2, $3, $4) }
    operators["indentAuto"] = { [unowned self] in self.operator_indentAuto($0, $1, $2, $3, $4) }
    operators["hardWrap"] = { [unowned self] in self.operator_hardWrap($0, $1, $2, $3, $4) }
    operators["toggleComment"] = { [unowned self] in self.operator_toggleComment($0, $1, $2, $3, $4) }
    operators["changeCase"] = { [unowned self] in self.operator_changeCase($0, $1, $2, $3, $4) }
    operators["yank"] = { [unowned self] in self.operator_yank($0, $1, $2, $3, $4) }
    operators["rot13"] = { [unowned self] in self.operator_rot13($0, $1, $2, $3, $4) }
  }

  func operator_change(_ cm: Editor, _ args: Args, _ ranges: [CMRange], _ oldAnchor: Pos, _ newHead: Pos?) -> Pos? {
    let finalHead: Pos
    var text: String
    let vim = cm.state.vim!
    var anchor = ranges[0].anchor,
        head = ranges[0].head
    if !vim.visualMode {
      text = cm.getRange(anchor, head)
      let lastState = vim.lastEditInputState
      if lastState?.motion == "moveByWords" && !isWhiteSpaceString(text) {
        let match = RegExp(lit: #"\s+$"#).exec(text)
        if let match, lastState?.motionArgs?.forward == true {
          head = offsetCursor(head, 0, -match[0]!.length)
          text = text.slice(0, -match[0]!.length)
        }
      }
      if args.linewise == true {
        anchor = Pos(anchor.line, findFirstNonWhiteSpaceCharacter(cm.getLine(anchor.line)))
        if head.line > anchor.line {
          head = Pos(head.line - 1, Int.max / 2)
        }
      }
      cm.replaceRange("", anchor, head)
      finalHead = anchor
    } else if args.fullLine == true {
      head.ch = Int.max / 2
      head.line -= 1
      cm.setSelection(anchor, head)
      text = cm.getSelection()
      cm.replaceSelection("")
      finalHead = anchor
    } else {
      text = cm.getSelection()
      let replacement = fillArray("", ranges.count)
      cm.replaceSelections(replacement)
      finalHead = cursorMin(ranges[0].head, ranges[0].anchor)
    }
    vimGlobalState.registerController.pushText(
      args.registerName, "change", text,
      args.linewise, ranges.count > 1)
    actions["enterInsertMode"]!(cm, Args(head: finalHead), cm.state.vim!)
    return nil
  }
  func operator_delete(_ cm: Editor, _ args: Args, _ ranges: [CMRange], _ oldAnchor: Pos, _ newHead: Pos?) -> Pos? {
    var finalHead: Pos
    let text: String
    let vim = cm.state.vim!
    if !vim.visualBlock {
      var anchor = ranges[0].anchor
      let head = ranges[0].head
      if args.linewise == true &&
          head.line != cm.firstLine() &&
          anchor.line == cm.lastLine() &&
          anchor.line == head.line - 1 {
        if anchor.line == cm.firstLine() {
          anchor.ch = 0
        } else {
          anchor = Pos(anchor.line - 1, lineLength(cm, anchor.line - 1))
        }
      }
      text = cm.getRange(anchor, head)
      cm.replaceRange("", anchor, head)
      finalHead = anchor
      if args.linewise == true {
        finalHead = motions_firstNonWhiteSpace(cm, anchor)
      }
    } else {
      text = cm.getSelection()
      let replacement = fillArray("", ranges.count)
      cm.replaceSelections(replacement)
      finalHead = cursorMin(ranges[0].head, ranges[0].anchor)
    }
    vimGlobalState.registerController.pushText(
      args.registerName, "delete", text,
      args.linewise, vim.visualBlock)
    return clipCursorToContent(cm, finalHead)
  }
  func operator_indent(_ cm: Editor, _ args: Args, _ ranges: [CMRange], _ oldAnchor: Pos, _ newHead: Pos?) -> Pos? {
    let vim = cm.state.vim!
    // as Vim: in visual mode n> shifts the selection n times
    let `repeat` = vim.visualMode ? ((args.repeat ?? 0) != 0 ? args.repeat! : 1) : 1
    if vim.visualBlock {
      let tabSize = cm.getOption("tabSize")?.int ?? 0
      let indent = cm.getOption("indentWithTabs")?.truthy == true ? "\t" : String(repeating: " ", count: max(0, tabSize))
      var cursor: Pos?
      var i = ranges.count - 1
      while i >= 0 {
        let cur = cursorMin(ranges[i].anchor, ranges[i].head)
        cursor = cur
        if args.indentRight == true {
          cm.replaceRange(String(repeating: indent, count: max(0, `repeat`)), cur, cur)
        } else {
          let text = cm.getLine(cur.line)
          var end = 0
          for _ in 0..<max(0, `repeat`) {
            var ch = text.at(cur.ch + end)
            if ch == "\t" {
              end += 1
            } else if ch == " " {
              end += 1
              var k = 1
              while k < indent.length {
                ch = text.at(cur.ch + end)
                if ch != " " { break }
                end += 1
                k += 1
              }
            } else {
              break
            }
          }
          cm.replaceRange("", cur, offsetCursor(cur, 0, end))
        }
        i -= 1
      }
      return cursor
    } else {
      /* cm.indentMore is not the editor's: lines are indented one by one */
      let startLine = ranges[0].anchor.line
      var endLine = vim.visualBlock ?
        ranges[ranges.count - 1].anchor.line :
        ranges[0].head.line
      if args.linewise == true {
        // linewise, evalInput takes in the next line, as the only way to delete a newline
        endLine -= 1
      }
      /* a count runs the range past the text (vim.js too); indentLine does nothing there, so stop at the last line */
      endLine = min(endLine, cm.lastLine())
      var i = startLine
      while i <= endLine {
        for _ in 0..<max(0, `repeat`) {
          cm.indentLine(i, args.indentRight == true)
        }
        i += 1
      }
    }
    return motions_firstNonWhiteSpace(cm, ranges[0].anchor)
  }
  func operator_indentAuto(_ cm: Editor, _ args: Args, _ ranges: [CMRange], _ oldAnchor: Pos, _ newHead: Pos?) -> Pos? {
    cm.execCommand("indentAuto")
    return motions_firstNonWhiteSpace(cm, ranges[0].anchor)
  }
  func operator_hardWrap(_ cm: Editor, _ args: Args, _ ranges: [CMRange], _ oldAnchor: Pos, _ newHead: Pos?) -> Pos? {
    let operatorArgs = args
    let from = ranges[0].anchor.line
    var to = ranges[0].head.line
    if operatorArgs.linewise == true { to -= 1 }
    var endRow = cm.hardWrap(from: from, to: to)
    if endRow > from && operatorArgs.linewise == true { endRow -= 1 }
    return operatorArgs.keepCursor == true ? oldAnchor : Pos(endRow, 0)
  }
  func operator_toggleComment(_ cm: Editor, _ args: Args, _ ranges: [CMRange], _ oldAnchor: Pos, _ newHead: Pos?) -> Pos? {
    cm.execCommand("toggleLineComment")
    return newHead
  }
  func operator_changeCase(_ cm: Editor, _ args: Args, _ ranges: [CMRange], _ oldAnchor: Pos, _ newHead: Pos?) -> Pos? {
    let selections = cm.getSelections()
    var swapped: [String] = []
    let toLower = args.toLower
    for toSwap in selections {
      var text = ""
      if toLower == true {
        text = toSwap.toLowerCase()
      } else if toLower == false {
        text = toSwap.toUpperCase()
      } else {
        /* a code unit at a time: a surrogate pair, whose units no case changes, is kept */
        for scalar in toSwap.unicodeScalars {
          let character = String(scalar)
          if scalar.value > 0xFFFF { text += character; continue }
          text += isUpperCase(character) ? character.toLowerCase() :
            character.toUpperCase()
        }
      }
      swapped.append(text)
    }
    cm.replaceSelections(swapped)
    if args.shouldMoveCursor == true {
      return newHead
    } else if !cm.state.vim!.visualMode && args.linewise == true && ranges[0].anchor.line + 1 == ranges[0].head.line {
      return motions_firstNonWhiteSpace(cm, oldAnchor)
    } else if args.linewise == true {
      return oldAnchor
    } else {
      return cursorMin(ranges[0].anchor, ranges[0].head)
    }
  }
  func operator_yank(_ cm: Editor, _ args: Args, _ ranges: [CMRange], _ oldAnchor: Pos, _ newHead: Pos?) -> Pos? {
    let vim = cm.state.vim!
    let text = cm.getSelection()
    let endPos = vim.visualMode
      ? cursorMin(vim.sel.anchor, cursorMin(vim.sel.head, cursorMin(ranges[0].head, ranges[0].anchor)))
      : oldAnchor
    vimGlobalState.registerController.pushText(
      args.registerName, "yank",
      text, args.linewise, vim.visualBlock)

    var lineCount = abs(cm.getCursor("end").line - cm.getCursor("start").line)
    if lineCount == 0 { lineCount = 1 }
    let registerName = args.registerName ?? ""
    showConfirm(cm, .text(String(lineCount) + " lines yanked" + (!registerName.isEmpty ? " into \"" + registerName : "")), false, 1500)
    return endPos
  }
  func operator_rot13(_ cm: Editor, _ args: Args, _ ranges: [CMRange], _ oldAnchor: Pos, _ newHead: Pos?) -> Pos? {
    let selections = cm.getSelections()
    var swapped: [String] = []
    for selection in selections {
      var replacement = String.UnicodeScalarView()
      for x in selection.unicodeScalars {
        let code = x.value
        if code >= 65 && code <= 90 {
          replacement.append(UnicodeScalar(65 + ((code - 65 + 13) % 26))!)
        } else if code >= 97 && code <= 122 {
          replacement.append(UnicodeScalar(97 + ((code - 97 + 13) % 26))!)
        } else {
          replacement.append(x)
        }
      }
      swapped.append(String(replacement))
    }
    cm.replaceSelections(swapped)
    if args.shouldMoveCursor == true {
      return newHead
    } else if !cm.state.vim!.visualMode && args.linewise == true && ranges[0].anchor.line + 1 == ranges[0].head.line {
      return motions_firstNonWhiteSpace(cm, oldAnchor)
    } else if args.linewise == true {
      return oldAnchor
    } else {
      return cursorMin(ranges[0].anchor, ranges[0].head)
    }
  }
}
