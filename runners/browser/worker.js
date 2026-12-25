// Pyodide を動かす Web Worker。role が "host" なら採点のまとめ役、"player" ならプレイヤーのコードを1回だけ（盤面を使うときは1ゲームだけ）動かす。
importScripts("pyodide/pyodide.js");

let functions;

async function start(role, sources) {
  const pyodide = await loadPyodide({ indexURL: new URL("pyodide/", self.location).href });
  pyodide.FS.mkdirTree("/gc/runners/python");
  pyodide.FS.mkdirTree("/gc/runners/browser");
  pyodide.FS.mkdirTree("/gc/content/genres/snake");
  pyodide.FS.mkdirTree("/gc/content/genres/scout");
  for (const [path, text] of Object.entries(sources)) pyodide.FS.writeFile("/gc/" + path, text);
  pyodide.runPython('import sys; sys.path[:0] = ["/gc/runners/python", "/gc/runners/browser"]');
  const bridge = pyodide.pyimport("bridge");
  if (role === "host") {
    functions = { plan: bridge.plan, finish: bridge.finish, failure: bridge.failure, sim_next: bridge.sim_next,
      session_plan: bridge.session_plan, session_failure: bridge.session_failure };
    functions.failure("準備"); // runner.py を先に読み込んでおく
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
