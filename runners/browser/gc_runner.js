// ゲーム（Godot）から呼ばれる窓口。window.gcRunner.run(依頼の JSON, 結果を受け取る関数)
// プレイヤーのコードは毎回新しい Web Worker で動かし、時間切れなら Worker ごと止める。
(() => {
  const FILES = ["runners/python/runner.py", "runners/python/worker.py", "runners/python/limits.py", "runners/python/grader.py",
    "runners/python/snake_sim.py", "runners/python/scout_sim.py", "runners/browser/bridge.py",
    "content/genres/snake/config.json", "content/genres/scout/config.json"];
  const sources = Promise.all(FILES.map(async (path) => {
    const response = await fetch("py/" + path);
    if (!response.ok) throw new Error(`${path} を読めません（${response.status}）`);
    return [path, await response.text()];
  })).then(Object.fromEntries);

  class PyWorker {
    constructor(role) {
      this.worker = new Worker("worker.js");
      this.waiting = new Map();
      this.next = 1;
      this.ready = new Promise((resolve, reject) => {
        this.worker.onmessage = ({ data }) => {
          if (data.id) {
            const one = this.waiting.get(data.id);
            this.waiting.delete(data.id);
            data.error ? one.reject(new Error(data.error)) : one.resolve(data.value);
          } else data.error ? reject(new Error(data.error)) : resolve();
        };
        this.worker.onerror = (event) => { reject(new Error(event.message)); this.waiting.forEach((one) => one.reject(new Error(event.message))); };
      });
      this.ready.catch(() => {});
      sources.then((all) => this.worker.postMessage({ start: role, sources: all }));
    }
    call(name, ...args) {
      const id = this.next++;
      return new Promise((resolve, reject) => { this.waiting.set(id, { resolve, reject }); this.worker.postMessage({ id, call: name, args }); });
    }
  }

  const host = new PyWorker("host");
  let spare = new PyWorker("player"); // 起動に時間がかかるので、次の1つを先に用意しておく

  async function runPlayer({ payload, timeout }) {
    const player = spare;
    spare = new PyWorker("player");
    let timer;
    try {
      await player.ready; // 起動の時間は制限時間に入れない
      const stopped = new Promise((resolve) => { timer = setTimeout(() => resolve('{"stopped":true}'), timeout * 1000); });
      return JSON.parse(await Promise.race([player.call("run_player", JSON.stringify(payload)), stopped]));
    } catch (error) {
      return { crashed: error.message };
    } finally {
      clearTimeout(timer);
      player.worker.terminate();
    }
  }

  async function run(request) {
    await sources;
    await host.ready;
    const plan = JSON.parse(await host.call("plan", request));
    if (plan.unsupported) return host.call("failure", plan.unsupported);
    const results = [];
    for (const one of plan.calls) results.push(await runPlayer(one));
    return host.call("finish", request, JSON.stringify(results));
  }

  window.gcRunner = {
    run(request, done) {
      run(request).then(done, (error) => done(JSON.stringify({ protocol: 1, ok: false, stdout: "", stderr: "", truncated: false, exit_code: null,
        error: { kind: "crash", name: "RunnerCrash", message: String(error.message), file: null, line: null, column: null, traceback: [] } })));
    },
  };
})();
