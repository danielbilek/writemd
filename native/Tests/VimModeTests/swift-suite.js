/* Plain --suite with the Swift engine: the CodeMirror vim_test.js expects, a facade whose every call is answered by the
   Swift port through __vim (Suite.swift); only what the suite uses is here */
(function (global) {
"use strict";

var native = global.__vim;

/* what the suite expects of a browser */
global.window = global;
global.setTimeout = function (fn, ms) {
  var args = Array.prototype.slice.call(arguments, 2);
  return native.timer(function () { fn.apply(null, args); }, +ms || 0);
};
global.clearTimeout = function (id) { if (id) native.cancelTimer(id); };
var log = function () { native.log(Array.prototype.map.call(arguments, String).join(" ")); };
global.console = { log: log, warn: log, error: log, info: log };
function Elt() { this.style = {}; }
Elt.prototype.getBoundingClientRect = function () { return { left: 0, top: 0, right: 0, bottom: 0, width: 0, height: 0 }; };
Elt.prototype.remove = function () {};
/* the command line's input while one is open, as adapter.js focuses its prompt's input */
var focused = null;
var promptInput = { get value() { var v = native.promptValue(); return v == null ? "" : v; } };
global.document = { getElementById: function () { return new Elt(); } };
Object.defineProperty(global.document, "activeElement", {
  get: function () { return native.promptValue() != null ? promptInput : focused; },
  set: function (e) { focused = e; }
});
global.navigator = { platform: "MacIntel", userAgent: "Plain" };

function Pos(line, ch, sticky) { this.line = line; this.ch = ch; if (sticky) this.sticky = sticky; }

/* a Pos, as the suite compares them */
function pos(p) { return p && new Pos(p.line, p.ch); }

var facades = global.__facades = {};

function Editor(id) {
  this.$id = id;
  this.$input = new Elt();
  this.$wrapper = new Elt();
  var cm = this;
  this.$wrapper.querySelector = function (sel) {
    var text = native.call(id, "message", []);
    if (sel == "input") return native.promptValue() != null ? promptInput : null;
    return sel == ".cm-vim-message" && text != null ? { textContent: text } : null;
  };
  this.state = {};
  ["vim", "overwrite", "currentNotificationClose", "dialog"].forEach(function (name) {
    Object.defineProperty(cm.state, name, {
      get: function () {
        if (name == "vim") return native.call(id, "hasVim", []) ? vimState(cm) : null;
        return native.call(id, "state", [name]);
      },
      configurable: true
    });
  });
  Object.defineProperty(this, "curOp", {
    get: function () {
      if (!native.call(id, "inOperation", [])) return null;
      return { set isVimOp(v) { native.call(id, "setVimOp", [!!v]); }, get isVimOp() { return native.call(id, "isVimOp", []); } };
    }
  });
  facades[id] = this;
}
function call(name) {
  return function () { return native.call(this.$id, name, Array.prototype.slice.call(arguments)); };
}
function callPos(name) {
  return function () { return pos(native.call(this.$id, name, Array.prototype.slice.call(arguments))); };
}
Editor.prototype = {
  getValue: call("getValue"),
  setValue: call("setValue"),
  getCursor: callPos("getCursor"),
  setCursor: function (line, ch) {
    if (typeof line === "object") { ch = line.ch; line = line.line; }
    native.call(this.$id, "setCursor", [line, ch || 0]);
  },
  lineCount: call("lineCount"),
  firstLine: function () { return 0; },
  lastLine: call("lastLine"),
  getLine: call("getLine"),
  getRange: call("getRange"),
  getSelection: call("getSelection"),
  getSelections: call("getSelections"),
  listSelections: function () {
    return native.call(this.$id, "listSelections", []).map(function (r) { return { anchor: pos(r.anchor), head: pos(r.head) }; });
  },
  setSelection: function (anchor, head) { native.call(this.$id, "setSelections", [[{ anchor: anchor, head: head || anchor }], 0]); },
  setSelections: function (ranges, primary) { native.call(this.$id, "setSelections", [ranges, primary || 0]); },
  somethingSelected: call("somethingSelected"),
  replaceRange: call("replaceRange"),
  replaceSelection: call("replaceSelection"),
  indexFromPos: call("indexFromPos"),
  posFromIndex: callPos("posFromIndex"),
  clipPos: callPos("clipPos"),
  getOption: call("getOption"),
  setOption: call("setOption"),
  charCoords: call("charCoords"),
  getScrollInfo: call("getScrollInfo"),
  defaultTextHeight: call("defaultTextHeight"),
  setSize: function (w, h) { native.call(this.$id, "setSize", [w == null ? NaN : +w, h == null ? NaN : +h]); },
  scrollTo: function (x, y) { native.call(this.$id, "scrollTo", [x == null ? NaN : x, y == null ? NaN : y]); },
  scrollIntoView: call("scrollIntoView"),
  refresh: function () {},
  foldCode: function () {},
  focus: function () { global.document.activeElement = this.$input; native.call(this.$id, "focus", []); },
  getInputField: function () { return this.$input; },
  getWrapperElement: function () { return this.$wrapper; },
  getMode: function () { return { name: native.call(this.$id, "getOption", ["mode"]) }; },
  execCommand: call("execCommand"),
  operation: function (fn) { return native.call(this.$id, "operation", [fn]); },
  forEachSelection: function (fn) { native.call(this.$id, "forEachSelection", [fn]); },
  on: function (type, fn) { native.call(this.$id, "on", [type, fn]); },
  off: function () {}
};

function vimState(cm) {
  var id = cm.$id, v = {};
  ["insertMode", "visualMode", "visualLine", "visualBlock", "status"].forEach(function (name) {
    Object.defineProperty(v, name, { get: function () { return native.call(id, "vim", [name]); } });
  });
  Object.defineProperty(v, "sel", { get: function () {
    var s = native.call(id, "vim", ["sel"]);
    return { anchor: pos(s.anchor), head: pos(s.head) };
  } });
  Object.defineProperty(v, "searchState_", { get: function () {
    if (!native.call(id, "vim", ["hasSearchState"])) return undefined;
    return {
      getOverlay: function () { return native.call(id, "vim", ["overlay"]) ? { query: true } : null; },
      get highlightTimeout() { return native.call(id, "vim", ["highlightTimeout"]); }
    };
  } });
  return v;
}

function register(name) {
  return {
    toString: function () { return native.register(name, "toString", []); },
    get linewise() { return native.register(name, "linewise", []); },
    get blockwise() { return native.register(name, "blockwise", []); },
    setText: function (text, linewise, blockwise) { native.register(name, "setText", [text, !!linewise, !!blockwise]); },
    pushText: function (text, linewise) { native.register(name, "pushText", [text, !!linewise]); }
  };
}
var registerController = {
  getRegister: function (name) { return register(name == null ? "" : String(name)); },
  pushText: function (name, op, text, linewise, blockwise) { native.pushText(name == null ? "" : name, op, text, !!linewise, !!blockwise); }
};

function errorOr(v) { return v && v.$error != null ? new Error(v.$error) : v; }
function editorId(cm) { return cm && cm.$id != null ? cm.$id : -1; }

var Vim = {
  get suppressErrorLogging() { return native.vim("suppressErrorLogging", []); },
  set suppressErrorLogging(v) { native.vim("setSuppressErrorLogging", [!!v]); },
  maybeInitVimState_: function (cm) { native.call(cm.$id, "maybeInitVimState", []); return vimState(cm); },
  resetVimGlobalState_: function () { native.vim("resetVimGlobalState", []); },
  getRegisterController: function () { return registerController; },
  mapclear: function (ctx) { native.vim("mapclear", [ctx]); },
  langmap: function (s, remapCtrl) { native.vim("langmap", [s, remapCtrl]); },
  map: function (lhs, rhs, ctx) { native.vim("map", [lhs, rhs, ctx]); },
  noremap: function (lhs, rhs, ctx) { native.vim("noremap", [lhs, rhs, ctx]); },
  unmap: function (lhs, ctx) { return native.vim("unmap", [lhs, ctx]); },
  setOption: function (name, value, cm, cfg) { return errorOr(native.vim("setOption", [name, value, editorId(cm), cfg && cfg.scope])); },
  getOption: function (name, cm, cfg) { return errorOr(native.vim("getOption", [name, editorId(cm), cfg && cfg.scope])); },
  defineOption: function (name, defaultValue, type, aliases, callback) {
    native.vim("defineOption", [name, defaultValue, type, aliases || null, callback || null]);
  },
  defineEx: function (name, prefix, fn) { native.vim("defineEx", [name, prefix, fn]); },
  handleKey: function (cm, key, origin) { return native.call(cm.$id, "handleKey", [key, origin]); }
};

function CodeMirror() { return CodeMirror.$factory.apply(null, arguments); }
CodeMirror.Pos = Pos;
CodeMirror.Vim = Vim;
CodeMirror.version = "6-native-swift";
CodeMirror.isMac = true;
CodeMirror.commands = {};
CodeMirror.defineMode = function () {};
CodeMirror.on = function (target, type, fn) { if (target && target.$id != null) target.on(type, fn); };
CodeMirror.off = function () {};
CodeMirror.$editor = function (id) { return facades[id] || new Editor(id); };
global.CodeMirror = CodeMirror;
global.Vim = Vim;

})(this);
