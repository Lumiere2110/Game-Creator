# Game Creator アーキテクチャ

この文書は承認済みの設計（2026-12-14）を記録する。変更するときは理由と日付を書き足す。

## 1. 全体構成

```
┌──────────────────────────────────────────────┐
│ ① クライアント（Godot 4 / GDScript）  client/ │
│   UI・コードエディタ・ゲーム画面・学習進捗    │
└───────────────┬──────────────────────────────┘
                │ JSON（標準入出力）
┌───────────────▼──────────────────────────────┐
│ ② 実行ランナー（別プロセス）  runners/        │
│   コード実行・制限・エラーの構造化・採点      │
└───────────────┬──────────────────────────────┘
                │ 読み込み
┌───────────────▼──────────────────────────────┐
│ ③ 教材データ  content/                        │
│   カリキュラム・課題・正解コード・テスト・    │
│   エラー解説・クイズ                          │
└──────────────────────────────────────────────┘
```

- プレイヤーのコードは必ずゲーム本体とは別のプロセスで動かす。無限ループやクラッシュでゲームが止まらないようにする。
- 教材はすべてデータ（JSON と .py などのファイル）で持ち、GDScript に教材の中身を書かない。言語・ジャンル・課題・エラー解説はフォルダを足すだけで追加できるようにする。

## 2. フォルダ構成

| パス | 内容 |
|---|---|
| `client/` | Godot プロジェクト（`project.godot` はここ） |
| `client/scenes/` | 画面（タイトル、言語/ジャンル選択、学習画面、ゲーム画面） |
| `client/scripts/` | 画面に依存しない処理（教材の読み込み、ランナーとの通信） |
| `client/theme/` | SF・近未来 UI テーマとシェーダー |
| `client/tests/` | Godot 側のテスト（ヘッドレスで実行） |
| `runners/python/` | Python ランナー |
| `content/` | 教材データ。`catalog.json` が入口 |
| `content/languages/<言語>/editor.json` | 言語ごとのエディタ設定（キーワード・組み込み関数・モジュール・インデント・最初のコード） |
| `content/genres/<ジャンル>/` | ジャンルごとのゲーム設定（`config.json`）、テンプレート（`templates/<言語>/`）、自由開発モードのお題（`challenges.json`）と見本（`challenge_samples/<言語>/`） |
| `content/curriculum/` | コースとレッスン（4.5 節） |
| `tools/validate/` | 教材の検証ツール |
| `tests/python/` | ランナーと教材のテスト |

教材フォルダはクライアントの外にあるため、Godot は次の順で `content/` を探す。
1. `client/` の1つ上（開発中）
2. 実行ファイルと同じフォルダ（書き出したゲーム）

## 3. 実行ランナー（Python）

通信方式：クライアントは `runner.py` を起動し、JSON の依頼を1つ渡して、JSON の結果を1つ受け取る。渡し方は2通り。
- 標準入出力（テストや手での確認用）
- ファイル：`runner.py --request-file 依頼.json --response-file 結果.json`。Godot はこちらを使う（Windows では標準出力の文字コードが環境によって違い、日本語が化けるおそれがあるため。2026-12-14 段階2で追加）

```json
// 依頼（stdin は input() が上から1行ずつ読む文字。省略できる）
{"protocol": 1, "code": "print('hi')", "stdin": "", "timeout": 5}
// 結果
{"protocol": 1, "ok": true, "stdout": "hi\n", "error": null}
```

エラーのときの `error`：

| キー | 内容 |
|---|---|
| `kind` | `syntax`（実行前のエラー）/ `runtime`（実行中のエラー）/ `limit`（制限超過）/ `crash`（ランナーの異常） |
| `name` | エラー名（`NameError` など。制限超過なら `Timeout` など） |
| `message` | Python のメッセージ |
| `file` | プレイヤーのファイル名（現在は `main.py` 固定） |
| `line` / `column` | 発生位置（分からなければ `null`） |
| `traceback` | プレイヤーのファイル内の呼び出し履歴 |

`runner.py` はさらに `worker.py` を別プロセスで起動してコードを実行する（二重構造）。外側の `runner.py` が時間やメモリの制限を受け持ち、内側の `worker.py` が実行とエラーの解析を受け持つ。

`kind` には上の4つに加えて `sandbox`（ゲームの制限で禁止された操作。名前は `SandboxError`）がある。これは Python 自体のエラーではないので、エラー学習では Python のエラーと分けて説明する。

### 制限（段階1で実装済み）

| 制限 | 既定値 | 受け持ち | 仕組み |
|---|---|---|---|
| 時間 | 5秒（最大30秒） | runner.py | ウォールクロックのタイムアウトで強制終了 |
| CPU 時間 | 時間と同じ | limits.py | Windows：Job Object、Linux：`RLIMIT_CPU` |
| メモリ | 256MB | limits.py | Windows：Job Object のプロセスメモリ上限、Linux：`RLIMIT_AS`。超えると `MemoryLimit` |
| 子プロセス | 禁止 | limits.py + worker.py | Windows：Job Object の同時プロセス数 1。全 OS：監査フック |
| 出力量 | 画面には10万文字まで。print などで100万文字を超えたらその行で停止、受信は2MBまで | worker.py / runner.py | どちらも `OutputLimit`（2026-12-15：終わらない print のループがメモリを使い切って `RunnerCrash` になっていたのを直した。2026-12-25：出力バッファの状態をクロージャに閉じ込めて属性書き換えを防ぎ、関数採点の `stderr` と `truncated` も同じ制限下にした） |
| ファイル | 禁止 | worker.py | 監査フック。Python 本体フォルダの読み取りだけ許可（標準ライブラリの読み込みに必要） |
| ネットワーク | 禁止 | worker.py | 監査フック（`socket.*` など）と import の許可リスト |
| import | 許可リスト | worker.py | `ALLOWED_MODULES`（math, random, collections など、外の世界に触れないもの）。2026-12-25：`__import__` ラッパーと監査フックの両方で検査し、`sys.modules` 済みの `os` / `sys` や相対インポートも拒否する |
| 作業フォルダ | 実行ごとに空の一時フォルダ | runner.py | |

worker.py は標準出力（記述子1）を捨て先につなぎ替え、結果の JSON は別に確保した出口から書く。プレイヤーのコードが `sys.__stdout__` に直接書いても結果は壊れない。さらに 2026-12-25 の見直しで、次を追加した（段階4のレビュー指摘1・2への対応）：
- 監査フックが参照する定数・関数・例外クラスをすべてクロージャに束縛し、`exec()` 前に `sys.modules["__main__"]` をプレイヤー用の空モジュールに差し替えて、`worker.py` の書き換えによるフック無力化を防ぐ。
- `sys._getframe`・`sys._current_frames`・`sys.settrace`・`sys.setprofile`・`sys.monitoring.*`・`sys.addaudithook` を監査フックで禁止する（`sys._getframe` は `collections.namedtuple`・`typing`・`enum`・`dataclasses` のフォールバックを壊さないよう `ValueError` 派生例外で拒否し、未捕捉時は `SandboxError` にする）。
- `runner.py` から実行ごとにランダムなトークンを渡し、`worker.py` が結果に付けて返すことで、`os.write` と `os._exit` による結果・採点 JSON の偽造を防ぐ。
- さらに段階5のレビュー対応（2026-12-25）として、1回実行・常駐の両方で次を追加した：
  - `worker.py` のプロトコル通信用 JSON 符号化・復号を標準 `json` モジュールに依存しないクロージャ束縛の独自反復実装に置き換え、許可モジュール `json` の `JSONEncoder.iterencode` / `JSONDecoder.raw_decode` 書き換えによるトークン窃取・応答偽造・制限回避を防ぐ（理由：`json` は `ALLOWED_MODULES` に含まれるため通常コードからメソッドを差し替えられるため）。
  - `stdout` / `stderr` の切り替えに `contextlib._RedirectStream` を使わず、ローカル束縛した `sys` への直接代入＋`try ... finally` に変更し、前ティックでの `_RedirectStream` 書き換えによる出力量制限回避を防ぐ。
  - `describe_error()`・`safe_repr()`・`safe_exit_code()` で例外整形時の `__str__` / `__repr__` 呼び出しを `try ... except BaseException` と一時的な出力シンクで保護し、最大長（エラー本文 4,000 文字など）で切り詰めることで、壊れた `__str__` や長大メッセージによる `worker.py` の異常終了・パイプ上限超過を防ぐ。あわせて `__import__` ラッパーと監査フックで `str` / `int` サブクラスを基底型へ正規化し、メソッド上書きによる検査迂回を防ぐ。

テストは `tests/python/test_sandbox.py` と `tests/python/test_session_hardening.py`。「禁止したいことが止まる」ことと「学習に必要なことは止まらない」こと、および独自 JSON 実装の標準 `json` との一致を確かめる。

**注意（監査フックの限界・2026-12-25 追記）：** audit hook は完全なセキュリティ境界ではない。Python の同一プロセス内で `exec()` する構造上、許可モジュールが内部で保持している属性（例：`random._os`、`dataclasses.sys`、`collections._sys`、`dataclasses.inspect` など）や関数の `__globals__`、クラス階層（`__subclasses__()`）をたどって読み込み済みの `os` や `sys` オブジェクトへ到達すること自体は完全には防げない（これらを削除すると許可モジュール自体の機能が壊れるため）。そのため、Python 3.13 に監査イベントが存在しない操作（`os.stat`・`os.path.exists`・`os.path.getsize`・`os.readlink` によるホスト上のファイル存在確認やメタデータ取得、`os._exit` による強制終了など）は、通常の `import os` では防げるものの、許可モジュールの内部属性をたどる意図的な迂回までは完全には防げない。ただし、監査イベントがある危険な操作（ファイル読み書き・フォルダ一覧・コマンド実行・ネットワーク・フレーム取得など）は迂回経路から呼んでも監査フックと OS 制限（Job Object / `setrlimit`）で止まり、`os.write` + `os._exit` による結果・採点偽造もトークン検証で防ぐ。「学習者が自分の PC で自分のコードを動かす」前提なら十分だが、他人のコードを動かす機能を入れる場合は、より強い隔離（WebAssembly など）に切り替える。そのためランナーは差し替えられる設計にする。

プレイヤーの PC に Python が入っていなくても動くよう、書き出したゲームには Windows の embeddable Python を同梱する（段階8）。

### input()（段階2で実装済み）

依頼の `stdin` を worker の `sys.stdin` にする。標準入力が端末でないとき、組み込みの `input()` はプロンプトを `sys.stdout` に書いて `sys.stdin.readline()` で1行読むので、`input()` そのものは Python 本来の動きのまま（入力が尽きたら `EOFError: EOF when reading a line`）。
読んだ行は出力にも書き出す（`EchoInput`）。端末で動かしたときに打った文字が画面に残るのと同じ見え方にするため。改行は `\r\n` を `\n` にそろえる。入力は10万文字まで（超えたら `InputLimit`）。

## 4. コードエディタ（段階2で実装済み）

`client/scenes/editor_screen.gd`（`EditorScreen`）。Godot の `CodeEdit` を使う。

| 機能 | 仕組み |
|---|---|
| シンタックスハイライト | `CodeHighlighter`。キーワード・組み込み関数・文字列・コメント・数字を色分け。言葉は editor.json から読む |
| コード補完 | 2文字打つと候補を出す（Ctrl+Space でいつでも）。候補はキーワード → 組み込み関数 → import できるモジュール → コードの中の名前。文字列やコメントの中では出さない |
| インデント補助 | `:` の後で改行すると自動で字下げ。Tab は空白4つ。括弧と引用符は自動で閉じる |
| 実行 | 「実行」ボタン・F5・Ctrl+Enter。実行前に自動保存し、ランナーは別スレッドで呼ぶので実行中も画面は止まらない |
| 入力 | 右上の欄。`input()` が上から1行ずつ読む |
| 実行結果 | 標準出力と標準エラーをまとめて表示 |
| エラー表示 | 種類・エラー名・ファイル・行・文字目・メッセージ・呼び出しの流れ。エラーの行に色を付けてカーソルを移す。詳しい解説と段階的なヒントは段階4 |
| 保存 | Ctrl+S・実行時・「戻る」・ウィンドウを閉じるとき。保存先は `user://projects/<言語>/<ジャンル>/main.py` |

editor.json の正しさはテストで確かめる（`tests/python/test_content.py`）：キーワードとソフトキーワードが `keyword` モジュールと一致する、組み込み関数が実在する、モジュールの一覧がサンドボックスの許可リストと一致する、最初のコードが実際に動く。

使う Python は、環境変数 `GC_PYTHON` → 実行ファイルの隣の `python/`（段階8で同梱）→ PATH の `python`（Linux は `python3`）の順に探す。

## 4.5 教材の形式と採点（段階3で実装済み）

```
content/curriculum/<言語>/<ジャンル>/
├─ course.json            コース：ユニットとレッスンの並び
└─ lessons/<レッスン id>/
    ├─ lesson.json        解説・課題・テスト・クイズ
    ├─ starter.py         最初のコード
    ├─ solution.py        正解コード
    └─ wrong_*.py         わざと間違えたコード（テストが甘くないかを確かめる）
```

lesson.json の主な項目：

| 項目 | 内容 |
|---|---|
| `concepts` | 学ぶこと |
| `review.status` | `unreviewed`（AI が書いて人がまだ確認していない）/ `reviewed`（`reviewer` と `date` が必要）。未確認のレッスンは画面に注意書きを出す |
| `sections` | 解説。`text`（文章）か `code`（コード例）。コード例には `output`（出力）か `error`（エラー名、`error_line` で行も）を必ず書く |
| `task` | 課題。`prompt`・`starter`・`solution`・`tests`・`wrong_solutions` |
| `quiz` | 理解度の確認。`predict_output`（出力を予想）と `choice`（選択。`verify_code` で答えを確かめられる） |

テストケースは2種類（`runners/python/grader.py`）。

| 種類 | 書き方 | 合格の条件 |
|---|---|---|
| 出力 | `{"name", "stdin", "stdout"}` | 各行の末尾の空白と最後の空行を除いて出力が一致 |
| 関数 | `{"name", "call", "args", "expect"}` | タプル・リスト・辞書・集合の中身も含めて再帰的に型と値が一致（`3` と `3.0`、タプルとリスト、`(3, 4)` と `(3.0, 4.0)` や `(True, 4)` は別物） |

- 関数の採点比較は、2026-12-25 にタプル・リスト・辞書（キーと値）・集合（`set` / `frozenset`）の中身の型まで再帰的に確かめる形へ変更した（座標タプル等で `/` と `//` による `float` 混入や `bool` と `int` の混同を見逃さないため）。循環参照や深い入れ子でも落ちない反復実装とし、監査フックと同様に比較に使う組み込み関数等をクロージャに束縛してプレイヤーによる書き換えを防ぐ。
- `args` と `expect` は Python のリテラルで書き、`ast.literal_eval` で読む（教材から任意のコードを実行しない）。
- 採点では `input()` のメッセージと入力した文字を出力に含めない（プレイヤーごとにメッセージが違っても公平にするため）。通常の実行では端末と同じように表示する。
- `"hidden": true` のテストは期待した値をプレイヤーに見せない。
- 採点もサンドボックスと制限の中で行う。ランナーへの依頼に `cases` を入れると採点になり、結果は `mode: "grade"`。

**検証ツール**（`tools/validate/validate_content.py`、CI で毎回実行）が確かめること：
1. 解説のコード例を動かすと、書いてある出力・エラー名・行番号と一致する
2. 正解コードが全テストに通る。最初のコードは通らない
3. わざと間違えたコードは、`fails` に書いたテストだけが落ちる（多すぎても少なすぎても誤り）
4. 出力予想クイズの答えが実際の出力と一致する。選択問題は `verify_code` の出力が正解の選択肢だけと一致する（`verify_code` がない問題は「人の確認が必要」と報告）
5. 必要な項目があり、知らない項目（書き間違い）がない

検証ツール自体のテスト（`tests/python/test_validate.py`）では、教材をわざと壊して誤りを見つけられることを確かめる。

## 4.6 エラー学習（段階4で実装済み）

エラーの解説は `content/languages/<言語>/errors.json` に、エラー名ごとに1項目で書く。

| 項目 | 内容 |
|---|---|
| `kind` / `python_error` | `syntax`・`runtime` は Python のエラー。`limit`・`sandbox`・`grading` はこのゲームの制限で、画面でもそう表示する |
| `title` / `meaning` | エラーの意味 |
| `hints` | 段階的なヒント（2つ以上）。①どこを見るか → ②何を確かめるか → ③直し方の方向 |
| `cause` / `fix` / `concepts` | 原因・直し方・関連する知識。**ヒントをすべて見た後でだけ表示する** |
| `patterns` | メッセージの正規表現ごとの、より詳しい原因・直し方・ヒント。名前付きグループ（`(?P<name>…)`）の中身で文中の `{name}` を置き換える |
| `examples` | 実際にそのエラーになるコードと行番号。どのパターンに当たるかも書く |
| `practice` | 類似問題：エラーになるコード、直す行（`fix_line`）、直し方の選択肢、直した後の出力 |

パターンの選び方：上から順に試し、最初にメッセージに当たったもの（`ErrorHelp.resolve` と検証ツールの `resolve_pattern` が同じ規則）。

画面（`EditorScreen`）の流れ：
1. エラーが出ると、種類・名前・ファイル・行・メッセージ・呼び出しの流れと、エラーの意味を出す。エラーの行に色を付ける
2. 「ヒントを見る」でヒントを1つずつ出す。同じエラーが続くあいだは、見たヒントを残す
3. ヒントをすべて見ると「原因と直し方を見る」を押せる（最初から正解を見せない）
4. エラーを直して実行（または採点）が通ると「類似問題に挑戦」が出る（`PracticePanel`）。直す行を選び、次に直し方を選ぶ。エラーが表示される行と、原因の行が違う問題も入れてある

検証ツールが確かめること（エラー解説）：
- 例のコードを動かすと、書いてあるエラー名・種類・行になり、書いてあるパターンに当たる（`InputLimit` は入力文字数上限による制限でコード例を持たないため、`tests/python/test_content.py` と `tests/python/test_runner.py` で実際のランナー出力との整合性を確かめる。2026-12-25 追記）
- すべてのパターンに、それを確かめる例がある（正規表現が実際のメッセージに当たることを保証する）
- `{名前}` が、パターンの名前付きグループにある
- 類似問題：直す前のコードは、そのエラーになる。正解の選択肢で直すと、エラーなしで書いてある出力になる（`check` を書いた問題では関数採点に合格する。2026-12-25、`MissingFunction` の類似問題検証のため追加）。ほかの選択肢では直らない
- Python のエラーには、類似問題が1つ以上ある

Godot のテストでは、全パターンの例を実際に動かし、Godot の正規表現（PCRE2）でも Python の `re` と同じパターンに当たることを確かめる。

エラーのメッセージは Python のバージョンで変わることがある。教材は Python 3.13 で検証している。

## 5. ゲームの実行方式（段階5・2026-12-25 追記）

プレイヤーはジャンルごとに決められた関数（スネーク系では `update(state) -> action`）を書く。ランナーは常駐モード（`runner.py --session` / `worker.py --session`）で1ティックごとにその関数を呼び、結果をクライアントに返して描画する。最初のジャンルは **グリッド型のスネーク系**。

### 常駐セッションの設計とセキュリティ（2026-12-25 確定）

1回実行モードの二重プロセス構造（クライアント → `runner.py --session` → `worker.py --session`）とサンドボックス制限をそのまま維持する。

- **通信方式（NDJSON）**：`protocol: 1` の 1 行 1 JSON（`ensure_ascii=True` で 7-bit ASCII 化、UTF-8 バイナリ入出力＋毎行 `flush`）で `init` / `tick` / `quit` をやり取りする。大きなプレイヤーコードでのパイプ詰まりを避けるため、`init` では `code` に加えて `code_file`（および CLI 引数 `--code-file`）を受け付ける。
- **起動時間と初期化タイムアウトの分離**：遅い PC で Python 起動や許可モジュールの事前読み込み（`install_sandbox()`）だけで正しいコードが時間切れにならないよう、`worker.py --session` が準備完了後に内部の `ready` 通知を返してから `init_timeout` と `session_timeout` の計測を始める（理由：起動の遅さとプレイヤーコードの無限ループを区別するため）。
- **入出力隔離と偽造防止**：常駐中も `worker.py` で記述子 0（stdin）・記述子 1（stdout）の両方を退避して `/dev/null` へ差し替え、`sys.stdin` を空の `io.StringIO("")` にする。`init`・`tick` ごとに `runner.py` が毎回新しいランダムトークンを生成し、`worker.py` が結果に付けて返すことで、`os.write` + `os._exit` 等による応答偽造を防ぐ。
- **制限と孤児プロセス防止**：
  - 初期化 `2.0` 秒（最大 `5.0` 秒）、1 ティック `0.2` 秒（最大 `1.0` 秒）、セッション全体 `300` 秒、累積 CPU 時間 `30` 秒、メモリ `256 MB`、1 ティックの出力量は保持 `4,000` 文字 / 強制停止 `50,000` 文字（クロージャで状態を隠蔽した `make_capped_output` を毎ティック新規作成）、パイプ 1 行上限 `512 KB`。
  - 時間切れ・上限超過時は `worker.py` を即座に強制終了する。親の `runner.py` が強制終了された場合でも孫プロセスが孤児化しないよう、Windows の Job Object（`KILL_ON_JOB_CLOSE`）に加え、Linux の `limits.py` に `prctl(PR_SET_PDEATHSIG, SIGKILL)` と親 PID 再確認を追加した。
- **`state` と `action` の契約**：JSON では座標を `[x, y]` で送受信し、`worker.py` が `update(state)` 呼び出し直前に `head`・`target`・`body`・`obstacles` の座標を Python のタプル `(x, y)` へ変換する（レッスン `l05-functions` の `next_position` と整合させるため）。戻り値は厳密な `str` 型かつ許可アクション（`"up"` / `"down"` / `"left"` / `"right"`）のみ有効とし、`None` を含む不正値は `kind: "game"`, `name: "InvalidAction"` として段階4のエラー学習に接続する。
- **ジャンルデータと検証**：盤面・ルール・制限値・テンプレート参照は `content/genres/<ジャンル>/config.json` と `templates/<言語>/` に置く。`tools/validate/validate_content.py` では `errors.json` の `mode: "session"` 例（`Timeout` の `init-timeout` / `tick-timeout` / `session-timeout`、`MissingFunction` の `game-entry`、`InvalidAction` の `returned-none` / `wrong-value`）と、ジャンル設定・テンプレートの 30 ティック実行を実際に常駐ランナーで動かして検証する（2026-12-25：`Timeout.meaning` を通常実行 5 秒・初期化 2 秒・1 ティック 0.2 秒の両立表現に改め、`init-timeout` パターンと検証例を追加した）。

## 6. Web 学習（HTML / CSS / JavaScript）

Godot は HTML/CSS を表示する仕組みを持たないため、次の方針で進める（Web コースの段階で検証してから確定する）。
- 第一案：Windows に標準で入っている WebView2 を使う GDExtension で、Godot の画面内にプレビューを表示する
- 予備案：既定のブラウザでプレビューを開く
- 採点：プレビューと同じブラウザエンジンでテスト（要素の有無、計算後のスタイル、JS 関数の結果）を実行する

## 7. 理解度の扱い（段階6・2026-12-25 追記）

- 課題の合否（テストケース）＝「動いた」
- 理解度（出力予想・選択・穴埋め・エラー原因の選択・並べ替え）＝「分かった」

2つは別々に記録し、両方そろったらレッスンクリアとする。UI に依存しないコア処理として `QuizEvaluator`（採点・正規化）・`ReviewScheduler`（間隔反復）・`ProgressStore`（ローカル保存）を `client/scripts/` に分離する（理由：ヘッドレス単体テストで時刻や破損異常系を確実に検証し、段階8の UI 刷新時もロジックを保てるようにするため）。

- **クイズの5形式と検証**：すべてのクイズ問題（`lesson.json`）とエラー類似問題（`errors.json` の `practice`）に安定した `id` を必須とする（問題の並び替えや追加・削除に進捗と復習カードが耐えられるようにするため）。`validate_content.py` で、既存の `predict_output`・`choice` に加え、`fill_blank`（全選択肢を実行し正解のみ一致）、`error_cause`（`code` が指定エラー・行になり `verify_fix` が通る）、`reorder`（3〜5行、全順列を検証し正解順ただ1つだけが一意に期待結果となる）を機械的に検証する。
- **理解度の判定基準**：1回のクイズセッションで、答えを見ずに全問を1回で正解（`first_try`）したときのみ理解度合格とする。`predict_output` では改行・行末半角空白/タブ・末尾空行を許容する一方、行頭・行中の空白や大文字小文字、引用符は厳密に区別する。正解に含まれない全角空白・全角英数字記号が混ざった場合は正解にせず未採点警告（`fullwidth`）として再入力を促す。
- **復習（ライトナー式6段階ボックス法）**：レッスンの理解度クイズ（`lesson_quiz`）とエラー類似問題（`error_practice`）を統一カードで管理し、6段階のボックス（間隔：4時間・1日・3日・7日・14日・30日）で次回期限を決める。1セッション最大5問を、ボックス昇順・超過時間降順・失敗回数降順・同出題元の連続回避（インターリービング）で抽出する。現在時刻は差し替え可能（`clock: Callable`）とし、テストで待機なしに時間経過と時計逆行を検証する。
  - **期限前の正解で間隔を延ばさない（2026-12-25 追記）**：既存の復習カードに対し期限到来前（`now < due_at`）に1回正解した場合は、`box` を上げず既存の `due_at` を維持する（誤答や答え閲覧による降格のみ期限前でも適用する）。理由：クイズ不合格直後の再挑戦や自主復習の連続解答で、間隔をあけて思い出す前に短時間で `box` が昇格してしまうのを防ぎ、初回でつまずいた問題を短い間隔で復習する意図を守るため。
  - **同じエラーの連続発生で多重に下げない（2026-12-25 追記）**：解決済みエラーを再発させた場合は `box >= 2` の関連カードを1段下げて前倒しするが、同じエラーの連続発生で何度も下げないようにする。理由：デバッグ中に短時間で同じエラーを繰り返し実行しただけで `box` が一気に下がりすぎるのを防ぐため。
- **進捗保存と安全性**：進捗はローカル PC 内の `user://progress/progress.json`（`schema_version: 1`）だけに保存し、外部へ送信しない。`.tmp` 書き込み＋再パース検証→正常な本体のみ `.bak.tmp` 経由で `.bak` 更新→本体置換の手順により、保存途中で落ちても本体か `.bak` のどちらかに完全なデータを残し、壊れた本体で正常な `.bak` を上書きしない。本体破損時は `progress.corrupt.<timestamp>.json` に退避して `.bak` から自動復元し、将来版スキーマは上書きせず読み取り専用で保護する。1時間以上の時計逆行時は30日超先の復習期限を補正する。進捗リセット時も `ProjectStore` のプレイヤーコードは削除しない。

## 8. 正確性の検証

教材を変えるたびに CI で次を確かめる（段階3で実装済み。詳しくは 4.5 節）。
1. 全課題の正解コードが全テストケースに通る
2. わざと間違えたコードがテストに落ちる
3. エラー解説のサンプルコードを実際に動かすと、記載どおりのエラー名・行番号になる

AI が書いた解説文はテストでは正しさを確かめられないため、レッスンごとに「人がレビュー済みか」を記録する。

## 9. 開発環境

開発者の手元の PC にはアプリをインストールしない。Godot が必要な確認は GitHub Actions（`.github/workflows/ci.yml`）で、Godot をヘッドレスで起動して行う。

| 項目 | バージョン |
|---|---|
| Godot | 4.8-stable（レンダラーは Compatibility） |
| Python | 3.13 |

### 段階7 バッチ1・書き出し修正の追記（2026-12-25）

- **単元2 `u02-data-loops` の追加**：`content/curriculum/python/snake/` に `l06-lists`・`l07-for-loop`・`l08-while-loop`・`l09-dicts` の4レッスンを追加し、`course.json` に登録した（各レッスン4問の段階6形式クイズ・正解コード・初期コード・`wrong_*.py` を含む）。進捗集計・UI テストの総レッスン数は `course.json` から動的に算出するよう改め、今後のレッスン追加でもテストの意図を保てるようにした。
- **リリース書き出しの先祖返り防止（`.github/workflows/release.yml`）**：`main` へ連続 push したときに古いコミットの書き出しが後から終わって `latest` を古い版に戻す問題を防ぐため、`release` ジョブに `concurrency`（`group: release-latest`, `cancel-in-progress: false`）と `main` 先頭コミット確認（`GITHUB_SHA` が先頭でなければ公開せず正常終了）を追加した。さらに、GitHub Actions の concurrency キュー上限（待機1件）により古いコミットが待機中の新しいコミットを押し出してキャンセルするのを防ぐため、`package` ジョブ末尾でも `main` の先頭コミットかを事前確認し、古いコミットは `release` ジョブに入らないようにした。

### 段階7 バッチ0（採点基盤・シミュレータ一本化・CI 並列化）の追記（2026-12-25）

- **スネーク盤面シミュレータの一本化と共有ゴールデンテスト**：`runners/python/snake_sim.py` を新設し、`content/genres/snake/config.json` を正本とする盤面ルールを `grader.py`（採点）と `tools/validate/validate_content.py`（テンプレート検証）の両方から共通利用するようにした。`client/scripts/snake_game.gd` とのルール食い違いを構造的に防ぐため、境界ルール（移動・壁/障害物/自己衝突・尻尾抜け・逆走・成長・盤面クリア・`max_ticks`）を記述した `tests/fixtures/snake_rules_golden.json` を追加し、Python（`tests/python/test_snake_sim.py`）と Godot の両方で同じ JSON を検証する（理由：Godot と Python の PRNG は別方式のため乱数列一致には依存せず、固定ターゲット列でルールの一致を保証する）。
- **採点形式の拡張（`expect_in`・`class`/`init_args`/`method`・`sim`）**：
  - `worker.py` の `_make_check_runner` に `expect_in`（許容候補のタプル・リスト・集合リテラル）と `class`/`init_args`/`method`（クラス定義とメソッド呼び出しの検証。クラス未定義・非クラスは `kind: "grading"`, `name: "MissingClass"`）を追加した。教材文字列はすべてプレイヤーコード実行前に `ast.literal_eval` のみで解釈し、比較用関数・型はすべてクロージャに束縛して偽造や任意コード実行を防ぐ。
  - `grader.py` と `runner.py` に複数ティック通し採点（`sim` ケース）を追加した。常駐 `GameSession`（段階5のトークン検証・独自 JSON 符号化/復号・OS 制限・監査フックをそのまま適用）と親プロセス側の `SnakeSim` で実行し、結果に `require` と `actual: {ticks, score, targets, end_reason}` を返す。終わらない `update()` は1ティック上限（既定 `0.2` 秒）で即座に停止し、さらに1回の採点全体のウォールクロック上限（既定 `20` 秒、最大 `30` 秒、1ケース既定 `10` 秒）を設けて毎ティック粘る遅いコードでも短時間で停止するようにした。
  - `validate_content.py` に `lesson.json` の任意項目 `"game_mode"`（`bool`）を追加し、クイズ等の `check` で `sim` を禁止・`class` を許可した。
- **CI の Python ジョブ並列化（`.github/workflows/ci.yml`）**：教材増加に伴う所要時間増を抑えるため、`python` ジョブを `python-validate`（教材検証）と `python-tests`（単体テスト）の2ジョブに分割し、`ubuntu-latest` と `windows-latest` の両方で並列実行するようにした。

### 段階7 レッスン l10〜l20 の追記（2026-12-25）

- **通しテストの目標の置き方**：基本のレッスン（l10〜l12）は固定の目標（`targets`）を使い、すべて取った時点で通しテストを終える。目標がなくなった後の動きで、正しい解き方が落ちないようにするため。固定の目標が体や障害物と重なるときは、Godot・Python とも飛ばして次へ進む（共有ゴールデンテストで確認）。
- **乱数の種と合格ライン**（l16・l20）：正しい考え方の AI（「行ける広さ」と「尻尾まで行けるか」の2方式 × 調べる順4通り）がすべて余裕をもって通り、貪欲法は落ちる種を選んだ。`random.Random(42)` の列をテストで固定し、Python の更新で乱数列が変われば気づけるようにした。
- **尻尾の規則**：目標は体と重ならない場所に出るので、次の頭のマスは `body[:-1]` だけを調べれば正しい。l12 以降はこの形で教える。
- **検証の並行化**：レッスンが 20 本になり検証が長くなったため、`validate_content.py` はレッスンごとに最大3つの別プロセスで同時に確かめる。確かめる内容は同じ。CI のテストも `tests/python/run_part.py` で2つに分けて同時に動かす。
- **引数の書き換えを調べる採点（`keep_args`）**：`call` と `class` のテストに `"keep_args": true` を書くと、呼び出しの前後で引数が変わったときに `ArgumentChanged` で不正解にする。「元のデータを書き換えない」ことが課題の l17 で、戻り値だけが正しいコードが合格していたため。

### 段階8 自由開発モード・UI の仕上げの追記（2026-12-25）

- **ルールは別のクラスに分ける**：壁の抜け、複数のターゲット、ボーナス、成長量、加速、ドローンは `FreeDevGame`（`SnakeGame` を継承）に書き、標準のゲームとレッスンの採点を変えない。既定の設定では標準と同じ動きになることをテストで確かめる。
- **`update_drone(state, drone)`**：`behavior` が `custom` のドローンがいるときだけ、`worker.py` が同じティックの中で `update(state)` の後に呼び、結果を `drone_actions` で返す。制限時間（1ティック 0.2 秒）、出力、サンドボックスは自機とまとめて同じものを使い、緩めない。`update` が `state` を書き換えても影響しないよう、ドローンごとに別に変換した `state` を渡す。
- **state の追加**：`targets`、`bonus`、`drones`、`wall_mode`、`growing`（まだ伸びる残り）。前からある項目は変えないので、レッスンで書いたコードがそのまま動く。
- **作品の保存**：`user://freedev/<言語>/<ジャンル>/projects/<id>/` に `project.json` と `main.py` を置く。設計にあった一覧用の `index.json` は作らず、フォルダを直接調べる（一覧のファイルが壊れて作品が見えなくなることをなくすため）。保存は別名で書いて読み直し、前の内容を `.bak` に残してから置き換える。削除は `.trash` へ移し、新しい5件まで戻せる。
- **お題の確認場所**：見本コードが全シードで達成することと、最小のコードでは達成しないことは、ゲームと同じ乱数とルールを使う `client/tests/test_freedev.gd` で確かめる。Python 側に自由開発用のルールをもう1つ作ると食い違いのもとになるので、`validate_content.py` は書式と「見本コードが動くこと」だけを確かめる。
- **解放**：`ProgressStore.get_course_summary().is_completed` だけで決める。使えるようになった知らせは、設定ファイルの `freedev_unlock_seen` に記録して1回だけ出す。
- **設定**：`user://settings/settings.json`。文字の倍率、コードの文字の大きさ、動きを減らす、全画面、初回の案内。知らない項目は消さずに残す。
- **ライセンスの表示**：文面を手で書かず、`release.yml` が Godot と Python の配布元の原文を集めて `THIRD_PARTY_LICENSES.txt` を作る。取れなければ書き出しを失敗させる。
- **画面の画像**：見た目は自動テストで確かめられないので、CI で主な画面を撮って残す（`client/tests/capture_screens.gd`）。
- **効果音は入れない**：必須ではなく、実機で音を確かめる手段がないため見送った。

## 10. ブラウザ版（2026-12-28 承認・追記）

ダウンロードせずにウェブサイトから遊べるようにする。ゲームは Godot のままブラウザ用に書き出し、Python はブラウザの中で動かす。

```
ブラウザ（GitHub Pages）
├─ Godot のブラウザ版（画面・エディタ・スネーク）
│     │ JavaScriptBridge
│     ▼
├─ メインスレッドの Pyodide：runner.py / grader.py / snake_sim.py（web_host.py 経由。信頼できるコードだけ）
│     │ postMessage
│     ▼
└─ Web Worker の Pyodide：worker.py（プレイヤーのコード）
```

- **Python**：Pyodide（CPython を WebAssembly にしたもの）。Python 3.13 が入っている 0.29 系（`web/runtime/gc_runtime.js` の `PYODIDE_VERSION`）を使う。Pyodide の変更履歴で 0.28.0 が「Python 3.13.2 に更新」、314 系は Python 3.14 であることを確かめた。読み込んだ版が 3.13 でなければ起動しない。
- **同じコードを使う**：採点（`grader.grade_async`）と常駐セッション（`runner.GameSession.astart/atick`、`runner.SessionCli`）は async で書き、パソコン版はイベントループなしでその場で最後まで動かす（`syncrun.run_sync`）。違うのは worker.py の動かし方だけ。
  - パソコン版：`runner.ProcessOneShot`、`runner.ProcessSessionTransport`（別プロセス）
  - ブラウザ版：`web_host.WebOneShot`、`web_host.WebSessionTransport`（Web Worker）
  - worker.py は、パソコン版の `main()` / `run_session_main()` とブラウザ版の `web_oneshot()` / `web_session_begin()` が、同じ `_run_oneshot()` / `_session_protocol()` を使う。
- **制限**：
  - 時間：Web Worker ごと止めて（terminate）作り直す。止めた Worker は使わない。Pyodide の割り込み（`setInterruptBuffer`）は SharedArrayBuffer が必要で、GitHub Pages では使えないため使わない。
  - プロセスの分け方：1回の実行（採点ではテストケース1つ）ごとに新しい Worker を使う。パソコン版で実行ごとにプロセスを作るのと同じにして、前の実行の影響が残らないようにする。待ち時間を減らすため、読み込み済みの Worker を予備として2つ用意する。
  - ファイル・ネットワーク・import：パソコン版と同じ監査フックと許可リスト。読めるファイルは Pyodide の標準ライブラリのある `/lib` だけ。
  - `js`・`pyodide`・`worker` などのモジュール：許可リストにないので import できない。それに加えて、サンドボックスを入れるときに `sys.modules` から外す（`worker._hide_host_modules`）。許可したモジュールが持つ `sys`（`dataclasses.sys` など）から `sys.modules` を直接引けるため（2026-12-28、Gemini のレビューで指摘）。
  - 残る弱さ：監査フックは完全な境界ではない（パソコン版と同じ）。ブラウザ版では、もし抜けられてもできるのは、そのページが自分でできること（遊ぶ人自身の進み具合の書き換えなど）までで、パソコンのファイルには届かない。
  - メモリ：ブラウザの上限（WebAssembly のメモリ）まで。パソコン版の 256 MB の上限は、ブラウザでは同じ形でかけられない。コードは遊ぶ人自身のブラウザの中で動くので、サーバーが危険になることはない。
  - CPU 時間の上限（パソコン版の予備の安全策）はブラウザにはない。壁時計の制限時間は同じ。
- **正しさの確かめ方**：CI の `web-runner` ジョブが、教材の検証（`validate_content.py`）で動かすすべての実行をパソコン版（CPython）で記録し（`tools/web/record_cases.py`）、同じ呼び出しをブラウザ（Chromium）の Pyodide で行って（`tools/web/run_harness.mjs`）、かかった時間以外がすべて一致することを確かめる（`tools/web/compare_results.py`）。
- **段階**：W1 ブラウザ用ランナーと一致の確認 → W2 Godot をブラウザ用に書き出す → W3 GitHub Pages に自動で公開 → W4 読み込み中の画面と保存の案内。
