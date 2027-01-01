// ブラウザー版の実行部（runners/browser/）を、Node 上の Pyodide でそのまま動かして確かめる。
//   node tests/web/browser_runner.mjs <pyodide のフォルダ> <quickjs の wheel> [レッスンの場所に含まれる文字]
// 全レッスンで、正解は全部合格し、間違い例は書いてあるテストだけが落ちることを見る。
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { Worker as NodeWorker, isMainThread, parentPort, workerData } from "node:worker_threads";

const root = path.resolve(import.meta.dirname, "../..");

// --- Web Worker の代わり：worker.js を、本物の Pyodide と一緒にスレッドの中で動かす
if (!isMainThread) {
  const { loadPyodide } = workerData.script === "c_worker.js" ? {} : await import(pathToFileURL(path.join(workerData.folder, "pyodide.mjs")));
  const self = { location: "http://localhost/worker.js", postMessage: (data) => parentPort.postMessage(data) };
  const code = fs.readFileSync(path.join(root, "runners/browser", workerData.script), "utf8");
  const fetch = async (name) => name.startsWith("c/") ? { ok: false, status: 404 } : ({ ok: true, arrayBuffer: async () => new Uint8Array(fs.readFileSync(workerData.wheel)).buffer }); // 取りに来るのは wheel だけ
  new Function("self", "importScripts", "loadPyodide", "fetch", code)(self, () => {}, () => loadPyodide({ indexURL: workerData.folder + path.sep }), fetch);
  parentPort.on("message", (data) => self.onmessage({ data }));
}

const files = isMainThread && { folder: path.resolve(process.argv[2]), wheel: path.resolve(process.argv[3]) };
const only = isMainThread && process.argv[4];
const idle = []; // 起動を減らすため、返事をし終えたプレイヤー用のスレッドは使い回す（ブラウザーでは毎回新しくする）
let boots = 0, killed = 0;

class FakeWorker {
  constructor(script) { this.script = script; }
  postMessage(data) {
    if (data.start) {
      this.role = data.start;
      const old = data.start === "player" && idle.pop();
      this.thread = old || (boots++, new NodeWorker(new URL(import.meta.url), { workerData: { ...files, script: this.script } }));
      this.waiting = 0;
      this.thread.removeAllListeners("message");
      this.thread.on("message", (reply) => { this.waiting--; this.onmessage({ data: reply }); });
      if (old) { queueMicrotask(() => this.onmessage({ data: { ready: true } })); return; }
    }
    this.waiting++;
    this.thread.postMessage(data);
  }
  terminate() {
    if (!this.thread) return;
    if (this.waiting === 0 && this.role === "player") idle.push(this.thread);
    else { killed++; this.thread.terminate(); }
    this.thread = null;
  }
}

// Godot の JSON.stringify と同じく、数をすべて小数で書く（300 → 300.0）
function godotJson(value) {
  if (typeof value === "number") return Number.isInteger(value) ? value.toFixed(1) : String(value);
  if (Array.isArray(value)) return `[${value.map(godotJson)}]`;
  if (value && typeof value === "object") return `{${Object.entries(value).map(([key, one]) => JSON.stringify(key) + ":" + godotJson(one))}}`;
  return JSON.stringify(value);
}

function openRunner() {
  const window = { addEventListener() {} };
  const fetch = async (name) => ({ ok: true, text: async () => fs.readFileSync(path.join(root, name.slice("py/".length)), "utf8") });
  new Function("window", "fetch", "Worker", fs.readFileSync(path.join(root, "runners/browser/gc_runner.js"), "utf8"))(window, fetch, FakeWorker);
  return window.gcRunner;
}

async function main() {
  let failed = 0, total = 0, sims = 0;
  const check = (ok, name) => { total++; if (!ok) { failed++; console.log("  違う:", name); } };
  const jobs = [];
  for (const course of ["python/snake", "python/scout"]) {
    const lessons = path.join(root, "content/curriculum", course, "lessons");
    for (const id of fs.readdirSync(lessons)) {
      if (only && !`${course}/${id}`.includes(only)) continue;
      const file = (name) => fs.readFileSync(path.join(lessons, id, name), "utf8");
      const { task } = JSON.parse(file("lesson.json"));
      for (const [name, fails] of [[task.solution, []], ...(task.wrong_solutions ?? []).map((one) => [one.file, one.fails ?? []])]) {
        jobs.push([{ protocol: 1, code: file(name), cases: task.tests, timeout: 2 }, (result) => {
          const cases = result.cases ?? [];
          sims += cases.filter((one) => one.kind === "sim").length;
          const got = cases.filter((one) => !one.passed).map((one) => one.name);
          check(result.cases && JSON.stringify(got.sort()) === JSON.stringify([...fails].sort()), `${course}/${id}/${name} 落ちた: ${got} / 書いてある: ${fails} `
            + JSON.stringify(result.error ?? cases.filter((one) => !one.passed).map((one) => [one.error?.message, one.actual])));
        }]);
      }
    }
  }
  const webLessons = path.join(root, "content/curriculum/web/website/lessons");
  for (const id of fs.readdirSync(webLessons)) {
    if (only && !`web/website/${id}`.includes(only)) continue;
    const readFolder = (name) => Object.fromEntries(fs.readdirSync(path.join(webLessons, id, name)).map((file) => [file, fs.readFileSync(path.join(webLessons, id, name, file), "utf8")]));
    const { task } = JSON.parse(fs.readFileSync(path.join(webLessons, id, "lesson.json"), "utf8"));
    for (const [name, fails] of [["solution", []], ...(task.wrong_solutions ?? []).map((one) => [one.folder, one.fails ?? []])]) {
      jobs.push([{ protocol: 1, files: { ...readFolder("solution"), ...readFolder(name) }, cases: task.tests, timeout: 2 }, (result) => {
        const got = (result.cases ?? []).filter((one) => !one.passed).map((one) => one.name);
        check(result.cases && JSON.stringify(got.sort()) === JSON.stringify([...fails].sort()), `web/${id}/${name} 落ちた: ${got} / 書いてある: ${fails} ${JSON.stringify(result.error)}`);
      }]);
    }
  }
  const page = (script) => ({ "index.html": '<!DOCTYPE html><html lang="ja"><head><title>a</title><script src="script.js" defer></script></head><body><p>a</p></body></html>', "script.js": script });
  for (const [script, name, line] of [["let a = 1;\na.b.c();", "TypeError", 2], ["let a = ;", "SyntaxError", 1], ["while (true) {}", "Timeout", null],
    ["const a = []; while (true) a.push(new Array(1000).fill(1));", "MemoryLimit", null], ["const a = []; while (true) a.push('x'.repeat(100000) + a.length);", "MemoryLimit", null], ["function f() { return f() + 1; }\nf();", "RangeError", 1], ["fetch('x')", "ReferenceError", 1]]) {
    jobs.push([{ protocol: 1, files: page(script), timeout: 2 }, (result) => check(result.error && (!name || (result.error.name === name && result.error.line === line)), `${script} → ${JSON.stringify(result)}`)]);
  }
  jobs.push([{ protocol: 1, files: page("console.log(1 + 2);"), timeout: 2 }, (result) => check(result.stdout === "3\n", `出力 → ${JSON.stringify(result)}`)]);
  jobs.push([{ protocol: 1, files: { "../a": "" } }, (result) => check(result.error?.name === "BadRequest", `ファイル名 → ${JSON.stringify(result)}`)]);
  for (const [code, name] of [["import dataclasses\nprint([one for one in ('js', 'pyodide', 'worker', 'bridge') if one in dataclasses.sys.modules])", null], ["import js", "SandboxError"], ["import pyodide_js", "SandboxError"], ["import os", "SandboxError"],
    ["open('/gc/runners/python/grader.py')", "SandboxError"], ["open('memo.txt', 'w')", "SandboxError"], ["while True:\n    pass", "Timeout"]]) {
    jobs.push([{ protocol: 1, code, timeout: 2 }, (result) => check(name ? result.error?.name === name : result.stdout === "[]\n", `${code} → ${JSON.stringify(result)}`)]);
  }

  // 言語の指定。まだ動かせない言語は、Python で動かさずに断る
  jobs.push([{ protocol: 1, runner: "python", code: "print(1)", timeout: 2 }, (result) => check(result.stdout === "1\n", `runner: python → ${JSON.stringify(result)}`)]);
  for (const runner of ["c", "../python", ""]) {
    jobs.push([{ protocol: 1, runner, code: "print(1)", timeout: 2 }, (result) => check(result.error?.kind === "environment" && result.stdout === "" && !result.ok, `runner: ${runner} → ${JSON.stringify(result)}`)]);
  }

  // 盤面を動かす窓口（sessionStart など）。1つの窓口で続けて使う
  async function sessions(runner) {
    const play = async (code, states, options = {}) => {
      let next;
      const got = [];
      const reply = () => new Promise((resolve) => { next = resolve; });
      let one = reply();
      runner.sessionStart(JSON.stringify({ code, tick_timeout: 0.2, actions: ["up", "down", "left", "right"], ...options }), (text) => next(JSON.parse(text)));
      got.push(await one);
      for (const [seq, state] of states.entries()) {
        if (!got.at(-1).ok) break;
        one = reply();
        runner.sessionTick(seq, JSON.stringify(state));
        got.push(await one);
      }
      return got;
    };
    const state = { head: [3, 4], body: [[3, 4]], obstacles: [], target: [5, 4], direction: "right", tick: 0 };
    const cases = [
      ["ふつうに動く", "n = 0\ndef update(state):\n    global n\n    n += 1\n    print(n, state['head'])\n    return 'up'", (r) => r.length === 4 && r[3].action === "up" && r[3].stdout === "3 (3, 4)\n"],
      ["update がない", "x = 1", (r) => r.length === 1 && r[0].error.name === "MissingFunction"],
      ["構文エラー", "def update(state)\n    return 'up'", (r) => r[0].error.name === "SyntaxError" && r[0].error.line === 1],
      ["読み込みが終わらない", "while True: pass", (r) => r[0].error.name === "Timeout" && r[0].error.message.startsWith("初期化の制限時間（2 秒）")],
      ["1手が終わらない", "def update(state):\n    while state['tick'] == 0: pass", (r) => r[1].error.name === "Timeout" && r[1].error.message.startsWith("1ティックの制限時間（0.2 秒）")],
      ["途中のエラー", "def update(state):\n    return state['nothing']", (r) => r[1].error.name === "KeyError" && r[1].error.line === 2],
      ["使えない向き", "def update(state):\n    return 'jump'", (r) => r[1].error.name === "InvalidAction"],
      ["使えないモジュール", "def update(state):\n    import js", (r) => r[1].error.name === "SandboxError"],
      ["止めたあとも次が動く", "def update(state):\n    return 'left'", (r) => r[3].action === "left"],
    ];
    const refused = await play("def update(state):\n    return 'up'", [state], { runner: "c" });
    check(refused.length === 1 && refused[0].op === "init" && refused[0].error.kind === "environment", `盤面：まだない言語 → ${JSON.stringify(refused)}`);
    for (const [name, code, ok] of cases) {
      const got = await play(code, [state, state, state]);
      check(ok(got), `盤面：${name} → ${JSON.stringify(got)}`);
    }
  }

  const lanes = Math.max(2, Math.min(4, os.availableParallelism() - 1));
  await Promise.all(Array.from({ length: lanes }, async (_, index) => {
    const runner = openRunner();
    if (index === 0 && !only) await sessions(runner);
    for (let job = jobs.shift(); job; job = jobs.shift()) {
      job[1](JSON.parse(await new Promise((resolve) => runner.run(godotJson(job[0]), resolve))));
    }
  }));
  console.log(`${total} 件中 ${failed} 件が違う（盤面を使う採点 ${sims} 回、起動 ${boots} 回、途中で止めた実行 ${killed} 回）`);
  process.exit(failed || !total ? 1 : 0);
}

if (isMainThread) await main();
