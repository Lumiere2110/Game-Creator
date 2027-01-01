// ブラウザー版の C（runners/browser/gc_runner.js と c_worker.js）を、Chrome と同じ V8 を使う Node で動かす。
//   node tests/web/c_runner.mjs <pyodide のフォルダ> <build.py --web で作ったフォルダ> <依頼の JSON> <結果を書く JSON>
// 依頼は {名前: 依頼}。結果が正しいかは tests/c/check_browser.py が、Windows 版と同じ決まりで確かめる。
import fs from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { Worker as NodeWorker, isMainThread, parentPort, workerData } from "node:worker_threads";

const root = path.resolve(import.meta.dirname, "../..");

if (!isMainThread) {
  const self = { location: "http://localhost/worker.js", postMessage: (data) => parentPort.postMessage(data) };
  const { loadPyodide } = workerData.script === "worker.js" ? await import(pathToFileURL(path.join(workerData.pyodide, "pyodide.mjs"))) : {};
  const fetch = async (name) => new Response(fs.readFileSync(path.join(workerData.compiler, name.slice("c/".length))));
  new Function("self", "importScripts", "loadPyodide", "fetch", fs.readFileSync(path.join(root, "runners/browser", workerData.script), "utf8"))(
    self, () => {}, () => loadPyodide({ indexURL: workerData.pyodide + path.sep }), fetch);
  parentPort.on("message", (data) => self.onmessage({ data }));
} else {
  const [pyodide, compiler, asked, answered] = process.argv.slice(2).map((one) => path.resolve(one));
  let killed = 0;
  class FakeWorker {
    constructor(script) { this.thread = new NodeWorker(new URL(import.meta.url), { workerData: { pyodide, compiler, script } }); this.thread.on("message", (data) => this.onmessage({ data })); }
    postMessage(data) { this.thread.postMessage(data); }
    terminate() { killed++; this.thread.terminate(); }
  }
  const window = { addEventListener() {} };
  const fetch = async (name) => ({ ok: true, text: async () => fs.readFileSync(path.join(root, name.slice("py/".length)), "utf8") });
  new Function("window", "fetch", "Worker", fs.readFileSync(path.join(root, "runners/browser/gc_runner.js"), "utf8"))(window, fetch, FakeWorker);
  const results = {}, times = [];
  for (const [name, request] of Object.entries(JSON.parse(fs.readFileSync(asked, "utf8")))) {
    const begin = performance.now();
    results[name] = JSON.parse(await new Promise((resolve) => window.gcRunner.run(JSON.stringify({ protocol: 1, runner: "c", ...request }), resolve)));
    times.push([Math.round(performance.now() - begin), name]);
  }
  fs.writeFileSync(answered, JSON.stringify(results, null, 1));
  times.sort((a, b) => b[0] - a[0]);
  console.log(`${times.length} 件、途中で止めた Worker ${killed} 個、真ん中の時間 ${times[times.length >> 1][0]} ミリ秒、長いもの ${JSON.stringify(times.slice(0, 5))}`);
  console.log(`使ったメモリ（Node 全体）${Math.round(process.resourceUsage().maxRSS / 1024)} MB`);
  process.exit(0);
}
