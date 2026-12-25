// プレイヤーの script.js を動かす側。install() が window を用意し、外から操作するための関数を返す。
(function (GC) {
  "use strict";
  const { parse, stringify } = JSON;
  const MAX_LOG = 100000;

  GC.install = function (treeText, global) {
    let logs = [];
    let logSize = 0;
    let truncated = false;
    let errors = [];
    let notes = [];
    let state = "loading";
    const tree = parse(treeText);
    const describe = (error) => {
      if (error instanceof Error) return { name: String(error.name), message: String(error.message), stack: String(error.stack) };
      return { name: "Uncaught", message: page.inspect(error), stack: "" };
    };
    const page = GC.createWindow(tree, {
      global,
      readyState: () => state,
      log(text) {
        if (truncated) return;
        logSize += text.length + 1;
        if (logSize > MAX_LOG) truncated = true; else logs.push(text);
      },
      reportError: (error) => { errors.push(describe(error)); },
      onNavigate: (kind, detail) => { notes.push({ kind, detail: detail ?? "" }); },
    });
    for (const [name, value] of Object.entries(page.globals)) {
      Object.defineProperty(global, name, { value, writable: true, configurable: true, enumerable: false });
    }
    for (const name of ["window", "self"]) Object.defineProperty(global, name, { value: global, configurable: true });
    const scriptElements = [...page.document.querySelectorAll("script")];
    let restore = null;

    function target(selector) {
      const el = page.document.querySelector(selector);
      if (!el) throw new Error("NO_TARGET");
      return el;
    }
    const commands = {
      hide(index) { restore = page.hideAfter(scriptElements[index]); },
      unhide() { if (restore) restore(); restore = null; },
      parsed() { state = "interactive"; },
      ready() { page.fire("DOMContentLoaded"); state = "complete"; page.fire("load"); },
      click(selector) { page.click(target(selector)); },
      input([selector, value]) { page.input(target(selector), value); },
      key([selector, key]) { page.key(target(selector), key); },
      submit(selector) { target(selector).requestSubmit(); },
      wait(ms) { page.advance(ms); },
      take() {
        const out = { logs, truncated, errors, notes, dump: page.dump() };
        errors = [];
        notes = [];
        logs = [];
        return out;
      },
    };
    // 結果は必ず文字列で返す。
    return function (name, argument) {
      try {
        return stringify({ ok: true, value: commands[name](argument === undefined ? undefined : parse(argument)) ?? null });
      } catch (error) {
        return stringify({ ok: false, error: describe(error) });
      }
    };
  };

  // 関数を呼ぶ採点。値は JSON で受け渡す（undefined・NaN・Infinity・-0 は {"$": 名前} で表す）。
  function encode(value, depth = 0) {
    if (depth > 50) throw new RangeError("値の入れ子が深すぎます");
    if (value === undefined) return { $: "undefined" };
    if (typeof value === "number" && (!Number.isFinite(value) || Object.is(value, -0))) return { $: Object.is(value, -0) ? "-0" : String(value) };
    if (value === null || ["string", "number", "boolean"].includes(typeof value)) return value;
    if (Array.isArray(value)) return Array.from(value, (one) => encode(one, depth + 1));
    if (typeof value === "object" && [Object.prototype, null].includes(Object.getPrototypeOf(value))) {
      return Object.fromEntries(Object.entries(value).map(([key, one]) => [key, encode(one, depth + 1)]));
    }
    return { $: typeof value === "function" ? "function" : value?.constructor?.name ?? typeof value };
  }
  function decode(value) {
    if (Array.isArray(value)) return value.map(decode);
    if (value && typeof value === "object") {
      if (typeof value.$ === "string") return { undefined, NaN, Infinity, "-Infinity": -Infinity, "-0": -0 }[value.$];
      return Object.fromEntries(Object.entries(value).map(([key, one]) => [key, decode(one)]));
    }
    return value;
  }
  GC.callFunction = function (fn, argsText) {
    const args = decode(parse(argsText));
    const before = stringify(encode(args));
    const value = encode(fn(...args));
    return stringify({ value, changed: stringify(encode(args)) !== before });
  };
})(globalThis.GC ??= {});
