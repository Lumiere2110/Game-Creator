// runners/web/js を Node で動かすための道具。本番の Python 側（worker_js.py）と同じ順番で呼ぶ。
"use strict";
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const DIR = path.join(__dirname, "../../runners/web/js");
const read = (name) => fs.readFileSync(path.join(DIR, name), "utf8");
const LIBS = ["html.js", "css.js", "dom.js"];

function context(files) {
  const ctx = vm.createContext({});
  for (const name of files) vm.runInContext(read(name), ctx, { filename: name });
  return ctx;
}
const trusted = () => vm.runInContext("GC", context([...LIBS, "grade.js"]));

function openPage(files) {
  const grader = trusted();
  const prepared = JSON.parse(grader.prepare(JSON.stringify(files)));
  const ctx = context([...LIBS, "player.js"]);
  const send = vm.runInContext("(() => { const gc = GC; delete globalThis.GC; return gc.install; })()", ctx)(JSON.stringify(prepared.tree), vm.runInContext("globalThis", ctx));
  const errors = [];
  const call = (name, argument) => {
    const out = JSON.parse(send(name, argument === undefined ? undefined : JSON.stringify(argument)));
    if (!out.ok) throw Object.assign(new Error(out.error.message), out.error);
    return out.value;
  };
  const run = (script) => {
    try {
      vm.runInContext(files[script.file], ctx, { filename: script.file });
    } catch (error) {
      errors.push({ name: error.name, message: error.message });
    }
  };
  for (const script of prepared.scripts.filter((one) => !one.defer)) {
    call("hide", script.index);
    run(script);
    call("unhide");
  }
  call("parsed");
  prepared.scripts.filter((one) => one.defer).forEach(run);
  call("ready");
  const logs = [];
  const take = () => {
    const out = call("take");
    logs.push(...out.logs);
    errors.push(...out.errors);
    return out;
  };
  return {
    prepared, call, logs, errors, take,
    check: (...checks) => {
      const out = take();
      return JSON.parse(grader.evaluate(JSON.stringify({ children: out.dump.children, doctype: prepared.tree.doctype }), JSON.stringify(checks)));
    },
    eval: (code) => vm.runInContext(code, ctx),
  };
}
module.exports = { trusted, openPage, context, LIBS };
