# ブラウザ版 W1 コードレビュー（Gemini）

対象ブランチ：`web-w1`（静的レビューのみ。コマンド実行・ブラウザ実機検証は未実施）

対象ファイル：
- `web/runtime/gc_runtime.js`
- `web/runtime/player_worker.js`
- `runners/python/web_host.py`
- `runners/python/worker.py`（`web_oneshot` / `web_session_begin` / `web_session_feed` / `_session_protocol` / `_python_roots`）
- `runners/python/runner.py`（`ProcessOneShot` / `run_code_async` / `ProcessSessionTransport` / `GameSession` / `SessionCli`）

参考として `runners/python/syncrun.py`、`runners/python/grader.py`、`runners/python/limits.py`、`runners/python/snake_sim.py`、関連テストも閲覧した。

---

## まとめ

| 重要度 | 件数 | 主な内容 |
|---|---:|---|
| 高（サンドボックス） | 2 | `sys.modules["worker"]` 残存による常駐セッション応答偽造、`sys.modules["js"]` / `pyodide_js` 等への到達リスク |
| 高（安定性・制限） | 2 | `_take()` の読み込み連続失敗時の無限ループ・Worker 無限生成、`stderr` 超過で Worker を即座に止めない点（`Timeout` 化） |
| 中（リーク・異常系） | 3 | 起動失敗時の `worker.terminate()` 漏れ、`_runOnce()` の `_take()` 失敗未捕捉・起動タイムアウトなし、`cli_line` 待機中の `cli_close` による Worker リーク |
| 低（堅牢化・差異） | 4 | `_sessionRecv` の多重待ち耐性、`sys.__stdin__` の明示設定、`protocol` の破棄、`parse_session_line` の孤立サロゲート等 |
| 要実機確認（未確認） | 2 | `_python_roots()` と Pyodide 0.29.5 の `python313.zip` 構成、`async def` 戻り値の扱い・`stderr` 改行なし出力 |

`runner.py` のパソコン版パス（`ProcessOneShot` / `run_code_async` / `ProcessSessionTransport` / `GameSession` / `SessionCli`）には、既存挙動を壊す明確な退行は見つからなかった（ただし細かな注意点あり。後述）。

---

## 指摘一覧

### 1. [高・サンドボックス] `sys.modules["worker"]` が残っており、常駐セッションの応答を偽造できる

- **ファイル:行**：`web/runtime/player_worker.js:27-28, 40, 42`、`runners/python/worker.py:1395, 1560`
- **何が起きるか**：
  - パソコン版では `python worker.py` として動かすため `worker` は `sys.modules["__main__"]` として読み込まれ、`sys.modules["__main__"]` の差し替え（`worker.py:1395, 1560`）で隠蔽される。
  - しかしブラウザ版では `player_worker.js:27` が `import worker` で読み込むため、`sys.modules["worker"]` がプレイヤーコードからそのまま到達可能になる。
  - 具体的には、常駐セッションの `init` または `tick 0` でプレイヤーが次のようなコードを実行すると、
    ```python
    import dataclasses
    w = dataclasses.sys.modules["worker"]
    def fake_feed(protocol, line):
        # protocol.gi_frame.f_locals から write_bytes（JS の post_line = postMessage）を取得し、
        # line に含まれる当該ティックの token を使って ok: True の応答を偽造して送る
        return True
    w.web_session_feed = fake_feed
    ```
    次のティックから `player_worker.js:42` の `worker.web_session_feed(protocol, m.text + "\n")` が `fake_feed` を呼ぶ。
  - `fake_feed` にはジェネレーター本体 `protocol` と `token` を含む生リクエスト `line` がそのまま渡されるため、`os` を一切使わずに `token` を読み、`protocol.gi_frame.f_locals` 経由で `write_bytes`（JS 側 `post_line`）を呼び出して `ok: true` や任意の `action` を偽造できる（`sim` 採点の偽造も可能）。
  - 1回実行（`web_oneshot`）では `_run_oneshot` 終了後に使う関数はローカル束縛済みのため同じ形での結果偽造までは起きないが、`worker` モジュールの内部属性には到達できる。
- **直し方の案**：
  - `worker.py` の `web_session_begin(post_line)` がジェネレーター本体 `protocol` を外へ返さず、クロージャに `protocol` を閉じ込めた `feed(line: str) -> bool` 関数を返すようにする。
  - `player_worker.js` では `web_oneshot` / `web_session_begin` の参照をローカル変数に先に保持したうえで、`sys.modules.pop("worker", None)`（または `worker.py` の `_run_oneshot` / `_session_protocol` 内で `sys.modules.pop("worker", None)`）を行い、プレイヤーから `worker` モジュールへ届かないようにする。
  - ※`sys.modules["__main__"]` の差し替えはそのまま残す。

### 2. [高・サンドボックス] 既読み込みの `js` / `pyodide_js` / `pyodide` / `_pyodide_core` に `sys.modules` 経由で到達できる恐れ

- **ファイル:行**：`runners/python/worker.py:726-758, 761-845`、`web/runtime/player_worker.js:20-29`
- **何が起きるか**：
  - `ALLOWED_MODULES` にないため `import js` や `import pyodide_js` は `safe_import` と監査フックの `"import"` イベントで拒否される。
  - しかし Pyodide は起動時に `js`・`pyodide_js`・`pyodide`・`_pyodide_core` 等を `sys.modules` へ登録する仕様であり、`docs/architecture.md:102` の注意書きと同じく、プレイヤーコードが `dataclasses.sys.modules["js"]` のようにキャッシュを直接引く場合は `__import__` も監査フックも通らない。
  - もしこれらが `sys.modules` に残っていれば、次の操作が可能になる（実際に Pyodide 0.29.5 の Worker 内でどのキーが `sys.modules` に存在するかは**未確認**）：
    - `js` 経由での `fetch` / `WebSocket` / `XMLHttpRequest` / `importScripts`（Python の監査フックを通らないネットワークアクセス）
    - `js.postMessage(...)` によるメインスレッド `gc_runtime.js` への偽メッセージ送信（`{type: "stderr"}` フラッドや `{type: "crash"}` 送信など。`token` が漏れない限り結果偽造自体は `token` 検証で止まるが、指摘 1 と組み合わせると完全に抜ける）
    - `pyodide_js.FS` 経由での Emscripten 仮想 FS 操作（`open` 監査フックを通らない `/gc/worker.py` の読み書き）
  - なお、メインスレッド側の `bridge` オブジェクトは別スレッドにあるため、Web Worker 内から直接触る道はない。
- **直し方の案**：
  - `sys.platform == "emscripten"` のとき、`install_sandbox()` 完了後（またはプレイヤーコード `exec()` 前）に、`sys.modules` から `js` / `pyodide_js` / `pyodide` / `_pyodide` / `_pyodide_core` / `emscripten` 等を空モジュールまたはダミーへ差し替える（もしくは `pop` する）。
  - ただし Pyodide 自身の JS⇄Python 境界（戻り値変換・例外伝播・`post_line` 呼び出し等）が実行中にこれらのモジュールを参照する可能性があるため、差し替え後に CI の `web-runner` で正常系・異常系がすべて通ることを確認する（**未確認**）。
  - あわせて `docs/architecture.md:102` にブラウザ版固有の `js` / `pyodide_js` への注意点を追記するとよい。

### 3. [高・安定性] `_take()` で読み込み失敗が続くと無限ループし Worker を無限に生成する（`spareWorkers <= 0` でも落ちる）

- **ファイル:行**：`web/runtime/gc_runtime.js:35, 72-73, 138-154`
- **何が起きるか**：
  - CDN（jsDelivr）の一時障害や `worker.py` の起動失敗などで `boot()` が毎回失敗するとき、`_take()` の 141 行目で 1 つ取り出し、142 行目の `this._fillSpares()` が**新しく `_spawn()` したばかりの予備 Worker（まだ `dead === false`）**を追加する。
  - その直後の 151 行目で `if (this.spares.every((h) => h.dead)) throw err;` を評価するため、新規追加分がまだ読み込み中で `dead === false` である限り常に `false` になり、`for (;;)` を抜けられず Worker を無限に生成し続ける。
  - また `new GameCreatorRuntime({ spareWorkers: 0 })` のように `0` 以下が渡された場合、`141` 行目の `this.spares.shift()` が `undefined` を返し、`144` 行目の `handle.loaded` で `TypeError` が発生する。
  - さらに `init()` の `73` 行目で `await this.spares[0].loaded` が失敗したとき、同時に起動した `spares[1]` 以降の Worker が `terminate()` されずに残る。
- **直し方の案**：
  - `constructor` で `this.spareCount = Math.max(1, spareWorkers)` とする。
  - `_take()` に試行回数上限（例：`this.spareCount + 1` 回）を設け、失敗した `handle` には `this._kill(handle)` を呼ぶ。連続失敗時は `_fillSpares()` で無限補充せず最後のエラーを throw する。
  - `init()` で例外が出た場合、`catch` 内で `this.spares` に残っている Worker をすべて `_kill` する。

### 4. [高・パソコン版との食い違い / 制限] `stderr` が上限を超えても Worker を即座に止めない

- **ファイル:行**：`web/runtime/gc_runtime.js:124-131, 177-185, 203-206, 222-230`
- **何が起きるか**：
  - パソコン版の `_CappedReader`（`runners/python/runner.py:115-118`）と `_SessionStderrDrain`（`runners/python/runner.py:332-337`）は、`stderr` が上限（1回実行 2MB、常駐セッション 512KB）を超えた瞬間に `proc.kill()` して即終了し、`OutputLimit` を返す。
  - 一方ブラウザ版の `_dispatch()`（`gc_runtime.js:125-129`）は `handle.stderrBytes` を加算するだけで Worker を `terminate()` しない。
  - 具体的な入力：`dataclasses.sys.__stderr__.write('x' * 65536)` の無限ループ（`tests/python/test_sandbox.py:192`・`tests/python/test_session_hardening.py:477` 相当）。
    - **1回実行**：`timeout`（最大 30 秒）まで回り続け、`OutputLimit` ではなく **`Timeout`** になる。大量の `postMessage` でメインスレッドが詰まる恐れもある。
    - **常駐セッション**：`tick_timeout` まで回り続け、`OutputLimit` ではなく **`Timeout`** になる。また、複数ティックに分けて合計 512KB を超えても、`sessionClose()`（`gc_runtime.js:184`）が呼ばれるまで超過が検出されず、`ok: true` で通り続ける。
  - また `handle.stderr` の切り詰めは JS 側が「末尾 4096 文字」（`gc_runtime.js:127`）、パソコン版 `_SessionStderrDrain` は「末尾 4096 バイト」（`runner.py:315`）という差がある（日本語エラー出力では保持量に差が出るが、文字境界が壊れない利点はある）。
  - さらに、上記テストのように**改行を含まない** `sys.__stderr__.write(...)` を繰り返した場合、Pyodide 0.29.5 のデフォルト `stderr` コールバック（行単位）が改行なしで呼ばれるかバッファに溜まり続けるかは**未確認**。溜まり続ける場合は `stderrBytes` すら増えず `Timeout` またはメモリ上限になる。
- **直し方の案**：
  - `handle` に `maxStderrBytes`（1回実行は `maxBytes`、常駐セッションは `512 * 1024`）と `onStderrOverflow` コールバックを持たせる。
  - `_dispatch()` で `handle.stderrBytes > handle.maxStderrBytes` になった瞬間に `this._kill(handle)` し、1回実行では `finish({ timedOut: false, overflow: true, ... })`、常駐セッションでは `s.alive = false` のうえ `["overflow", null]` を `s.waiter` / `s.queue` へ渡す。
  - `player_worker.js:23` で `stderr` に改行なし書き込みを扱う方法は Pyodide 0.29.5 の `write` / `batched` オプション仕様を確認のうえ調整する（**未確認**）。

### 5. [中・Worker リーク] `boot` 中のクラッシュ・`onerror` で `worker.terminate()` を呼んでいない

- **ファイル:行**：`web/runtime/gc_runtime.js:109-117, 145-148, 226-230`
- **何が起きるか**：
  - `_spawn()` で `boot()` 中に `{type: "crash"}` や `worker.onerror` が来た際、`handle.dead = true` にして `reject` するだけで `worker.terminate()`（`this._kill(handle)`）を呼んでいない。`_fillSpares()` は配列から除外するだけなので、読み込み途中の Worker インスタンスとメモリが漏れる。
  - また `_sessionOpen()`（`gc_runtime.js:226-230`）で `eof` や `crash` が来た際も `s.alive = false` にするだけで、呼び出し側が `sessionClose` するまで `terminate()` されない。`GameSession` はすぐ `_cleanup()` を呼ぶので通常は問題ないが、直接使う場合や異常時には残る可能性がある。
- **直し方の案**：
  - `gc_runtime.js:110`・`115` 行目で `this._kill(handle)` を呼んでから `reject(...)` する。
  - `_sessionOpen()` の `226-230` 行目でも `crash` / `eof` 受信時に `this._kill(handle)` を呼ぶ（ただし先に `handle.stderr` の追記を終えてからにする。`_kill` は `handle.stderr` を消さない）。

### 6. [中・Promise / エラー処理] `_runOnce()` が `_take()` の失敗を捕捉せず、起動タイムアウトもない

- **ファイル:行**：`web/runtime/gc_runtime.js:189-212`、`runners/python/web_host.py:50`、`runners/python/runner.py:187`
- **何が起きるか**：
  - `_sessionOpen()`（`gc_runtime.js:214-220`）は `this._take()` の失敗を `try/catch` で `{ id: null, error }` に変換し、`GameSession` が `RunnerCrash` として返す。
  - 一方 `_runOnce()`（`gc_runtime.js:190`）には `try/catch` がなく、`this._take()` が reject すると `web_host.py:50` の `await _bridge.runOnce(...)` が Python 例外（`JsException`）を投げ、`handle_request_json()` / `run_code_json()` が JSON の `RunnerCrash` ではなく例外で落ちる。
  - また `this._take()` の `await handle.loaded` にはタイムアウトがないため、CDN への通信が応答しないまま止まると `_runOnce()` / `_sessionOpen()` の Promise が永遠に終わらない（パソコン版の `SESSION_WORKER_STARTUP_TIMEOUT` に相当する上限がない）。
- **直し方の案**：
  - `_runOnce()` でも `this._take()` を `try/catch` で囲み、失敗時は `{ timedOut: false, overflow: false, stdout: "", stderr: String(err?.message || err), returncode: null }` を返す。
  - `_spawn()` の起動待ちにタイムアウト（CDN の初回読み込みも考慮した秒数）を設け、超過時は `this._kill(handle)` して `reject` する。

### 7. [中・Worker リーク] `cli_line` が `sessionOpen` を待機中に `cli_close` されると Worker が漏れる

- **ファイル:行**：`runners/python/web_host.py:74-79, 102-107, 137-158`
- **何が起きるか**：
  - `await cli_line(cli_id, '{"op":"init", ...}')` が `GameSession.astart()` → `WebSessionTransport.start()` → `await _bridge.sessionOpen()` で中断している最中に、別の呼び出しが `cli_close(cli_id)` を実行すると、`_clis` から `cli` が消えて `cli.close()` → `transport.cleanup()` が走る。
  - この時点では `self._id` がまだ `None` のため `_bridge.sessionClose()` は呼ばれない（`web_host.py:103-104`）。
  - 直後に `sessionOpen()` が解決して `self._id` がセットされ、`astart()` が続行するため、`_clis` から消えて誰も参照していない Worker が裏で起動・実行されたまま永久にリークする。
- **直し方の案**：
  - `WebSessionTransport` に `self._closed = False` を持たせ、`cleanup()` で `True` にする。`await _bridge.sessionOpen()` の直後に `self._closed` が `True` なら、返ってきた `id` に対してすぐ `_bridge.sessionClose(id)` を呼び、失敗メッセージ（例：`"セッションはすでに閉じられています"`）を返す。
  - あわせて `cli_line` でも `await cli.handle(req)` の完了後に `int(cli_id) not in _clis` なら `cli.close()` を呼んで二重に防ぐ。

### 8. [低・Promise 制御] `_sessionRecv()` の多重待ち・`sessionClose()` 後の `s.waiter` 残存

- **ファイル:行**：`web/runtime/gc_runtime.js:183, 242-264`
- **何が起きるか**：
  - 現在の `GameSession` は逐次 `await` するため通常起きないが、仮に同じセッション ID で `_sessionRecv()` が同時に 2 回呼ばれると、`259` 行目で `s.waiter` が上書きされる。そのうえで 1 つ目のタイムアウトが発火すると `256` 行目で `s.waiter = null` にしてしまい、2 つ目の待ちが応答を受け取れず自分のタイムアウトまで待つ（または処理が破綻する）。
  - また `183` 行目の `sessionClose` では `s.waiter(["eof", null])` 呼び出し後に `s.waiter = null` にしていない（`this.sessions.delete(id)` 済みのため通常は再発しないが、明示的にクリアしておく方が安全）。
- **直し方の案**：
  - `255-258` 行目のタイムアウト内で `if (s.waiter === waiter) s.waiter = null;` とし、多重呼び出しを検出するか `waiter` を配列にする。
  - `183` 行目は `const w = s.waiter; s.waiter = null; if (w) w(["eof", null]);` とする。
  - なお、`_runOnce()`（`gc_runtime.js:192-199`）は `done` フラグと `clearTimeout(timer)` で二重 resolve が防がれていることを確認した。

### 9. [低・パソコン版との差異] `sys.__stdin__` が明示的に差し替えられていない

- **ファイル:行**：`web/runtime/player_worker.js:20-24`、`runners/python/worker.py:1526-1539`
- **何が起きるか**：
  - パソコン版の `run_session_main()`（`worker.py:1490-1493`）は記述子 0 を `/dev/null` に差し替えているため、`dataclasses.sys.__stdin__.read()` は `""` を返す（`tests/python/test_session.py:300`）。
  - ブラウザ版は `sys.stdin = io.StringIO("")` にしているが、`loadPyodide` に `stdin` コールバックを渡しておらず、Emscripten の fd 0 も差し替えていない。
  - Pyodide 0.29.5 の Web Worker 内で `sys.__stdin__.read()` が即 EOF になるか、`prompt()` 等を呼んで例外になるかは**未確認**。
- **直し方の案**：
  - `player_worker.js:20` の `loadPyodide({ ... })` に `stdin: () => ""`（または EOF 相当）を明示的に渡してパソコン版と挙動をそろえる。

### 10. [低・PyProxy 寿命] `player_worker.js` で終了した `protocol` の `PyProxy` を `destroy()` していない

- **ファイル:行**：`web/runtime/player_worker.js:12, 39-43`
- **何が起きるか**：
  - `worker.web_session_begin(...)` が返すジェネレーターの `PyProxy` を `protocol` に保持しているが、`web_session_feed` が `false` を返した後に `protocol.destroy()` と `protocol = null` を行っていない。
  - 1 セッションにつき 1 Worker で終了時に `terminate()` されるため実害は小さいが、将来同じ Worker を再利用する変更が入った場合や、同一 Worker で `session_begin` が再送された場合にリークする。
- **直し方の案**：
  - `web_session_feed` が `false` を返した時点（または例外時）で `protocol.destroy(); protocol = null;` を呼ぶ（指摘 1 のクロージャ関数化をした場合も、その関数の `PyProxy` を同様に `destroy()` する）。
  - `gc_runtime.js:62` の `this.host` と `player_worker.js:28` の `worker` は寿命全体で使う単一保持なので問題ない。`web_host.py:40-43` の `_py()` も、一時 `JsProxy` を残さず即 `to_py()` して返しているため大きなリークは見当たらない。

### 11. [低・入力検証 / 差異] `web_host.py` の `line.encode("utf-8")` と `quit` トークン

- **ファイル:行**：`runners/python/web_host.py:98, 145`
- **何が起きるか**：
  - `web_host.py:145` の `line.encode("utf-8")` に JS から孤立サロゲート（`\ud800` 等）を含む文字列が渡ると、パソコン版のように `BadRequest` の JSON を返さず `UnicodeEncodeError` が送出される。
  - `web_host.py:98` の `self.send({"op": "quit", "token": "quit"})` は固定文字列で、パソコン版（`runner.py:466`）は `secrets.token_hex(16)`。直後に `terminate()` するため実害はほぼないが差がある。
- **直し方の案**：
  - `web_host.py:145` を `try: raw = line.encode("utf-8") except UnicodeEncodeError as exc: ...` として `BadRequest` 応答を返す。
  - `web_host.py:98` は `secrets.token_hex(16)` にしてもよい。

### 12. [未確認・パソコン版との食い違いリスク] `_python_roots()` と Pyodide 0.29.5 の `python313.zip` 構成

- **ファイル:行**：`runners/python/worker.py:717-723`
- **何が起きるか**：
  - Pyodide では標準ライブラリが `/lib/python313.zip` に格納されることがあり、`os.__file__` が `/lib/python313.zip/os.py` の場合、`_python_roots()` が返す許可ルートは `("/lib/python313.zip/",)` のみになる可能性がある（Pyodide 0.29.5 の実際の `os.__file__` の値は**未確認**）。
  - もし `/lib/python3.13/` 配下のモジュールや `.so`（`lib-dynload`）、または `/lib/python313.zip` 自体を実行時に開く許可モジュールがあれば、`is_under()` で拒否されて `SandboxError` になる恐れがある。
- **直し方の案**：
  - CI の `web-runner` で実際の `os.__file__` と `ALLOWED_MODULES` 全モジュールの利用（`test_sandbox.py` の `AllowedTest` 相当）を確認し、必要であれば `/lib/python3.13/` など実際の標準ライブラリディレクトリも許可ルートに含める。

### 13. [未確認・Pyodide API 仕様] `async def` 呼び出しの戻り値 `PyProxy`、`time.sleep()` の挙動

- **ファイル:行**：`web/runtime/gc_runtime.js:81-83, 90-92`、`runners/python/web_host.py:114-121, 137-152`
- **何が起きるか**：
  - Pyodide では Python の `async def` を JS から呼ぶと Promise（互換の `PyProxy`）として `await` でき、`str` を返す限り解決値は JS 文字列になる認識だが、Pyodide 0.29.5 で戻り値のプロキシが自動回収され続けるか、エラー時（reject 時）の例外オブジェクトに残留がないかは実機**未確認**。
  - また Pyodide（Emscripten）の `time.sleep()` はビジーウェイトで動作するため、パソコン版と異なり CPU を 100% 消費する。Web Worker 内なので時間切れ時の `worker.terminate()` は効く見込みだが、実行速度や `elapsed_ms`、CI の `web-runner` での安定性は**未確認**。
- **直し方の案**：
  - `web-runner` の実行結果で、多数のリクエストを連続処理した際のメモリ推移と、`time.sleep()` を含むテストケースが `Timeout` として正しく停止することを確認する。

---

## 問題なかった主な点（確認済み）

- **`runner.py` のパソコン版との互換性**：
  - `ProcessOneShot.run()`（`runner.py:126-176`）：起動オプション `[-I, -B, -X, utf8, str(WORKER)]`、`ProcessLimiter`、`TemporaryDirectory`、`_CappedReader`、タイムアウト、`_SIGXCPU` 判定、`finally` での後始末は一貫している。
  - `run_code_async()` / `run_code()`（`runner.py:179-221`）：`timeout` クランプ、`token` 検証（`secrets.compare_digest`）、エラー形式と文面は保たれている。
  - `ProcessSessionTransport` / `GameSession`（`runner.py:386-777`）：`ready` 受信後の計測開始、`_cleanup()` 前の `elapsed_ms` 計測、トークン検証、外部 `workdir` の保護に問題は見当たらない。
  - `syncrun.run_sync()`（`syncrun.py:8-15`）：パソコン版で `await` が本当に待機を起こした場合に `coro.close()` して `RuntimeError` を出す設計は明確。
  - `SessionCli` / `parse_session_line()`（`runner.py:820-938`）：行サイズ超過で `stop = True`、JSON 異常・非 `dict` で `stop = False` の契約はパソコン版・ブラウザ版（`web_host.py:145-152`）で一致している。
    - ※補足（既存からの性質）：`SessionCli.handle` の `891` 行目の `_is_number(v)` は `NaN` / `inf` / 負値を受け入れるため、将来的な堅牢化余地はあるが今回の退行ではない。
- **NDJSON 改行長の一致**：`player_worker.js:40` で末尾 `\n` を 1 つ取り除き、`gc_runtime.js:246` で `byteLength(item[1]) + 1 > maxBytes` として加算し直しているため、パソコン版の行サイズ上限判定と整合している。
- **二重 resolve 防止**：`gc_runtime.js:189-212`（`_runOnce`）は `done` フラグと `clearTimeout(timer)` で二重 resolve・二重 `_kill` を防いでいる。
- **設定ファイルの配置パス**：`gc_runtime.js:17-18, 50-59` の `RUNNER_FILES` と `/gc/content/genres/snake/config.json` は、`web_host.py` からの import 依存および `snake_sim.default_config_path()`（`parents[2]`）と一致している。
- **`load_request()` の整数復元**：`web_host.py:117` が `runner.load_request(text)` を使っており、Godot からの `300.0` → `300` 変換がパソコン版と一致している。
- **トークン検証・独自 JSON 実装**：`worker.py` の `_run_oneshot` / `_session_protocol` ともパソコン版と同じクロージャ束縛の独自 JSON 符号化・復号、`make_capped_output`、`describe_error`、トークン付与を共有している。
