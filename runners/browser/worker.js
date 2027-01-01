// Pyodide を動かす Web Worker。role が "host" なら採点のまとめ役、"player" ならプレイヤーのコードを1回だけ（盤面を使うときは1ゲームだけ）、
// "web" ならウェブ制作コースのページを動かす。
importScripts("pyodide/pyodide.js");

let functions;

async function start(role, sources) {
  const pyodide = await loadPyodide({ indexURL: new URL("pyodide/", self.location).href });
  for (const [path, text] of Object.entries(sources)) {
    pyodide.FS.mkdirTree("/gc/" + path.slice(0, path.lastIndexOf("/")));
    pyodide.FS.writeFile("/gc/" + path, text);
  }
  if (role === "web") {
    const response = await fetch("quickjs.whl");
    if (!response.ok) throw new Error(`JavaScript を動かす部品を読めません（${response.status}）`);
    pyodide.unpackArchive(await response.arrayBuffer(), "whl");
  }
  pyodide.runPython(`import sys; sys.path[:0] = ["/gc/runners/python", "/gc/runners/browser", "/gc/runners/c"${role === "web" ? ', "/gc/runners/web"' : ""}]`);
  const bridge = pyodide.pyimport("bridge");
  if (role === "host") {
    functions = { plan: bridge.plan, finish: bridge.finish, failure: bridge.failure, sim_next: bridge.sim_next,
      session_plan: bridge.session_plan, session_failure: bridge.session_failure,
      c_start: bridge.c_start, c_next: bridge.c_next, c_failure: bridge.c_failure };
    functions.failure("準備"); // runner.py を先に読み込んでおく
  } else if (role === "web") {
    functions = { run_web: bridge.run_web };
    functions.run_web('{"files":{"index.html":"<p></p>"},"js_timeout":5}'); // 1回目は遅いので、先に動かしておく
  } else {
    functions = { run_player: bridge.run_player, session_open: bridge.session_open, session_send: bridge.session_send };
    bridge.prepare_player();
  }
}

self.onmessage = async ({ data }) => {
  try {
    if (data.start) {
      await start(data.start, data.sources);
      self.postMessage({ ready: true });
    } else {
      self.postMessage({ id: data.id, value: functions[data.call](...data.args) });
    }
  } catch (error) {
    self.postMessage({ id: data.id, error: String(error).slice(-2000) });
  }
};
