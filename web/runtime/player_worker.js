// プレイヤーのコードを動かす Web Worker（ブラウザ版）。パソコン版で worker.py を動かす別プロセスにあたる。
//
// メインスレッド（gc_runtime.js）との約束：
//   受け取る：{type:"boot", pyodideBase, workerSource} → Pyodide と worker.py を読み込み {type:"loaded"} を返す
//             {type:"oneshot", payload}               → worker.web_oneshot() の結果を {type:"oneshot_done", text}
//             {type:"session_begin"}                  → 常駐セッションを始める（worker.py が ready を送る）
//             {type:"session_line", text}             → 1行渡す。終わったら {type:"eof"}
//   送る    ：{type:"line", text}（セッションの1行）、{type:"stderr", text}、{type:"crash", message}
// 時間切れはメインスレッドがこの Worker ごと止める。1つの Worker は1回の実行（または1つのセッション）にだけ使う。

let webOneshot = null;
let webSessionBegin = null;
let feed = null;

function crash(err) {
  postMessage({ type: "crash", message: String(err && err.message ? err.message : err) });
}

async function boot(m) {
  const { loadPyodide } = await import(m.pyodideBase + "pyodide.mjs");
  const py = await loadPyodide({
    indexURL: m.pyodideBase,
    stdin: () => null, // sys.__stdin__ はすぐ終わり（パソコン版で記述子 0 を空にしているのと同じ）
    stdout: () => {}, // プレイヤーの print は worker.py が受け取る。ここへ来るのは sys.__stdout__ への直接の書き込みだけ
    stderr: (text) => postMessage({ type: "stderr", text }),
  });
  py.FS.mkdirTree("/gc");
  py.FS.writeFile("/gc/worker.py", m.workerSource);
  py.runPython('import sys\nsys.path.insert(0, "/gc")\nimport worker\nsys.path.remove("/gc")');
  const worker = py.pyimport("worker");
  worker.preload_allowed_modules(); // 時間を数える前に、許可したモジュールを読み込んでおく
  // 関数は先に取っておく。サンドボックスを入れると worker は sys.modules から外れる（worker.py の _hide_host_modules）
  // 属性から取った PyProxy は「借りもの」で、元の worker を destroy すると一緒に壊れる。copy() で自分のものにする
  webOneshot = worker.web_oneshot.copy();
  webSessionBegin = worker.web_session_begin.copy();
  postMessage({ type: "loaded" });
}

self.onmessage = async (ev) => {
  const m = ev.data;
  try {
    if (m.type === "boot") {
      await boot(m);
    } else if (m.type === "oneshot") {
      postMessage({ type: "started" });
      postMessage({ type: "oneshot_done", text: webOneshot(m.payload) });
    } else if (m.type === "session_begin") {
      feed = webSessionBegin((line) => postMessage({ type: "line", text: line.replace(/\n$/, "") }));
    } else if (m.type === "session_line") {
      if (!feed || !feed(m.text + "\n")) {
        if (feed) feed.destroy();
        feed = null;
        postMessage({ type: "eof" });
      }
    }
  } catch (err) {
    crash(err);
  }
};
