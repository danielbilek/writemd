/* Plain --suite's harness for vim_test.js: its global typeKey is replaced by one that sends each key through the
   view's own keyDown, as Plain --selftest types */
(function (global) {
"use strict";

var tests = [];
global.__suiteTest = function (name, fn, expectedFail) { tests.push({ name: name, fn: fn, expectedFail: !!expectedFail }); };

CodeMirror.$factory = function (place, options) {
  var opts = {};
  for (var k in options) if (k != "value") opts[k] = options[k];
  return __suite.make(String(options.value == null ? "" : options.value), opts);
};

var names = { Esc: "Esc", Escape: "Esc", Return: "CR", Enter: "CR", Backspace: "BS", Tab: "Tab", Delete: "Del",
  Del: "Del", Left: "Left", Right: "Right", Up: "Up", Down: "Down", ArrowLeft: "Left", ArrowRight: "Right",
  ArrowUp: "Up", ArrowDown: "Down", Space: "Space", Home: "Home", End: "End", PageUp: "PageUp", PageDown: "PageDown",
  Insert: "Ins", Ins: "Ins" };
var mods = { Ctrl: "C", Control: "C", Shift: "S", Alt: "A", Option: "A", Cmd: "M", Command: "M", Meta: "M", Super: "M" };
function send(key) {
  if (key == "\n") key = "Return";
  if (key == "\t") key = "Tab";
  if (key.length == 1) return __suite.key(key);
  if (names[key]) return __suite.key("<" + names[key] + ">");
  var parts = key.split("-");
  var prefix = parts.slice(0, -1).map(function (p) { return mods[p]; });
  if (parts.length > 1 && prefix.every(Boolean)) {
    var last = parts[parts.length - 1] || "-";
    var name = names[last] || last;
    if (prefix.length == 1 && prefix[0] == "S" && name.length == 1) return __suite.key(name.toUpperCase());
    return __suite.key("<" + prefix.map(function (p) { return p + "-"; }).join("") + name + ">");
  }
  key.split("").forEach(send);
}
function typeKey() {
  for (var i = 0; i < arguments.length; i++) {
    var key = arguments[i];
    if (Array.isArray(key)) typeKey.apply(null, key); else send(key);
  }
}
typeKey.optionTextInput = function (letter, text) { __suite.raw(text, letter, true); };
typeKey.utfTextInput = function (letter, text) { __suite.raw(text, letter, false); };
typeKey.clipboard = {};
global.typeKey = global.__harnessTypeKey = typeKey;   // put back after the suite's file defines its own

function withTimeout(promise, ms) {
  return new Promise(function (resolve, reject) {
    var timer = setTimeout(function () { reject(new Error("timed out")); }, ms);
    Promise.resolve(promise).then(function (v) { clearTimeout(timer); resolve(v); },
                                  function (e) { clearTimeout(timer); reject(e); });
  });
}

global.__runSuite = async function (filter) {
  var results = [];
  for (var i = 0; i < tests.length; i++) {
    var t = tests[i];
    if (filter && t.name.indexOf(filter) < 0) continue;
    __suite.begin(t.name);
    var error = null;
    try { await withTimeout(t.fn(), 5000); } catch (e) { error = String(e && e.message || e); }
    var uncaught = __suite.end();
    if (!error && uncaught) error = "uncaught: " + uncaught;
    results.push({ name: t.name, error: error, expectedFail: t.expectedFail });
  }
  __suite.done(JSON.stringify(results));
};

})(this);
