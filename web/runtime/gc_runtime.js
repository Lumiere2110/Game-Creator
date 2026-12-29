// Game Creator ブラウザ版の実行環境（メインスレッド側）。
//
// - メインスレッドの Pyodide で runner.py / grader.py（web_host.py 経由）を動かす。これは信頼できるコードだけ。
// - プレイヤーのコードは、別の Web Worker の中の Pyodide で worker.py が動かす（player_worker.js）。
//   1回の実行ごとに Worker を作り直し、時間切れのときは Worker ごと止める（パソコン版でプロセスを止めるのと同じ）。
// - 待ち時間を減らすため、読み込み済みの Worker を予備として数個用意しておく。
//
// 使い方：
//   const rt = new GameCreatorRuntime({ assetBase: "./" });
//   await rt.init();
//   const resultJson = await rt.request(JSON.stringify({ code: "print(1)" }));

export const PYODIDE_VERSION = "0.29.5";
export const PYODIDE_BASE = `https://cdn.jsdelivr.net/pyodide/v${PYODIDE_VERSION}/full/`;
export const EXPECTED_PYTHON = [3, 13];

const RUNNER_FILES = ["runner.py", "grader.py", "snake_sim.py", "limits.py", "syncrun.py", "web_host.py"];
const GENRE_CONFIGS = ["snake"];
// Worker が Pyodide を読み込むのを待つ上限。初めての読み込みは CDN から数十MB を取るので長めにする。
const WORKER_BOOT_TIMEOUT_MS = 120_000;
// 常駐セッションの stderr の上限（パソコン版の _SessionStderrDrain と同じ SESSION_MAX_LINE_BYTES）
const SESSION_MAX_STDERR_BYTES = 512 * 1024;
const encoder = new TextEncoder();

function byteLength(text) {
  return encoder.encode(text).length;
}

async function fetchText(url) {
  const res = await fetch(url);
  if (!res.ok) throw new Error(`${url} を読み込めません（${res.status}）`);
  return await res.text();
}

export class GameCreatorRuntime {
  constructor({ assetBase = "./", pyodideBase = PYODIDE_BASE, spareWorkers = 2 } = {}) {
    this.assetBase = new URL(assetBase, document.baseURI).href;
    this.pyodideBase = pyodideBase;
    this.spareCount = Math.max(1, spareWorkers);
    this.spares = [];
    this.booting = 0; // 読み込み中の予備の数（制限時間を数えない間を決める）
    this.sessions = new Map();
    this.nextSessionId = 1;
    this.py = null;
    this.host = null;
    this.workerSource = "";
  }

  async init(onProgress = () => {}) {
    onProgress("Python を読み込んでいます");
    const { loadPyodide } = await import(this.pyodideBase + "pyodide.mjs");
    this.py = await loadPyodide({ indexURL: this.pyodideBase });

    onProgress("ランナーを準備しています");
    const runnerDir = "/gc/runners/python";
    this.py.FS.mkdirTree(runnerDir);
    for (const name of RUNNER_FILES) {
      this.py.FS.writeFile(`${runnerDir}/${name}`, await fetchText(`${this.assetBase}runners/python/${name}`));
    }
    for (const genre of GENRE_CONFIGS) {
      const dir = `/gc/content/genres/${genre}`;
      this.py.FS.mkdirTree(dir);
      this.py.FS.writeFile(`${dir}/config.json`, await fetchText(`${this.assetBase}content/genres/${genre}/config.json`));
    }
    this.workerSource = await fetchText(`${this.assetBase}runners/python/worker.py`);
    this.py.runPython(`import sys\nsys.path.insert(0, "${runnerDir}")\nimport web_host`);
    this.host = this.py.pyimport("web_host");
    this.host.setup(this._bridge());

    const info = JSON.parse(this.host.info());
    const [major, minor] = info.version_info;
    if (major !== EXPECTED_PYTHON[0] || minor !== EXPECTED_PYTHON[1]) {
      throw new Error(`Python ${EXPECTED_PYTHON.join(".")} が必要ですが、読み込んだのは ${info.python} です`);
    }
    this.info = info;
    onProgress("実行の準備をしています");
    this._fillSpares();
    try {
      await this.spares[0].loaded;
    } catch (err) {
      for (const handle of this.spares) this._kill(handle);
      this.spares = [];
      throw err;
    }
    onProgress("準備ができました");
    return info;
  }

  // ---- Godot / 画面から使う入口 ----

  /** runner.py の1回の依頼（実行・採点）。JSON の文字を受け取り、JSON の文字を返す。 */
  async request(requestJson) {
    return await this.host.handle_request_json(requestJson);
  }

  /** 常駐セッション CLI（runner.py --session と同じ1行ずつの依頼）。 */
  sessionCliOpen() {
    return this.host.cli_open();
  }

  async sessionCliLine(cliId, line) {
    return await this.host.cli_line(cliId, line);
  }

  sessionCliClose(cliId) {
    this.host.cli_close(cliId);
  }

  // ---- 予備の Worker ----

  _spawn() {
    const worker = new Worker(new URL("./player_worker.js", import.meta.url), { type: "module" });
    const handle = {
      worker, stderr: "", stderrBytes: 0, maxStderrBytes: Infinity, onMessage: null, onStderrOverflow: null, dead: false,
    };
    this.booting += 1;
    let counted = true;
    const bootDone = () => {
      if (counted) {
        counted = false;
        this.booting -= 1;
      }
    };
    handle.loaded = new Promise((resolve, reject) => {
      const fail = (message) => {
        bootDone();
        clearTimeout(timer);
        this._kill(handle);
        reject(new Error(message));
      };
      const timer = setTimeout(() => fail("実行環境（Python）の読み込みが制限時間内に終わりませんでした"),
        WORKER_BOOT_TIMEOUT_MS);
      worker.onmessage = (ev) => {
        const m = ev.data;
        if (m.type === "loaded") {
          bootDone();
          clearTimeout(timer);
          worker.onmessage = (e) => this._dispatch(handle, e.data);
          resolve(handle);
        } else if (m.type === "crash") {
          fail(m.message);
        }
      };
      worker.onerror = (e) => fail(e.message || "Worker を起動できませんでした");
    });
    handle.loaded.catch(() => {});
    worker.postMessage({ type: "boot", pyodideBase: this.pyodideBase, workerSource: this.workerSource });
    return handle;
  }

  _dispatch(handle, m) {
    if (handle.dead) return;
    if (m.type === "stderr") {
      handle.stderrBytes += byteLength(m.text) + 1;
      handle.stderr = (handle.stderr + m.text + "\n").slice(-4096);
      // パソコン版は stderr が上限を超えた時点でプロセスを止め、出力が多すぎる（OutputLimit）とする
      if (handle.stderrBytes > handle.maxStderrBytes && handle.onStderrOverflow) handle.onStderrOverflow();
      return;
    }
    if (handle.onMessage) handle.onMessage(m);
  }

  _fillSpares() {
    this.spares = this.spares.filter((h) => !h.dead);
    while (this.spares.length < this.spareCount) this.spares.push(this._spawn());
  }

  async _take() {
    // 読み込みに続けて失敗するとき（CDN の障害など）は、予備の数 + 1 回で諦める（Worker を作り続けない）
    let lastError = null;
    for (let attempt = 0; attempt <= this.spareCount; attempt++) {
      this._fillSpares();
      const handle = this.spares.shift();
      try {
        await handle.loaded;
      } catch (err) {
        lastError = err;
        continue;
      }
      // 次の実行のために、すぐ予備を補充する（読み込みは別のスレッド。重い import は時間を数える前に済ませてある）
      this._fillSpares();
      handle.worker.onerror = (e) => {
        const listener = handle.onMessage;
        if (listener) listener({ type: "crash", message: e.message || "Worker が止まりました" });
      };
      return handle;
    }
    throw lastError || new Error("実行環境（Python）を用意できませんでした");
  }

  _kill(handle) {
    const wasAlive = !handle.dead;
    if (wasAlive) handle.worker.terminate();
    handle.dead = true;
    handle.onMessage = null;
    handle.onStderrOverflow = null;
    if (wasAlive && this.spares.indexOf(handle) < 0) this._fillSpares();
  }

  /**
   * 制限時間のタイマー。予備の Worker が読み込み中の間は、時間を数えない。
   * Python の読み込みは CPU を強く使い、実行と重なると、すぐ終わるコードでも制限時間を超えることがある
   * （CI の 2 コアの環境で、例外を出すだけのコードが「5 秒以内に終わりませんでした」になった）。
   * 終わらないコードは、読み込みが終わったあと、制限時間ちょうどで止まる。
   * 戻り値は、タイマーを止める関数。
   */
  _limitTimer(seconds, onExpire) {
    const limitMs = seconds * 1000;
    let used = 0;
    let last = performance.now();
    let handle = null;
    const step = () => {
      const now = performance.now();
      if (this.booting === 0) used += now - last;
      last = now;
      if (used >= limitMs) {
        handle = null;
        onExpire();
        return;
      }
      // 読み込み中でなければ残りの時間ちょうどに、読み込み中なら少しあとに、もう一度調べる
      handle = setTimeout(step, this.booting === 0 ? Math.max(1, limitMs - used) : 50);
    };
    handle = setTimeout(step, this.booting === 0 ? limitMs : 50);
    return () => {
      if (handle !== null) clearTimeout(handle);
      handle = null;
    };
  }

  // ---- web_host.py から呼ばれる bridge ----

  _bridge() {
    return {
      runOnce: (payload, timeoutSec, maxBytes) => this._runOnce(payload, timeoutSec, maxBytes),
      sessionOpen: () => this._sessionOpen(),
      sessionAlive: (id) => {
        const s = this.sessions.get(id);
        return !!s && s.alive;
      },
      sessionSend: (id, text) => {
        const s = this.sessions.get(id);
        if (s && s.alive) s.handle.worker.postMessage({ type: "session_line", text });
      },
      sessionRecv: (id, timeoutSec, maxBytes) => this._sessionRecv(id, timeoutSec, maxBytes),
      sessionClose: (id) => {
        const s = this.sessions.get(id);
        if (!s) return [false, ""];
        this.sessions.delete(id);
        s.alive = false;
        this._kill(s.handle);
        const waiter = s.waiter;
        s.waiter = null;
        if (waiter) waiter(["eof", null]);
        return [s.stderrOverflow, s.handle.stderr.trim()];
      },
    };
  }

  async _runOnce(payload, timeoutSec, maxBytes) {
    let handle;
    try {
      handle = await this._take();
    } catch (err) {
      // パソコン版でプロセスを起動できなかったときと同じく、異常終了（RunnerCrash）として返す
      return { timedOut: false, overflow: false, stdout: "", stderr: String(err && err.message ? err.message : err), returncode: null };
    }
    return await new Promise((resolve) => {
      let done = false;
      const finish = (result) => {
        if (done) return;
        done = true;
        if (stopTimer) stopTimer();
        clearTimeout(startGuard);
        this._kill(handle);
        resolve(result);
      };
      // 時間は Worker が実行を始めた合図（started）から数える（パソコン版でプロセスを起動してから数えるのに近い）
      let stopTimer = null;
      const startTimer = () => {
        if (stopTimer === null && !done) {
          stopTimer = this._limitTimer(timeoutSec,
            () => finish({ timedOut: true, overflow: false, stdout: "", stderr: "", returncode: null }));
        }
      };
      // 合図が届かないまま止まったときの予備（読み込み済みの Worker なら、合図はすぐ届く）
      const startGuard = setTimeout(startTimer, 2000);
      handle.maxStderrBytes = maxBytes;
      handle.onStderrOverflow = () => finish({ timedOut: false, overflow: true, stdout: "", stderr: "", returncode: null });
      handle.onMessage = (m) => {
        if (m.type === "started") {
          clearTimeout(startGuard);
          startTimer();
        } else if (m.type === "oneshot_done") {
          const overflow = byteLength(m.text) > maxBytes || handle.stderrBytes > maxBytes;
          finish({ timedOut: false, overflow, stdout: m.text, stderr: handle.stderr, returncode: 0 });
        } else if (m.type === "crash") {
          finish({ timedOut: false, overflow: false, stdout: "", stderr: (handle.stderr + m.message).trim(), returncode: null });
        }
      };
      handle.worker.postMessage({ type: "oneshot", payload });
    });
  }

  async _sessionOpen() {
    let handle;
    try {
      handle = await this._take();
    } catch (err) {
      return { id: -1, error: String(err && err.message ? err.message : err) };
    }
    const id = this.nextSessionId++;
    const s = { handle, queue: [], waiter: null, alive: true, stderrOverflow: false };
    const deliver = () => {
      if (s.waiter && s.queue.length) {
        const w = s.waiter;
        s.waiter = null;
        w(s.queue.shift());
      }
    };
    handle.maxStderrBytes = SESSION_MAX_STDERR_BYTES;
    handle.onStderrOverflow = () => {
      // パソコン版はここでプロセスを止め、次の応答を待っていたところへ「終わり」が届く
      s.stderrOverflow = true;
      s.alive = false;
      this._kill(handle);
      s.queue.push(["eof", null]);
      deliver();
    };
    handle.onMessage = (m) => {
      if (m.type === "line") {
        s.queue.push(["line", m.text]);
      } else if (m.type === "eof" || m.type === "crash") {
        if (m.type === "crash") handle.stderr = (handle.stderr + m.message + "\n").slice(-4096);
        s.alive = false;
        this._kill(handle);
        s.queue.push(["eof", null]);
      }
      deliver();
    };
    this.sessions.set(id, s);
    handle.worker.postMessage({ type: "session_begin" });
    return { id, error: "" };
  }

  async _sessionRecv(id, timeoutSec, maxBytes) {
    const s = this.sessions.get(id);
    if (!s) return ["eof", null];
    const check = (item) => {
      if (item[0] === "line" && byteLength(item[1]) + 1 > maxBytes) {
        s.alive = false;
        this._kill(s.handle);
        return ["overflow", null];
      }
      return item;
    };
    if (s.queue.length) return check(s.queue.shift());
    if (s.waiter) throw new Error("同じセッションで応答を2つ同時に待つことはできません");
    return await new Promise((resolve) => {
      const waiter = (item) => {
        stopTimer();
        resolve(check(item));
      };
      const stopTimer = this._limitTimer(timeoutSec, () => {
        if (s.waiter === waiter) s.waiter = null;
        resolve(undefined); // Python では None になる（null は JsNull になる）
      });
      s.waiter = waiter;
    });
  }
}
