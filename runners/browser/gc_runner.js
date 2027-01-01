// ゲーム（Godot）から呼ばれる窓口。
//   gcRunner.run(依頼の JSON, 結果を受け取る関数)          実行と採点
//   gcRunner.preview(ファイル名と中身の JSON)              書いたページをゲームの上に出す
//   gcRunner.sessionStart(設定とコードの JSON, 返事を受け取る関数)、sessionTick(番号, state の JSON)、sessionStop()   盤面を動かす
// プレイヤーのコードは毎回新しい Web Worker で動かし、時間切れなら Worker ごと止める。
(() => {
  const FILES = ["runners/python/runner.py", "runners/python/worker.py", "runners/python/limits.py", "runners/python/grader.py",
    "runners/python/snake_sim.py", "runners/python/scout_sim.py", "runners/browser/bridge.py",
    "runners/c/core.py", "runners/c/wasmfile.py",
    "content/genres/snake/config.json", "content/genres/scout/config.json", "runners/web/runner.py", "runners/web/worker_js.py",
    ...["html", "css", "dom", "grade", "player"].map((name) => `runners/web/js/${name}.js`)];
  const sources = Promise.all(FILES.map(async (path) => {
    const response = await fetch("py/" + path);
    if (!response.ok) throw new Error(`${path} を読めません（${response.status}）`);
    return [path, await response.text()];
  })).then(Object.fromEntries);

  const GRACE_MS = 150;

  class PyWorker {
    constructor(role, script = "worker.js") {
      this.worker = new Worker(script);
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

  function takePlayer() {
    const player = spare;
    spare = new PyWorker("player");
    return player;
  }

  // answer が seconds 秒以内に来なければ null。画面の処理が重くて返事の受け取りだけ遅れることがあるので、少し余分に待つ。
  async function within(answer, seconds) {
    let timer;
    const late = new Promise((resolve) => { timer = setTimeout(() => { timer = setTimeout(() => resolve(null), GRACE_MS); }, seconds * 1000); });
    try {
      return await Promise.race([answer, late]);
    } finally {
      clearTimeout(timer);
    }
  }

  async function runPlayer({ payload, timeout }) {
    const player = takePlayer();
    try {
      await player.ready; // 起動の時間は制限時間に入れない
      return JSON.parse(await within(player.call("run_player", JSON.stringify(payload)), timeout) ?? '{"stopped":true}');
    } catch (error) {
      return { crashed: error.message };
    } finally {
      player.worker.terminate();
    }
  }

  let webWorker = null; // JavaScript は QuickJS の中で動き、毎回新しい Context を使うので、Worker は使い回す

  async function runWeb({ payload, timeout }) {
    webWorker ??= new PyWorker("web");
    const used = webWorker;
    const drop = () => { used.worker.terminate(); if (webWorker === used) webWorker = null; };
    try {
      await used.ready;
      const answer = await within(used.call("run_web", JSON.stringify(payload)), timeout);
      if (answer !== null) return JSON.parse(answer);
      drop();
      return { stopped: true };
    } catch (error) {
      drop();
      return { crashed: error.message };
    }
  }

  // C 言語。何をするかは host の中の runners/c/core.py が決め、コンパイルと実行は c_worker.js が wasm の中で行う。
  const cWorkers = {}; // 時間切れで止めるまで使い回す。プログラムのメモリは1回ごとに新しくなる

  async function askC(role, args, seconds) {
    const used = cWorkers[role] ??= new PyWorker(role, "c_worker.js");
    const drop = () => { used.worker.terminate(); if (cWorkers[role] === used) delete cWorkers[role]; };
    try {
      await used.ready;
      const answer = await within(used.call(role, args), seconds);
      if (answer === null) drop();
      return answer;
    } catch (error) {
      drop();
      throw error;
    }
  }

  async function doC({ op, limits, timeout, stdins, ...job }) {
    if (op === "tool") {
      return await askC("tool", { ...job, limits }, limits.time * job.steps.length) ?? { steps: [{ exit: null, trap: "time", text: "" }], files: {} };
    }
    const runs = [], end = performance.now() + Math.max(timeout, limits.total) * 1000;
    for (const stdin of stdins) {
      const seconds = Math.max(0.05, Math.min(timeout, (end - performance.now()) / 1000));
      runs.push(await askC("program", { wasm: job.wasm, stdin, limits }, seconds)
        ?? { exit: null, trap: "time", frames: [], stdout: "", stderr: "", report: null, leak: null, result: "", done: false });
    }
    return { runs };
  }

  let cTurn = Promise.resolve(); // host の中の作業は1度に1つ

  function runC(request) {
    const turn = cTurn.then(async () => {
      await sources;
      await host.ready;
      let step = JSON.parse(await host.call("c_start", request));
      try {
        while (step.job) step = JSON.parse(await host.call("c_next", JSON.stringify(await doC(step.job))));
      } catch (error) {
        console.warn(error);
        return host.call("c_failure");
      }
      return JSON.stringify(step.done);
    });
    cTurn = turn.catch(() => {});
    return turn;
  }

  // 書いたページを、ゲームの上に重ねた枠に出す。枠は別の出どころ（origin）として扱われ、ゲームの保存データには触れない。
  // 外への通信は CSP で止める。
  const PREVIEW_CSP = "default-src 'none'; script-src data:; style-src data: 'unsafe-inline'; img-src data:; form-action 'none'; base-uri 'none'";
  const TYPES = { html: "text/html", css: "text/css", js: "text/javascript", svg: "image/svg+xml" };

  // 切り離した枠の中では、ブラウザーが「#場所」へのリンクを止めてしまうので、代わりにその場所まで動かす
  function followHash(event) {
    const link = event.target.closest?.('a[href^="#"]');
    if (!link || event.defaultPrevented) return;
    event.preventDefault();
    const id = decodeURIComponent(link.getAttribute("href").slice(1));
    (document.getElementById(id) ?? (id === "" || id === "top" ? document.documentElement : null))?.scrollIntoView();
  }
  const HELPER = `<script src="data:text/javascript,${encodeURIComponent(`addEventListener("click",${followHash})`)}"></script>`;

  function previewPage(files) {
    const dataUrl = (name) => {
      const bytes = new TextEncoder().encode(name.endsWith(".css") ? linkCss(files[name]) : files[name]);
      return `data:${TYPES[name.split(".").pop()]};charset=utf-8;base64,${btoa(Array.from(bytes, (one) => String.fromCharCode(one)).join(""))}`;
    };
    const known = (name) => Object.hasOwn(files, name) && /\.(css|js|svg)$/.test(name);
    const linkCss = (text) => text.replace(/url\(\s*(["']?)([\w-]+\.svg)\1\s*\)/g, (all, _quote, name) => known(name) ? `url("${dataUrl(name)}")` : all);
    const page = files["index.html"].replace(/(\s(?:src|href)\s*=\s*)(["']?)(?:\.\/)?([\w-]+\.(?:css|js|svg))\2(?=[\s>\/])/gi,
      (all, before, _quote, name) => known(name) ? `${before}"${dataUrl(name)}"` : all);
    const meta = `<meta http-equiv="Content-Security-Policy" content="${PREVIEW_CSP}">`;
    const doctype = /^\s*<!doctype[^>]*>/i.exec(page)?.[0] ?? "";
    return doctype + meta + HELPER + page.slice(doctype.length);
  }

  let previewBox = null;

  // ゲーム（Godot）は、日本語入力のために 0.1 秒ごとに自分へ入力先を戻す。ページを見ている間は受け取れないようにする。
  let imeShown = false;

  function holdGame(hold) {
    const ime = document.querySelector(".ime");
    if (hold) imeShown = ime?.style.display === "block";
    for (const one of document.querySelectorAll("canvas, .ime")) one.inert = hold;
    if (!hold && imeShown) ime.style.display = "block";
  }

  function closePreview() {
    previewBox?.remove();
    previewBox = null;
    holdGame(false);
    document.querySelector("canvas")?.focus();
  }

  // ゲームの画面に入力先が残っていても、ページを見ている間のキーはゲームに渡さない
  window.addEventListener("keydown", (event) => {
    if (!previewBox) return;
    event.stopPropagation();
    if (event.key === "Escape") { event.preventDefault(); closePreview(); }
  }, true);

  function openPreview(files) {
    if (previewBox) closePreview();
    if (document.fullscreenElement) document.exitFullscreen().catch(() => {});  // ゲームだけの全画面のままだと、ページが後ろに隠れる
    holdGame(true);
    previewBox = document.createElement("div");
    previewBox.style.cssText = "position:fixed;inset:0;z-index:10;display:flex;flex-direction:column;background:#0b1220";
    const bar = document.createElement("div");
    bar.style.cssText = "display:flex;align-items:center;gap:16px;padding:8px 12px;color:#d7e6ee;font:14px sans-serif";
    const back = document.createElement("button");
    back.textContent = "← ゲームに戻る（Esc）";
    back.style.cssText = "padding:6px 14px;color:#05080f;background:#2de2e6;border:0;border-radius:4px;font:bold 14px sans-serif;cursor:pointer";
    back.onclick = closePreview;
    const note = document.createElement("span");
    note.textContent = "あなたの書いたページ";
    const frame = document.createElement("iframe");
    frame.title = "あなたの書いたページ";
    frame.sandbox = "allow-scripts allow-modals allow-forms";
    frame.style.cssText = "flex:1;border:0;background:#fff";
    const url = URL.createObjectURL(new Blob([previewPage(files)], { type: "text/html;charset=utf-8" }));
    frame.onload = () => URL.revokeObjectURL(url);
    frame.src = url;
    bar.append(back, note);
    previewBox.append(bar, frame);
    document.body.append(previewBox);
    back.focus();
  }

  // 盤面を1ゲーム動かす間、同じ Worker でプレイヤーのコードを1手ずつ動かす。
  class Session {
    constructor(options) { this.options = JSON.stringify(options); }
    async start() {
      await sources;
      await host.ready;
      const plan = JSON.parse(await host.call("session_plan", this.options));
      if (plan.failure) return plan.failure;
      if (this.closed) return null;
      this.player = takePlayer();
      try {
        await this.player.ready;
        await this.player.call("session_open");
      } catch (error) {
        return this.fail("init", -1, "crash", error.message);
      }
      this.tickTimeout = plan.tick_timeout;
      this.deadline = performance.now() + plan.session_timeout * 1000;
      return this.ask("init", -1, plan.init, plan.init_timeout);
    }
    tick(seq, state) { return this.ask("tick", seq, { op: "tick", seq, state }, this.tickTimeout); }
    async ask(op, seq, request, timeout) {
      const remaining = Math.max(0, (this.deadline - performance.now()) / 1000);
      let answer;
      try {
        answer = await within(this.player.call("session_send", JSON.stringify(request)), Math.min(timeout, remaining));
      } catch (error) {
        return this.fail(op, seq, "crash", error.message);
      }
      if (answer === null) return this.fail(op, seq, remaining <= timeout ? "session" : op, "");
      const result = JSON.parse(answer);
      if (!result.ok) this.close();
      return result;
    }
    async fail(op, seq, reason, detail) {
      this.close();
      return JSON.parse(await host.call("session_failure", this.options, op, seq, reason, detail));
    }
    close() {
      this.closed = true;
      this.player?.worker.terminate();
    }
  }

  async function runSim(index) {
    let step = JSON.parse(await host.call("sim_next", index, "null"));
    if (step.done) return;
    const session = new Session(step.open);
    try {
      let result = await session.start();
      while (!(step = JSON.parse(await host.call("sim_next", index, JSON.stringify(result)))).done) result = await session.tick(step.tick, step.state);
    } finally {
      session.close();
    }
  }

  async function run(request) {
    await sources;
    await host.ready;
    const plan = JSON.parse(await host.call("plan", request));
    const results = [];
    for (const one of plan.calls) {
      if ("sim" in one) await runSim(one.sim);
      else if (one.web) results.push(await runWeb(one));
      else results.push(await runPlayer(one));
    }
    return host.call("finish", request, JSON.stringify(results));
  }

  // 言語ごとの動かし方。まだないものは、学習者の間違いではないと分かる形で断る。
  const RUNNERS = ["python", "web"];
  function notReady(request) {
    const { runner = "python", op, seq = -1 } = request;
    if (RUNNERS.includes(runner)) return null;
    return { protocol: 1, ...(op ? { op, seq, elapsed_ms: 0 } : { exit_code: null }), ok: false, stdout: "", stderr: "", truncated: false,
      error: { kind: "environment", name: "LanguageNotReady", message: "この言語は、お使いの環境ではまだ動かせません。", file: null, line: null, column: null, traceback: [] } };
  }

  let current = null; // 動いている盤面。1度に1つだけ

  window.gcRunner = {
    preview(files) { openPreview(JSON.parse(files)); },
    previewPage,
    sessionStart(request, done) {
      this.sessionStop();
      const options = JSON.parse(request);
      const refused = notReady({ runner: options.runner, op: "init" });
      if (refused) return void setTimeout(() => done(JSON.stringify(refused)));
      const session = current = new Session(options);
      session.done = (result) => { if (session === current && result) done(JSON.stringify(result)); };
      session.start().catch((error) => session.fail("init", -1, "crash", String(error.message))).then(session.done);
    },
    sessionTick(seq, state) {
      const session = current;
      if (session) session.tick(seq, JSON.parse(state)).then(session.done);
    },
    sessionStop() {
      current?.close();
      current = null;
    },
    run(request, done) {
      const { runner } = JSON.parse(request);
      const refused = runner === "c" ? null : notReady({ runner });
      if (refused) return void setTimeout(() => done(JSON.stringify(refused)));
      (runner === "c" ? runC : run)(request).then(done, (error) => done(JSON.stringify({ protocol: 1, ok: false, stdout: "", stderr: "", truncated: false, exit_code: null,
        error: { kind: "crash", name: "RunnerCrash", message: String(error.message), file: null, line: null, column: null, traceback: [] } })));
    },
  };
})();
