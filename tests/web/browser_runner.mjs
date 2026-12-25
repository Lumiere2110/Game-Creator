// ブラウザー版の実行部を、Node 上の Pyodide で確かめる：node tests/web/browser_runner.mjs <pyodide のフォルダ>
// スネークの全レッスン（盤面を使う採点を除く）で、正解は全部合格し、間違い例は書いてあるテストだけが落ちることを見る。
// ブラウザー版と同じように、時間切れになった実行部はスレッドごと止めて作り直す。
import fs from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { Worker, isMainThread, parentPort, workerData } from "node:worker_threads";

const root = path.resolve(import.meta.dirname, "../..");
const read = (name) => fs.readFileSync(path.join(root, name), "utf8");

async function serve({ role, folder }) {
  const { loadPyodide } = await import(pathToFileURL(path.join(folder, "pyodide.mjs")));
  const pyodide = await loadPyodide({ indexURL: folder + path.sep });
  pyodide.FS.mkdirTree("/gc/runners/python");
  for (const name of ["runner", "worker", "limits", "grader", "snake_sim", "scout_sim"]) {
    pyodide.FS.writeFile(`/gc/runners/python/${name}.py`, read(`runners/python/${name}.py`));
  }
  pyodide.FS.writeFile("/gc/runners/python/bridge.py", read("runners/browser/bridge.py"));
  pyodide.runPython('import sys; sys.path.insert(0, "/gc/runners/python")');
  const bridge = pyodide.pyimport("bridge");
  const calls = { plan: bridge.plan, finish: bridge.finish, run_player: bridge.run_player };
  if (role === "player") bridge.prepare_player();
  parentPort.on("message", ({ call, args }) => {
    try {
      parentPort.postMessage({ value: calls[call](...args) });
    } catch (error) {
      parentPort.postMessage({ error: String(error).slice(-1500) });
    }
  });
  parentPort.postMessage({ ready: true });
}

class PyThread {
  constructor(role, folder) {
    this.worker = new Worker(new URL(import.meta.url), { workerData: { role, folder } });
    this.ready = this.reply();
  }
  reply() {
    return new Promise((resolve, reject) => {
      this.worker.once("error", reject);
      this.worker.once("message", (data) => { this.worker.off("error", reject); data.error ? reject(new Error(data.error)) : resolve(data.value); });
    });
  }
  async call(call, ...args) {
    await this.ready;
    const reply = this.reply();
    this.worker.postMessage({ call, args });
    return reply;
  }
}

async function main() {
  const folder = path.resolve(process.argv[2]);
  const LANES = 4, TIMEOUT = 2000;
  let failed = 0, total = 0, stopped = 0, skipped = 0;
  const check = (ok, name) => { total++; if (!ok) { failed++; console.log("  違う:", name); } };

  const jobs = [];
  const lessons = path.join(root, "content/curriculum/python/snake/lessons");
  for (const id of fs.readdirSync(lessons)) {
    const file = (name) => fs.readFileSync(path.join(lessons, id, name), "utf8");
    const { task } = JSON.parse(file("lesson.json"));
    const cases = task.tests.filter((one) => !("sim" in one));
    skipped += task.tests.length - cases.length;
    if (!cases.length) continue;
    const names = new Set(cases.map((one) => one.name));
    const wrong = (task.wrong_solutions ?? []).map((one) => [one.file, (one.fails ?? []).filter((name) => names.has(name))]);
    for (const [name, fails] of [[task.solution, []], ...wrong]) {
      jobs.push([{ code: file(name), cases }, (result) => {
        const got = (result.cases ?? []).filter((one) => !one.passed).map((one) => one.name);
        check(result.cases && JSON.stringify(got.sort()) === JSON.stringify([...fails].sort()),
          `${id}/${name} 落ちた: ${got} / 書いてある: ${fails} ${JSON.stringify(result.error ?? "")}`);
      }]);
    }
  }
  for (const [code, name] of [["import js", "SandboxError"], ["import pyodide_js", "SandboxError"], ["import os", "SandboxError"],
    ["open('/gc/runners/python/grader.py')", "SandboxError"], ["open('memo.txt', 'w')", "SandboxError"], ["while True:\n    pass", "Timeout"]]) {
    jobs.push([{ code }, (result) => check(result.error && result.error.name === name, `${code} → ${JSON.stringify(result)}`)]);
  }

  async function lane() {
    const host = new PyThread("host", folder);
    let player = new PyThread("player", folder);
    for (let job = jobs.shift(); job; job = jobs.shift()) {
      const text = JSON.stringify(job[0]);
      const results = [];
      for (const { payload } of JSON.parse(await host.call("plan", text)).calls) {
        await player.ready;
        let timer;
        const late = new Promise((resolve) => { timer = setTimeout(() => resolve('{"stopped":true}'), TIMEOUT); });
        const answer = await Promise.race([player.call("run_player", JSON.stringify(payload)).catch((error) => JSON.stringify({ crashed: error.message })), late]);
        clearTimeout(timer);
        results.push(JSON.parse(answer));
        if (results.at(-1).stopped) { // 速さのため、時間切れのとき以外は同じ実行部を使い回す
          stopped++;
          await player.worker.terminate();
          player = new PyThread("player", folder);
        }
      }
      job[1](JSON.parse(await host.call("finish", text, JSON.stringify(results))));
    }
  }
  await Promise.all(Array.from({ length: LANES }, lane));
  console.log(`${total} 件中 ${failed} 件が違う（時間切れで止めた実行 ${stopped} 回、対象外の盤面のテスト ${skipped} 件）`);
  process.exit(failed || !total ? 1 : 0);
}

await (isMainThread ? main() : serve(workerData));
