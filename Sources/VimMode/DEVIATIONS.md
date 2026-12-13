# Where the Swift port does not do exactly what vim.js does

The port (this folder) follows vim.js line by line; the engine's own suite (vim_test.js, 715 tests) is its
specification, run against both engines in real text views. On 2026-11-11: JavaScript 693 passed, Swift 694. The 20
tests both fail need what a text view has no counterpart for: a syntax tree (folding, comments, tags, strings and
language indentation), a browser's tab size, its scrolling by a few points (`vim_HML`, `vim_zt==z<CR>`), or its copy
event. Swift passes the two filetype tests JavaScript fails, and fails one JavaScript passes: `ex_map_key2key_to_colon`, which replaces
`cm.openDialog` on the JavaScript object, which the Swift engine never calls through.

What could not be ported as written, by file:

## JavaScript itself (JS.swift)
- Regular expressions run in ICU: JavaScript's source is translated (\w \d \b ASCII, `.` and `$` as JavaScript's,
  `[^]`, `[]`, a literal `{` or `}` escaped). ICU accepts only a lookbehind of bounded length, so `\zs` (made a
  lookbehind by translateRegex) fails where JavaScript accepts any. A pattern's error message is ICU's.
- Every escape the two read apart is translated as JavaScript reads it (`\v`, `\0`, octal escapes, `\p` and `\u{…}`
  without the u flag, a letter JavaScript gives no meaning), and what JavaScript refuses is refused ("Nothing to
  repeat": a quantifier after `\b`, `^` or `$`, or straight after another; a lone `\k` among named groups);
  this was checked against JavaScriptCore's own RegExp on random patterns. Two things are left as ICU has them, met
  only in random patterns: a backreference to a group that has not matched (`\1()`, `(\1)`) fails where JavaScript
  matches the empty string, and a quantified lookahead (`(?!x)*`) is refused where JavaScript accepts it.
- A surrogate pair is one character to ICU: `/[\uD800-\uDBFF][\uDC00-\uDFFF]/` never matches (Actions' replace works on
  UTF-16 units instead).
- JavaScript's `Infinity` as a column is `Int.max / 2` everywhere (Editor.clipPos, moveToEol, the dispatcher). Where
  vim.js asks whether a column is Infinity (a block's head left unclipped), any column past `Int.max / 4` is, since
  Infinity less one is still Infinity and the stand-in less one is not.
- A number read from what is typed (a line, a count, `:s`'s count, the number `<C-a>` and `<C-x>` change) stops at 2^53 (`jsMaxInteger`), the largest a
  JavaScript number holds exactly, and a line with an offset stays within it; JavaScript keeps a float as large, which
  lands on the same line, since no text is so long.

## Exceptions
vim.js throws in a few places its callers catch (a bad regex, "Mark not set", an unknown mapping mode) and, by
accident, where it reads undefined. Here the functions declared not to throw return nil instead, and a throwing
twin is used where a caller catches: `parseQueryOrThrow`, `updateSearchQueryOrThrow`, `ExCommandDispatcher.parseInput_`,
`mapOrThrow`, `unmapOrThrow`. An ex command that throws shows its message and returns (vim.js shows it and rethrows). A paste whose count would make a text longer than JavaScriptCore's longest string (2^31 − 1 units) does nothing, where vim.js throws a RangeError.
What JavaScript would throw by accident (a TypeError on undefined) is a message or a no-op: `:normal` with no
argument, `:g` and `:s` with no previous query, a missing ex command, `<C-a>` on `09`, `extendLineToColumn` short of
the line's end, a macro's insert-mode changes running out, an insert's count repeated with no edit recorded (no keys
reach it).

A key handled inside a key too deep (a macro replaying itself, `qa@aq@a`; mappings mapped to each other) runs in
vim.js until JavaScript's stack overflows, and the RangeError unwinds every level; Swift has no such error and would
crash. Here handleKey stops at a depth of 1,000 (`Vim.maxKeyDepth`; the main thread's stack held 3,000 of a macro with an
insert in it) and every level returns at once: what was done stays, as in vim.js, but how much was done differs.
An ex mapping to itself (`:map :foo :foo`) recurses through processCommand, not handleKey: it stops at the same depth
with vim.js's message. `:g` runs its command on each line in a loop where vim.js recurses a level a line (nextCommand,
called back by each line's command), so it runs on texts longer than JavaScript's stack allows (vim.js overflows at
about 3,000 lines of `:g/o/s/o/0/`).

## Vim's way, where vim.js leaves it
Five places where vim.js does not do what Vim does, and the port does what Vim does (checked against Vim 9.1);
`Vim.likeVimJS` keeps vim.js's way, for comparing the two engines key by key. The self-test's
cases for them run on this engine alone.
- `.` after a counted `o` or `O` (`3ofoo<Esc>.`) repeats the count: vim.js reads the count again after the insert's own
  repeat has set it to 1, and adds one line.
- A counted insert played from a macro (`qa3Ax<Esc>q@a`, `qa2ox<Esc>q@a`) is done as many times: vim.js plays the insert
  once and skips the count while a macro plays. The other times are made as for an insert typed, from the edit the macro
  played (`MacroModeState.playedEdit`).
- The `.` register holds the text an insert left, a Backspace taking back the letter typed before it (`ifoo<BS>x` gives
  `fox`); vim.js joins the changes, writing a Backspace or a Delete as `[object Object]`.
- `:s//x/` before any search says "No previous regular expression", Vim's E35 without its number, as vim.js words its
  other errors (checked against Neovim 0.12); vim.js goes on with no pattern and says "No matches for undefined".
- After `<C-o>` in an insert, `.` repeats what is typed after the command (`ifoo<C-o>lbar<Esc>` then `.` types `bar`, as Neovim 0.12 does); vim.js goes on with the insert's record and types `foobar`. Edit › Undo in insert mode is `<C-o>u`, as in gvim's menu, so the same holds after it.

A count runs a loop once a step in vim.js, so a count near 2^53 never ends there. The port stops where the steps left
would change nothing, which gives the same result: undo and redo with nothing left, `(` and `)` and the sentence objects
at the text's end, `` ]` `` with no further mark, `gk` at the first line, the word objects at the text's end, `@` on an
empty register (`@:` before any ex command), `<<`, `>>` and `gq` over lines past the text, and paging past it. Neovim 0.12
stops in all of these but the sentence objects. A search wraps round the text, so `n`, `N`, `*`, `#`, `g*` and `g#`
come back to their first match: the whole turns of that cycle are skipped, which lands where taking them would, where
vim.js and Neovim take each. Every command that takes a count is checked with one past 2^53.

A macro is played from its keys as they were when `@` was pressed, as Vim plays it; vim.js reads the register's live list,
so keys appended to it while it plays (`"A` while `a` plays) are played too, and a macro appending to itself never ends.

## Identity and order
- `vim.lastMotion` is compared by function in vim.js; here by name (`VimState.lastMotionName`).
- JavaScript objects keep their keys' order; Swift dictionaries do not. Marks and registers are kept in an object's order
  (`JSObject`, for `:marks`, `:registers`, `]`` and `[``).
- `cloneVimState` shares what JavaScript shares (Args, lastSelection) and copies what is a class there; marks and options,
  dictionaries here, are copied back between clones so that they stay shared.

## Smaller
- `motionArgs.repeat` is an Int: moveByScroll rounds its half page as it stores it (JavaScript stores the float and
  rounds later).
- `"+p` reads the clipboard at once (JavaScript waits a microtask).
- The search overlay is its query alone (no CodeMirror token function); there is no scrollbar annotation.
- vim.js's paste handler (in normal mode a step right and insert mode, then the browser's paste) is never called: ⌘V is the text view's own, which pastes before the cursor and stays in normal mode, the cursor after the text, as gvim's Edit › Paste (`"+gP`) does; a text ending in a newline is pasted at the cursor, not as lines above it.
- `CM.findMatchingTag`, `CM.findEnclosingTag`, `CM.keyName`, `cm.indentMore` and `cm.inVirtualSelectionMode` do not exist
  here, as in the JavaScript adapter the port follows: their branches are not taken.
- `operators.delete` called by `:delete` with three arguments gets the range's anchor as its fourth.
- `imap` and the other ex mappings call `ex_map` directly (JavaScript calls `this.map`), so a user's `defineEx("map")`
  does not reach them.
