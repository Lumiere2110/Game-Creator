// プレイヤーのコードを動かす Web Worker（ブラウザ版）。パソコン版で worker.py を動かす別プロセスにあたる。
//
// メインスレッド（gc_runtime.js）との約束：
//   受け取る：{type:"boot", pyodideBase, workerSource} → Pyodide と worker.py を読み込み {type:"loaded"} を返す
//             {type:"oneshot", payload}               → worker.web_oneshot() の結果を {type:"oneshot_done", text}
//             {type:"session_begin"}                  → 常駐セッションを始める（worker.py が ready を送る）
//             {type:"session_line", text}             → 1行渡す。終わったら {type:"eof"}
//   送る    ：{type:"line", text}（セッションの1行）、{type:"stderr", text}、{type:"crash", message}
// 時間切れはメインスレッドがこの Worker ごと止める。1つの Worker は1回の実行（または1つのセッション）にだけ使う。

let worker = null;
let protocol = null;

function crash(err) {
  postMessage({ type: "crash", message: String(err && err.message ? err.message : err) });
}

async function boot(m) {
  const { loadPyodide } = await import(m.pyodideBase + "pyodide.mjs");
  const py = await loadPyodide({
    indexURL: m.pyodideBase,
    stdout: () => {}, // プレイヤーの print は worker.py が受け取る。ここへ来るのは sys.__stdout__ への直接の書き込みだけ
    stderr: (text) => postMessage({ type: "stderr", text }),
  });
  py.FS.mkdirTree("/gc");
  py.FS.writeFile("/gc/worker.py", m.workerSource);
  py.runPython('import sys\nsys.path.insert(0, "/gc")\nimport worker\nsys.path.remove("/gc")');
  worker = py.pyimport("worker");
  postMessage({ type: "loaded" });
}

self.onmessage = async (ev) => {
  const m = ev.data;
  try {
    if (m.type === "boot") {
      await boot(m);
    } else if (m.type === "oneshot") {
      postMessage({ type: "oneshot_done", text: worker.web_oneshot(m.payload) });
    } else if (m.type === "session_begin") {
      protocol = worker.web_session_begin((line) => postMessage({ type: "line", text: line.replace(/\n$/, "") }));
    } else if (m.type === "session_line") {
      if (!worker.web_session_feed(protocol, m.text + "\n")) postMessage({ type: "eof" });
    }
  } catch (err) {
    crash(err);
  }
};
