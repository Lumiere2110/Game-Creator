# C言語（C17）全30レッスン カリキュラム設計案

> 段階11「C言語の追加」に向けた教材・エラー学習・メモリ可視化・採点方式の調査設計書。
> 本書は教材の設計案。実行方式・採点・診断メッセージは [c_language_design.md](c_language_design.md) で実験して決めた。食い違うときは、そちらに従う。

## 1. 方針と既存教材フォーマットとの整合

### 1.1 基本ルール
- **対象規格**：ISO/IEC 9899:2018（**C17**）。C23 の機能（`nullptr`、キーワードとしての `bool`/`true`/`false`、`constexpr`、`typeof`、`auto` 型推論、空引数 `int f()` の `void` 同等化）は使わない。引数なし関数は必ず `(void)`、`bool` は `#include <stdbool.h>`、`NULL` は `<stddef.h>` 等を使う。
- **未定義動作（UB）の書き方**：規格上 UB の操作（配列範囲外・符号付き整数オーバーフロー・整数ゼロ除算・未初期化自動変数の読み取り・`NULL` 逆参照・二重解放・解放後使用・`printf` 書式指定子不一致等）について「必ずクラッシュする」「必ず負になる」と断定しない。**C17 規格で決まっていること**（未定義動作／処理系定義動作）と、**よくある実装の例**（典型的な x86_64 環境やサニタイザ有効時の挙動）を必ず分けて書く。
- **未習事項の禁止**：そのレッスン時点で未習の文法・概念を課題や解説の前提にしない（1.3 節で方針を確定）。
- **既存ゲームの模倣禁止**：第3〜4章で作るゲームは既存スネークコースと同じ「グリッド上で目標を集めて成長するオリジナルアクション（仮称：グリッド成長アクション）」とし、特定既存タイトル・キャラクター・演出を模倣しない。
- **正確性の自動検証**：`tools/validate/validate_content.py` の仕組みを踏襲し、解説のコード例・正解コード・初期コード・間違い例（`wrong_*.c`）・クイズ5形式・エラー解説のすべてを C ランナーで実測検証できる設計にする。

### 1.2 既存フォーマット（`course.json` / `lesson.json` / `errors.json`）との対応
既存の `content/curriculum/python/snake/` と `tools/validate/validate_content.py`（および `web_content.py`）に合わせる。

| 対象 | 既存仕様 | C言語コースでの拡張案 |
|---|---|---|
| `course.json` | `version`, `language`, `genre`, `title`, `description`, `python_version`, `units` | `language: "c"`, `genre: "snake"`。`c_standard: "c17"` を追加できるよう `check_course` を拡張 |
| `lesson.json` | `id`, `title`, `concepts`, `review`, `sections`, `task`, `quiz`, `game_mode` | `sections`・`quiz`・`errors.json` の項目に `"code_lang": "c"` を付与し、`web_content.py` と同様に `tools/validate/c_content.py` へ振り分ける |
| 基礎演習と応用演習 | 現行の `task` は単一課題（`prompt`, `starter`, `solution`, `tests`, `wrong_solutions`） | `task` を応用演習とし、基礎演習は任意項目 `basic_task` に置く（合格の記録は `task` だけ。コードは別に保存） |
| 教材ファイル | `starter.py`, `solution.py`, `wrong_*.py` | `starter.c`, `solution.c`, `wrong_*.c`。12課以降は採点用 `harness.c` と共通ヘッダー `lesson_api.h` を同梱（(c)節） |
| `validate_content.py` | `check_task` が `starter.py` を Python `compile()` で検証している | 言語別に振り分け、C の場合は C コンパイラで構文・警告・テストを検証する。`memory_view` 任意項目（可視化データ）の書式検証も追加 |
| `errors.json` | `kind` は `syntax`/`runtime`/`limit`/`sandbox`/`grading`/`game`、`python_error` フラグ | C 用に `compile`/`warning`/`link`/`undefined` を足す。`python_error` は Web と同じく「言語側のエラーか」の意味で使う |

### 1.3 未習事項の矛盾を避ける設計ルール
1. **05「安全な入力と数値変換」の矛盾解消**：
   - 本来 `fgets` と `strtol` は文字配列（09・10）、ポインタと `&`（14・15）、`NULL`（14）を前提とする。さらに 05 は `if`（06）より前である。
   - **方針**：05 ではランナー側が提供する軽量補助ヘッダー `#include "gc_io.h"` を使い、配列・ポインタ・構造体・`if` を一切使わない2関数のみを導入する：
     - `int gc_read_int(void);`（内部で `fgets`＋`strtol`＋`int` 範囲検査を行い、成功時は値を、失敗時は `0` を返す）
     - `int gc_input_ok(void);`（直前の `gc_read_int()` が正常なら `1`、空行・非数値・末尾ゴミ・`int` 範囲外なら `0` を返す）
   - 解説では「`scanf` はバッファ超過や入力残存の罠があるため安全に1行読んで変換する仕組みを使う。内部の `fgets` と `strtol` は第2章（10課・15課）で自分で書く」と明示し、**10課で `fgets`＋終端文字、15課で `strtol`＋`endptr` による自力実装として回収する**。
2. **12課より前に関数を書かせるか**：
   - **方針**：**01〜11課では自作関数を書かせない**。すべて `int main(void)` 内に書き、採点は標準入出力（`stdin`/`stdout`）で行う。`puts`・`printf`・`gc_read_int`・`fgets`・`strlen` 等の「用意された関数を呼ぶ」ことだけを先に使い、**12課から自作関数の定義と別ファイルハーネス採点へ移行する**。
3. **その他の段階制御**：
   - `01` は `puts("...")` のみ使い、`printf` と `\n`・書式指定子は `02` で導入する（文字列リテラルは `01〜09` では「`"` で囲む定型」として扱い、配列・`'\0'` の実体は `10` で教える）。
   - `bool`/`true`/`false` は `06` で `#include <stdbool.h>` とともに導入し、C の条件判定は `0` が偽・非 `0` が真であることを併記する。
   - 配列は `09`、ポインタ・`&`・`NULL` は `14`、構造体は `16`、動的メモリ（`malloc`/`free`）は `18` より前には一切登場させない。

---

## 2. 全30レッスン設計

> 各レッスンの `wrong_solutions` は最低2本を記載。クイズは既存の5形式（`predict_output` / `choice` / `fill_blank` / `error_cause` / `reorder`）から各レッスン3〜4問を構成する。

### 第1章 基礎（`u01-basics`）

#### 01. コンパイルとmain関数（`c01-compile-main`）
- **前提 / 可視化 / クイズ**：なし / なし / `predict_output`, `choice`, `error_cause`, `reorder`
- **学習目標**：C プログラムがコンパイルとリンクを経て動く流れと、`#include <stdio.h>`・`int main(void)`・`return 0;`・`;`・`{}` の役割を理解する。
- **新出用語・書き方**：ソースコード、コンパイル、リンク、実行ファイル、`#include <stdio.h>`、`int main(void)`、`{ }`、`;`、`return 0;`、`puts("...")`、`//` コメント。
- **基礎演習**：`int main(void)` の中で `puts("READY");` を1回呼び `READY\n` を出力し `return 0;` で終える（入力なし）。
- **応用演習**：`int main(void)` 内で `puts` を3回呼び、`GAME CREATOR\nC17 MODE\nSTART\n` の3行を出力する（入力なし）。
- **採点観点（境界値含む）**：標準出力の完全一致（末尾改行含む）、終了コード `0`、警告なしでコンパイル成功。
- **ありがちな間違い（2例）**：① `wrong_no_semi.c`（`puts` 末尾の `;` 忘れ→コンパイルエラー）② `wrong_typo_main.c`（`mian` と誤記→リンクエラー）。
- **扱うエラー項目**：セミコロン不足、波括弧、ヘッダー不足、returnの誤り、リンクエラー。

#### 02. printfと文字出力（`c02-printf-output`）
- **前提 / 可視化 / クイズ**：01 / なし / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：`printf` は自動で改行しないこと、エスケープシーケンスと書式指定子（`%d`, `%c`, `%s` のリテラル出力）の使い方を理解する。
- **新出用語・書き方**：`printf`、`\n`、`\t`、`\"`、`\\`、書式指定子 `%d`・`%c`・`%s`、書式指定子不一致は規格上未定義動作であること。
- **基礎演習**：`printf` を使い、`HP: 100\nRANK: A\n` を `%d` と `%c` で出力する（入力なし）。
- **応用演習**：盤面情報3行（`BOARD: 20x15\nSCORE: 0\nMSG: "GO"\n`）を `printf` の書式指定子と `\"` で出力する（入力なし）。
- **採点観点（境界値含む）**：改行・空白・引用符の一致、不要な末尾空白なし、`-Wformat` 警告ゼロ。
- **ありがちな間違い（2例）**：① `wrong_no_newline.c`（`\n` を忘れて1行に繋がる→出力不一致）② `wrong_format_mismatch.c`（`%d` に文字列リテラルを渡す→書式指定子警告・未定義動作）。
- **扱うエラー項目**：セミコロン不足、括弧、書式指定子。

#### 03. 変数とデータ型（`c03-variables-types`）
- **前提 / 可視化 / クイズ**：02 / **あり**（変数の箱・型・仮番地・未初期化） / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：`int`・`double`・`char`・`const` を使って値を保持・更新でき、未初期化変数の読み取りが未定義動作になる危険を知る。
- **新出用語・書き方**：変数宣言・初期化・代入、`int`・`double`・`char`、文字定数 `'#'`、`const`、`%f`（`%.1f` 等）、未初期化変数（自動変数は不定値）。
- **基礎演習**：`int x = 10; int y = 7; char mark = '@';` を宣言し `POS: (10, 7) @\n` を出力する（入力なし）。
- **応用演習**：定数 `WIDTH=20`, `HEIGHT=15` と変数 `double speed = 1.5;`、`int score = 0;` を宣言し、`score` を `10` に更新後に `20x15 SPEED=1.5 SCORE=10\n` を出力する（入力なし）。
- **採点観点（境界値含む）**：`0`・負数・小数第1位丸め・文字1字の書式一致、未初期化警告ゼロ。
- **ありがちな間違い（2例）**：① `wrong_uninit.c`（`score` を初期化せず出力→未初期化警告・出力不一致）② `wrong_wrong_spec.c`（`double` を `%d` で出力→書式指定子不一致）。
- **扱うエラー項目**：未宣言の変数、型の不一致、書式指定子、未初期化変数。

#### 04. 演算子と整数除算（`c04-operators-division`）
- **前提 / 可視化 / クイズ**：03 / **あり**（変数更新の追跡） / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：四則演算・剰余 `%`・整数除算の切り捨て・キャスト `(double)` の違いと、ゼロ除算・符号付き整数オーバーフローが未定義動作であることを理解する。
- **新出用語・書き方**：`+ - * / %`、複合代入 `+= -=`、インクリメント `++`、キャスト `(double)`、優先順位 `()`、整数ゼロ除算（UB）、符号付き整数オーバーフロー（UB、符号なしは折り返し定義）。
- **基礎演習**：`a = 7, b = 2` に対し整数商 `3`・余り `1`・実数商 `3.50` を3行で出力する（入力なし）。
- **応用演習**：幅 `w = 5`・通し番号 `idx = 13` の座標 `(idx % w, idx / w)` と進捗率 `(double)(idx + 1) * 100.0 / 20`（`%.1f`）を出力する（入力なし。境界値として `idx = 0` や割り切れる値も解説・クイズで扱う）。
- **採点観点（境界値含む）**：整数除算と浮動小数点除算の区別、括弧による優先順位、ゼロ除算・オーバーフローなし。
- **ありがちな間違い（2例）**：① `wrong_int_div.c`（`(double)(a / b)` と書き先に整数除算→`3.00` になり出力不一致）② `wrong_div_zero.c`（除数が `0` になる計算→ゼロ除算 UB/実行時停止）。
- **扱うエラー項目**：ゼロ除算、整数オーバーフロー、括弧、書式指定子。

#### 05. 安全な入力と数値変換（`c05-safe-input`）
- **前提 / 可視化 / クイズ**：04 / なし / `predict_output`, `choice`, `fill_blank`, `reorder`
- **学習目標**：標準入力から1行ずつ安全に整数を受け取る流れと、不正入力・範囲外入力を検知する意義を理解する（`gc_io.h` を使用し、内部の `fgets`/`strtol` は第2章で回収）。
- **新出用語・書き方**：標準入力（`stdin`）、`#include "gc_io.h"`、`gc_read_int()`、`gc_input_ok()`、入力検証（非数値・空行・`int` 範囲外）。
- **基礎演習**：2行の整数（幅 `w`、高さ `h`）を `gc_read_int()` で読み、`CELLS: <w*h>\n` を出力する。
- **応用演習**：2行の入力を `gc_read_int()` で読み、各行直後に `gc_input_ok()` を `ok1`, `ok2` に保存して `w=<w> ok1=<ok1>\nh=<h> ok2=<ok2>\narea=<w*h>\n` を出力する（`if` 未習のため分岐は書かない）。
- **採点観点（境界値含む）**：通常値（`20, 15`）、最小値（`1, 1`）、負数・`0`、非数値（`"abc"` で `ok=0`）、空行、`int` 範囲超過（`"99999999999"` で `ok=0`）。
- **ありがちな間違い（2例）**：① `wrong_late_ok.c`（2回読んだ後で `gc_input_ok()` を呼び1行目の成否を上書き→不正入力テスト失敗）② `wrong_add.c`（`w * h` でなく `w + h` を出力→複数テスト失敗）。
- **扱うエラー項目**：ヘッダー不足、未宣言の変数、型の不一致、整数オーバーフロー（入力値の範囲超過検知）。

#### 06. ifとelse（`c06-if-else`）
- **前提 / 可視化 / クイズ**：05 / なし / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：`if`/`else if`/`else`、比較・論理演算子、`<stdbool.h>` の `bool` を使い、入力チェックと盤面内判定を書けるようにする。
- **新出用語・書き方**：`if`, `else if`, `else`、`== != < <= > >=`、`&& || !`、短絡評価、`0` は偽・非 `0` は真、`#include <stdbool.h>`（`bool`, `true`, `false`）。
- **基礎演習**：整数1つを `gc_read_int()` で読み、`gc_input_ok() == 0` なら `INVALID`、それ以外は `POS`/`ZERO`/`NEG` を出力する。
- **応用演習**：`w, h, x, y` を4行で読み、いずれか入力不正または `w <= 0 || h <= 0` なら `INVALID`、`0 <= x && x < w && 0 <= y && y < h` なら `IN`、盤面外なら `OUT` を出力する。
- **採点観点（境界値含む）**：`x=0`, `x=w-1`, `x=w`, `x=-1`, `y=0`, `y=h-1`, `y=h`, 不正入力、`w=0`。
- **ありがちな間違い（2例）**：① `wrong_le_width.c`（`x <= w` と書き上限1つ外を `IN` にする→境界テスト失敗）② `wrong_assign_if.c`（`if (x = 0)` と書き代入になる→警告・複数テスト失敗）。
- **扱うエラー項目**：波括弧、括弧、セミコロン不足（`if (...);`）、ヘッダー不足（`<stdbool.h>`）。

#### 07. switchとenum（`c07-switch-enum`）
- **前提 / 可視化 / クイズ**：06 / なし / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：方向に意味のある名前を付ける `enum` と、多岐分岐を行う `switch`/`case`/`break`/`default` を正しく使えるようにする。
- **新出用語・書き方**：`enum Direction { DIR_UP = 0, DIR_DOWN, DIR_LEFT, DIR_RIGHT };`、`switch`、`case`、`break`、`default`、フォールスルー。
- **基礎演習**：方向コード `d`（`0..3`）を読み `UP`/`DOWN`/`LEFT`/`RIGHT`、範囲外は `NONE` を出力する。
- **応用演習**：`x, y, d` を3行で読み、`enum` と `switch` で1マス進んだ後の `nx ny` を出力する（`y` は下向き増加、不正 `d` は移動せず `x y` を出力）。
- **採点観点（境界値含む）**：4方向すべて、負の方向コード `-1`、上限外 `4`、`(0, 0)` から上・左への移動（負座標になる仕様）。
- **ありがちな間違い（2例）**：① `wrong_no_break.c`（`break;` 忘れでフォールスルー→`DIR_UP` 等で誤移動）② `wrong_y_sign.c`（上で `y++` にして上下逆転→上・下テスト失敗）。
- **扱うエラー項目**：波括弧、セミコロン不足（`enum` 末尾 `;`）、未宣言の変数。

#### 08. forとwhile（`c08-for-while`）
- **前提 / 可視化 / クイズ**：07 / **あり**（カウンタと合計の反復推移） / `predict_output`, `choice`, `fill_blank`, `reorder`
- **学習目標**：`for`・`while`・`break`・`continue`・二重ループを使い、繰り返し計算と盤面の描画を行えるようにする。
- **新出用語・書き方**：`for (初期化; 条件; 更新)`、`while`、`do ... while`、`break`、`continue`、二重ループ、無限ループ。
- **基礎演習**：整数 `n` を読み、`1` から `n` の合計を出力する（`n <= 0` なら `0`）。
- **応用演習**：幅 `w`・高さ `h` を読み、外周が `#`・内側が `.` の `h` 行 `w` 列の盤面を出力する（`w <= 0 || h <= 0` は何も出力しない）。
- **採点観点（境界値含む）**：`1x1`（`#` のみ）、`2x2`（全部 `#`）、`5x3`（内側 `.` あり）、`0x3`（空出力）。
- **ありがちな間違い（2例）**：① `wrong_off_by_one.c`（`x <= w` で1列余計に出力→全盤面テスト失敗）② `wrong_infinite.c`（`while` の更新忘れ→無限ループでゲーム側タイムアウト）。
- **扱うエラー項目**：無限ループ、セミコロン不足、未初期化変数。

### 第2章 データとメモリ（`u02-data-memory`）

#### 09. 配列と境界（`c09-arrays-bounds`）
- **前提 / 可視化 / クイズ**：08 / **あり**（配列の連続配置と添字・仮番地） / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：1次元配列の宣言・初期化・添字 `0..n-1` の範囲管理と、境界外アクセスが未定義動作であることを理解する。
- **新出用語・書き方**：`int a[16] = {0};`、添字 `a[i]`、`sizeof(a) / sizeof(a[0])`、配列範囲外アクセス（UB）。
- **基礎演習**：件数 `n`（`1..16`）と `n` 個の整数を読み、最大値・最小値・合計を出力する。
- **応用演習**：件数 `n`（`0..16`）と座標列 `xs[16], ys[16]`、続けて検索座標 `(qx, qy)` を読み、一致する最初の添字（なければ `-1`）を出力する。
- **採点観点（境界値含む）**：`n=0`（`-1`）、`n=1`、先頭一致（`0`）、末尾一致（`n-1`）、重複時は先頭、最大 `n=16`。
- **ありがちな間違い（2例）**：① `wrong_oob.c`（`i <= n` まで走査→配列範囲外 UB・見張りで停止）② `wrong_last_match.c`（一致しても `break` せず最後の添字を返す→重複テスト失敗）。
- **扱うエラー項目**：配列の範囲外、未初期化変数、括弧（`[]`）。

#### 10. 文字列と終端文字（`c10-strings-null`）
- **前提 / 可視化 / クイズ**：09 / **あり**（`char` 配列と末尾 `'\0'` の位置） / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：C の文字列が `'\0'` で終わる `char` 配列であることを理解し、`fgets` と `<string.h>` で安全に文字列を読み比較できる（05 の入力処理の伏線回収1）。
- **新出用語・書き方**：`char buf[32]`、終端文字 `'\0'`、`fgets(buf, sizeof(buf), stdin)`、改行除去、`#include <string.h>`、`strlen`、`strcmp`。
- **基礎演習**：`fgets` で1行を読み末尾の `'\n'` を除いて `LEN=<長さ> TEXT=<文字列>\n` を出力する（空行は `LEN=0 TEXT=\n`）。
- **応用演習**：1行のコマンドを読み、末尾改行除去後に `strcmp` で `"up"`→`0`, `"down"`→`1`, `"left"`→`2`, `"right"`→`3`、その他→`-1` を出力する。
- **採点観点（境界値含む）**：4方向、空行、末尾改行なし EOF、大文字 `"UP"`（`-1`）、余分な空白 `"up "`（`-1`）、最大長付近の文字列。
- **ありがちな間違い（2例）**：① `wrong_keep_newline.c`（`'\n'` を消さずに `strcmp(buf, "up")`→全方向 `-1`）② `wrong_eq_str.c`（`buf == "up"` で比較→アドレス比較になり一致しない・警告）。
- **扱うエラー項目**：配列の範囲外、ヘッダー不足（`<string.h>`）、書式指定子。

#### 11. 二次元配列（`c11-2d-arrays`）
- **前提 / 可視化 / クイズ**：10 / **あり**（二次元配列の行優先配置と仮番地） / `predict_output`, `choice`, `fill_blank`, `reorder`
- **学習目標**：二次元配列 `grid[y][x]` の添字順とメモリ上の並びを理解し、盤面の近傍マスを安全に調べられるようにする。
- **新出用語・書き方**：`int grid[10][10]`、行優先（`[行 y][列 x]`）、盤面セル値（`0`:空 / `1`:壁）、境界チェック付き近傍走査。
- **基礎演習**：`h, w`（`1..10`）と `h×w` 個の `0/1` を読み、空きマス（`0`）の総数を出力する。
- **応用演習**：`h, w` と盤面 `grid[y][x]`、座標 `x, y` を読み、上下左右4近傍のうち盤面内かつ `grid[ny][nx] == 0` のマス数を出力する。
- **採点観点（境界値含む）**：四隅 `(0,0)`・`(w-1,h-1)`、辺上、四方壁（`0`）、四方空き（`4`）、`1x1` 盤面（`0`）、非正方形（`w != h` で `x/y` 取り違えを検出）。
- **ありがちな間違い（2例）**：① `wrong_xy_swap.c`（`grid[x][y]` と逆記→非正方形盤面で範囲外または誤答）② `wrong_no_bounds.c`（盤面外チェック前に `grid[ny][nx]` を読む→角テストで範囲外 UB・見張りで停止）。
- **扱うエラー項目**：配列の範囲外、未初期化変数、括弧。

#### 12. 関数と引数（`c12-functions-args`）
- **前提 / 可視化 / クイズ**：11 / **あり**（関数フレームの生成・値渡しコピー・`return` 消滅） / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：自作関数の定義・プロトタイプ宣言・値渡し・`return` を理解し、独立してテストできる部品関数を作れるようにする（**ここから別ファイルハーネス採点**）。
- **新出用語・書き方**：関数定義、プロトタイプ宣言、仮引数・実引数、値渡し、`void`、`return`、共通ヘッダー `#include "lesson_api.h"`。
- **基礎演習**：`int clamp_int(int v, int lo, int hi)` を実装する（`v < lo` なら `lo`、`v > hi` なら `hi`、それ以外は `v`）。
- **応用演習**：`int is_inside(int x, int y, int width, int height)`（盤面内なら `1`、外なら `0`）と `int manhattan_dist(int x1, int y1, int x2, int y2)` を実装する。
- **採点観点（境界値含む）**：`x=0`, `x=width-1`, `x=-1`, `x=width`, `width=0`, 同座標距離 `0`, 負座標間の距離（`abs` 相当の正値）。
- **ありがちな間違い（2例）**：① `wrong_no_return.c`（`else` 側の `return` 忘れ→警告・未定義動作・テスト失敗）② `wrong_signed_diff.c`（距離で絶対値を取らず負数を返す→逆順座標テスト失敗）。
- **扱うエラー項目**：関数宣言の不足、returnの誤り、型の不一致、リンクエラー。

#### 13. メモリと変数の寿命（`c13-memory-lifetime`）
- **前提 / 可視化 / クイズ**：12 / **あり**（スタックフレーム・ブロック寿命・静的領域の違い） / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：ブロックスコープ・自動変数の寿命・静的変数の違いを理解し、外部状態に依存しない安全な関数を設計できるようにする。
- **新出用語・書き方**：スコープ（ブロック／ファイル）、自動記憶域期間、静的記憶域期間（`static`）、変数の寿命、シャドーイング、純粋関数。
- **基礎演習**：`int apply_multiplier(int score, int combo)`（ローカル変数だけで計算し `combo <= 1` なら `score`、それ以外は `score * combo`）。
- **応用演習**：`int next_score(int current, int gained, int combo)`（`gained <= 0` なら `current`、正なら `current + gained * (combo > 0 ? combo : 1)`。`static` 変数を使わず連続呼び出しでも結果が独立する）。
- **採点観点（境界値含む）**：同じ引数の連続呼び出しで常に同結果（`static` 状態汚染の検出）、`combo=0`, `gained=0`, `gained<0`。
- **ありがちな間違い（2例）**：① `wrong_static_acc.c`（`static int total` に加算してしまい2回目以降のテストがずれる→連続呼び出しテスト失敗）② `wrong_out_of_scope.c`（`if` ブロック内の変数を外から参照→未宣言の変数コンパイルエラー）。
- **扱うエラー項目**：未宣言の変数、未初期化変数、returnの誤り。

#### 14. ポインタ入門（`c14-pointer-basics`）
- **前提 / 可視化 / クイズ**：13 / **あり**（仮番地・ポインタ矢印・`*p` による間接書き換え・(b)節の例） / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：アドレス `&`・ポインタ変数 `*`・間接参照・`NULL` チェックを理解し、ポインタ経由で呼び出し元の変数を安全に書き換えられるようにする。
- **新出用語・書き方**：`&`（アドレス演算子）、`int *p`、`*p`（間接参照）、`#include <stddef.h>`、`NULL`、NULL チェック、NULL 逆参照（UB）。
- **基礎演習**：`void swap_int(int *a, int *b)`（2変数の値を入れ替える。`a == NULL || b == NULL` なら何もしない）。
- **応用演習**：`int step_coord(int *x, int *y, int dir)`（`dir` `0..3` に応じて `*x` または `*y` を更新し `1` を返す。`NULL` または不正 `dir` のときは値を変えず `0` を返す）。
- **採点観点（境界値含む）**：4方向更新、`x == NULL`・`y == NULL` の安全処理、`a == b`（同一変数スワップ）、不正 `dir` 時の不変性。
- **ありがちな間違い（2例）**：① `wrong_no_null_check.c`（`NULL` 検査せず `*x` を参照→NULL テストで停止/UB）② `wrong_value_swap.c`（ポインタ変数自体を入れ替え `*a`/`*b` を書き換えない→呼び出し元不変で失敗）。
- **扱うエラー項目**：NULLポインタ、型の不一致、不正なメモリアクセス。

#### 15. ポインタと配列（`c15-pointers-arrays`）
- **前提 / 可視化 / クイズ**：14 / **あり**（配列先頭への矢印と `p + i` の移動） / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：配列とポインタの関係・`const` 修飾・配列長を引数で渡す理由を理解し、`strtol` と `endptr` で厳密な整数変換を自力実装する（05 の完全回収）。
- **新出用語・書き方**：配列のポインタ変換（decay）、`const int *arr, int len`、ポインタ演算 `p + i`、`#include <stdlib.h>`・`<limits.h>`・`<errno.h>`、`strtol(s, &end, 10)`。範囲外は `errno == ERANGE` と `INT_MIN`・`INT_MAX` との比較の両方で調べる（この環境の `long` は 4 バイトなので、比較だけでは見つからない）。
- **基礎演習**：`int sum_array(const int *arr, int len)`（`arr == NULL || len <= 0` なら `0`、元配列を変更しない）。
- **応用演習**：`int parse_int_strict(const char *text, int *out_value)`（`strtol` で10進整数を読み、空文字・末尾ゴミ（改行除く）・`INT_MIN..INT_MAX` 範囲外・`NULL` 引数は失敗として `0` を返し `*out_value` を変更しない。成功時のみ格納し `1`）。
- **採点観点（境界値含む）**：`"0"`, `"-42"`, `"2147483647"`, `"-2147483648"`, `"2147483648"`（失敗）, `"12abc"`（失敗）, `""`（失敗）, `"  15\n"`（成功）, `NULL`, 失敗時の `*out_value` 保護。
- **ありがちな間違い（2例）**：① `wrong_ignore_endptr.c`（`end` を見ず `"12abc"` を `12` で成功させる→末尾ゴミテスト失敗）② `wrong_no_range.c`（`errno == ERANGE` を確かめず、上限に丸められた値を成功として返す→`"2147483648"` テスト失敗）。
- **扱うエラー項目**：配列の範囲外、NULLポインタ、型の不一致、不正なメモリアクセス。

#### 16. 構造体（`c16-structs`）
- **前提 / 可視化 / クイズ**：15 / **あり**（構造体メンバの並びと仮番地） / `predict_output`, `choice`, `fill_blank`, `reorder`
- **学習目標**：関連するデータを `typedef struct` でまとめ、ドット演算子 `.`・値渡し／値返し・構造体配列を扱えるようにする。
- **新出用語・書き方**：`typedef struct { int x; int y; } Point;`、`.` 演算子、初期化子 `{ .x = 3, .y = 4 }`、構造体配列 `const Point *list`。
- **基礎演習**：`int points_equal(Point a, Point b)`（`a.x == b.x && a.y == b.y` なら `1`、違えば `0`）。
- **応用演習**：`Point next_point(Point p, int dir)` と `int find_point(const Point *list, int len, Point target)`（一致する先頭添字、なければ `-1`、`list == NULL || len <= 0` は `-1`）。
- **採点観点（境界値含む）**：4方向移動、負座標、`len=0`, `list==NULL`, 先頭・末尾一致、x のみ一致／y のみ一致の非一致。
- **ありがちな間違い（2例）**：① `wrong_only_x.c`（`a.x == b.x` しか比べない→同 x・異 y テスト失敗）② `wrong_no_semi_struct.c`（`struct` 定義末尾の `;` 忘れ→コンパイルエラー）。
- **扱うエラー項目**：セミコロン不足、型の不一致、未初期化変数。

#### 17. 構造体へのポインタ（`c17-struct-pointers`）
- **前提 / 可視化 / クイズ**：16 / **あり**（構造体ポインタ矢印と `->` 書き換え） / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：構造体ポインタとアロー演算子 `->`、`const` ポインタによる安全な参照渡しを使い分けられるようにする。
- **新出用語・書き方**：`Point *p`、`p->x`（`(*p).x`）、`const BoardSummary *s`、構造体ポインタの `NULL` ガード。
- **基礎演習**：`void shift_point(Point *p, int dx, int dy)`（`p != NULL` のとき `p->x += dx; p->y += dy;`）。
- **応用演習**：`BoardSummary { int width, height, score, alive; }` に対し、`void add_pickup_score(BoardSummary *s, int points)`（`s != NULL && s->alive && points > 0` のみ加算）と `int summary_contains(const BoardSummary *s, Point p)` を実装する。
- **採点観点（境界値含む）**：`s == NULL`、`alive == 0`、`points <= 0`、盤面四隅と境界外、`const` 引数不変。
- **ありがちな間違い（2例）**：① `wrong_dot_on_ptr.c`（`s.score` と書きコンパイルエラー）② `wrong_dead_add.c`（`alive == 0` でもスコア加算→ゲームオーバー後テスト失敗）。
- **扱うエラー項目**：NULLポインタ、型の不一致、不正なメモリアクセス。

#### 18. 動的メモリ管理（`c18-dynamic-memory`）
- **前提 / 可視化 / クイズ**：17 / **あり**（スタック→ヒープの矢印・確保/再確保/解放・リーク/ダングリング） / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：`malloc`・`realloc`・`free` の所有権と寿命を理解し、確保失敗・メモリリーク・二重解放・解放後使用を防げるようにする。
- **新出用語・書き方**：ヒープ、`malloc`、`calloc`、`realloc`、`free`、`sizeof(*p)`、メモリリーク、二重解放（UB）、解放後使用（UB）、解放後の `NULL` 代入。
- **基礎演習**：`int *alloc_filled(int len, int value)`（`len <= 0` または確保失敗時は `NULL`、成功時は全要素 `value` の動的配列を返す）。
- **応用演習**：可変長配列 `PointList { Point *data; int len; int cap; }` の `point_list_init`・`point_list_push`（満杯時に一時ポインタで `realloc` 拡張）・`point_list_free`（`free` 後 `data=NULL, len=0, cap=0` で二重呼び出し安全）を実装する。
- **採点観点（境界値含む）**：`len=0`/`cap<=0`、拡張境界（`cap` 超過時の全要素保持）、`free` 2回呼び出し安全、リーク 0（サニタイザ／ラッパー検証）。
- **ありがちな間違い（2例）**：① `wrong_no_null_after_free.c`（`free` 後に `data = NULL` せず2回目の `point_list_free` で二重解放→見張りで停止）② `wrong_size_bytes.c`（`malloc(len)` と書き `sizeof(int)` 掛け忘れ→範囲外書き込み・見張りで停止）。
- **扱うエラー項目**：メモリリーク、二重解放、不正なメモリアクセス、NULLポインタ、ヘッダー不足（`<stdlib.h>`）。

### 第3章 ゲーム制作（`u03-game-dev`）

> 第3〜4章では共通ヘッダー `game_types.h`（`Direction`, `Point`, `GameState`, `MAX_CELLS = 300`, `KEY_*` 定数）を共有する。`GameState` には障害物の配列も初めから入れる。関数ごとの採点は採点側の C ファイルで行う。ゲーム画面と通し採点（25・29・30 課）は `SnakeSim` が盤面を進め、教材が用意する短い `update` から `choose_ai_dir` などを呼ぶ。19〜25課で遊べるゲーム本体、26〜30課で自動操作 AI を組み立てる。

#### 19. ゲーム状態管理（`c19-game-state`）
- **前提 / 可視化 / クイズ**：18 / **あり**（`GameState` 構造体と `body[]` 初期配置） / `predict_output`, `choice`, `fill_blank`, `reorder`
- **学習目標**：盤面・体・向き・エサ・スコア・終了フラグを `GameState` 構造体で一元管理し、すべてのメンバを不変条件を満たす初期状態へ設定できるようにする。
- **新出用語・書き方**：`GameState` 構造体、状態初期化、不変条件（`1 <= length <= MAX_CELLS`、頭 `body[0]`）。
- **基礎演習**：`int init_game(GameState *g, int width, int height)`（`width >= 4 && height >= 3 && width * height <= MAX_CELLS` で中央右向き長さ3・`score=0, ticks=0, game_over=0` に初期化し `1`、不正引数・`NULL` は `0`）。
- **応用演習**：`int validate_game_state(const GameState *g)`（`NULL` なし、盤面サイズ妥当、`body[0..length-1]` がすべて盤面内かつ重複なしなら `1`、違反なら `0`）。
- **採点観点（境界値含む）**：最小サイズ `4x3`、`3x3`（拒否）、`width*height > MAX_CELLS`（拒否）、`NULL`、全メンバ初期化漏れなし。
- **ありがちな間違い（2例）**：① `wrong_uninit_gameover.c`（`g->game_over = 0` を忘れ不定値→初期化テスト失敗）② `wrong_body_dir.c`（右向きなのに体を頭より右に配置→次の移動で即衝突・初期座標テスト失敗）。
- **扱うエラー項目**：NULLポインタ、未初期化変数、配列の範囲外。

#### 20. 移動処理（`c20-movement`）
- **前提 / 可視化 / クイズ**：19 / **あり**（`body[]` の末尾→先頭シフト） / `predict_output`, `choice`, `fill_blank`, `reorder`
- **学習目標**：体の各節を尻尾側から順に1つ後ろへずらし、新しい頭を `body[0]` に置く移動処理を正しく実装できるようにする。
- **新出用語・書き方**：逆順ループによる配列シフト、頭と尻尾の更新。
- **基礎演習**：`Point compute_next_head(Point head, Direction dir)`（4方向へ1マス進んだ座標を返す）。
- **応用演習**：`void advance_body(GameState *g)`（現在の `g->dir` に1マス移動し `body[0..length-1]` を更新。`g == NULL || g->length <= 0` は何もしない）。
- **採点観点（境界値含む）**：`length = 1`, `length = 3`, 曲がった直後の L 字型の体、4方向、`NULL`、`length = 0`。
- **ありがちな間違い（2例）**：① `wrong_forward_shift.c`（`i = 1` から前向きにコピーし全節が `body[0]` になる→長さ3テスト失敗）② `wrong_oob_shift.c`（`i = g->length` から始めて `body[length]` へ書き込み→境界外テスト失敗）。
- **扱うエラー項目**：配列の範囲外、NULLポインタ。

#### 21. キー入力（`c21-key-input`）
- **前提 / 可視化 / クイズ**：20 / なし / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：キー入力定数を方向へ変換し、体長2以上のときに180度逆走を無視する入力制御を実装できるようにする。
- **新出用語・書き方**：`KEY_NONE / KEY_UP / KEY_DOWN / KEY_LEFT / KEY_RIGHT`、逆走判定、入力の正規化。
- **基礎演習**：`int is_opposite_dir(Direction a, Direction b)`（上⇔下、左⇔右なら `1`、それ以外は `0`）。
- **応用演習**：`void apply_input(GameState *g, int key)`（有効キーで、かつ `g->length < 2` または逆走でない場合のみ `g->dir` を変更。`KEY_NONE`・未知キー・`NULL` は変更しない）。
- **採点観点（境界値含む）**：`length=1` での逆方向許可、`length=2` での逆方向拒否、90度方向転換、`KEY_NONE`、未知キー `99`。
- **ありがちな間違い（2例）**：① `wrong_allow_reverse.c`（逆走チェックがなく `length=3` で真逆を向く→逆走拒否テスト失敗）② `wrong_block_len1.c`（`length == 1` でも逆方向を拒否→長さ1テスト失敗）。
- **扱うエラー項目**：NULLポインタ、型の不一致、波括弧。

#### 22. 壁との衝突判定（`c22-wall-collision`）
- **前提 / 可視化 / クイズ**：21 / なし / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：移動前に次の頭座標が盤面の外に出るかを正確に判定し、盤面配列の境界外参照を未然に防げるようにする。
- **新出用語・書き方**：先読み座標判定、境界条件 `0` と `width - 1` / `height - 1`。
- **基礎演習**：`int is_wall_collision(Point p, int width, int height)`（盤面外なら `1`、盤面内なら `0`）。
- **応用演習**：`int will_hit_wall(const GameState *g)`（現在位置から `g->dir` へ1マス進んだ先が壁なら `1`、盤面内なら `0`。`g == NULL || g->length <= 0` は `1`）。
- **採点観点（境界値含む）**：左端 `x=0` で左/上、右端 `x=width-1` で右/下、上端 `y=0` で上、下端 `y=height-1` で下、`g` 不変。
- **ありがちな間違い（2例）**：① `wrong_off_by_one_wall.c`（`p.x > width` と書き `x == width` を安全と誤認→右端テスト失敗）② `wrong_check_current.c`（次頭でなく現在の `body[0]` を判定→端からの壁衝突テスト失敗）。
- **扱うエラー項目**：配列の範囲外、returnの誤り、括弧。

#### 23. 自分との衝突判定（`c23-self-collision`）
- **前提 / 可視化 / クイズ**：22 / **あり**（`body[]` の検査範囲と尻尾抜け） / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：次の頭座標が自分の体と重なるかを判定でき、移動時に尻尾が空くケースと成長時に残るケースの違いを正確に実装する。
- **新出用語・書き方**：尻尾抜け（`ignore_tail`）、検査上限 `length - 1` vs `length`。
- **基礎演習**：`int body_contains(const GameState *g, Point p, int ignore_tail)`（`g->body` に `p` が含まれるか判定。`ignore_tail != 0` なら末尾1節を除く）。
- **応用演習**：`int will_hit_self(const GameState *g, Point next_head, int will_grow)`（`will_grow == 0` なら尻尾を除外、`will_grow != 0` なら全節を検査）。
- **採点観点（境界値含む）**：`length=1`、`length=2`、尻尾座標への進入（`will_grow=0`→`0`、`will_grow=1`→`1`）、中間節への衝突、`NULL`、`g` 不変。
- **ありがちな間違い（2例）**：① `wrong_always_check_tail.c`（`will_grow=0` でも尻尾まで検査→尻尾追いテスト失敗）② `wrong_skip_head.c`（`i = 1` から始めてしまい、成長時の特殊配置や共通判定で `body[0]` を見落とす→基礎テスト失敗）。
- **扱うエラー項目**：配列の範囲外、NULLポインタ。

#### 24. エサと成長処理（`c24-food-growth`）
- **前提 / 可視化 / クイズ**：23 / **あり**（成長時の `length` 増加と末尾セル追加） / `predict_output`, `choice`, `fill_blank`, `reorder`
- **学習目標**：エサの取得に伴う体の成長（尻尾を残して `length++`）と、体と重ならない空きマスへの次エサ配置を安全に実装できるようにする。
- **新出用語・書き方**：成長処理、上限ガード（`MAX_CELLS`・`width * height`）、決定的な候補列によるエサ再配置、盤面満杯判定。
- **基礎演習**：`int move_with_growth(GameState *g, Point next_head)`（`next_head` が `g->food` と一致すれば成長して `1`、違えば通常移動して `0`。`length >= MAX_CELLS` 時は増やさない）。
- **応用演習**：`int place_food_from_candidates(GameState *g, const Point *cands, int count)`（候補列の先頭から盤面内かつ体と重ならない最初のマスを `g->food` にして `1`、見つからなければ `0`）。
- **採点観点（境界値含む）**：成長直後の体長と尻尾座標、通常移動での体長維持、`length == MAX_CELLS` 境界、体と重なる候補スキップ、候補全滅（`0`）。
- **ありがちな間違い（2例）**：① `wrong_grow_overwrite.c`（成長時に旧尻尾を保存せずシフトして末尾が欠落→成長テスト失敗）② `wrong_food_on_body.c`（体との重複確認をせず候補先頭を置く→重複スキップテスト失敗）。
- **扱うエラー項目**：配列の範囲外、NULLポインタ、無限ループ。

#### 25. スコア管理（`c25-score-management`）
- **前提 / 可視化 / クイズ**：24 / なし（ゲーム画面1ステップ確認） / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：入力・衝突・移動・成長・スコア加算（オーバーフロー防止）・ティック更新を `step_game` に統合し、**遊べる基本ゲームを完成させる**（`game_mode: true`）。
- **新出用語・書き方**：オーバーフロー安全な加算（`max_score - current < delta`）、1ティック更新パイプライン、`game_mode`。
- **基礎演習**：`int add_score_clamped(int current, int delta, int max_score)`（`delta <= 0` は変化なし、上限超過は `max_score` に収め符号付きオーバーフローを起こさない）。
- **応用演習**：`int step_game(GameState *g, int key)`（`game_over` 済みなら `0`。入力反映→次頭計算→壁/自己衝突なら `game_over=1, ticks++` で `0`→移動/成長・エサ取得時 `+10` 点・`ticks++` で `1`）。
- **採点観点（境界値含む）**：`INT_MAX` 付近の加算（UB なし）、ゲームオーバー後の再呼び出し不変、エサ取得と通常移動、壁衝突時の体不変、通しテスト（キー操作でエサ2個取得）。
- **ありがちな間違い（2例）**：① `wrong_overflow_add.c`（`current + delta > max_score` と先に足して符号付きオーバーフロー→UBSan/大値テスト失敗）② `wrong_move_on_hit.c`（壁衝突時に体を動かしてから `game_over=1`→衝突後座標テスト失敗）。
- **扱うエラー項目**：整数オーバーフロー、NULLポインタ、returnの誤り。

### 第4章 アルゴリズムと完成（`u04-algorithms-final`）

#### 26. 安全な方向の探索（`c26-safe-directions`）
- **前提 / 可視化 / クイズ**：25 / なし / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：元の `GameState` を書き換えずに4方向の安全性を判定し、安全な候補から距離基準で選ぶ基礎 AI を実装できるようにする。
- **新出用語・書き方**：方向配列テーブル、`const GameState *` 不変アクセス、出力配列引数と件数返し、貪欲法（マンハッタン距離）とその弱点。
- **基礎演習**：`int list_safe_directions(const GameState *g, Direction *out, int max_out)`（逆走・壁・自己衝突を除いた安全方向を最大 `max_out` 個書き込み件数を返す）。
- **応用演習**：`Direction choose_greedy_dir(const GameState *g)`（安全方向から `g->food` へのマンハッタン距離最小の方向を返す。安全方向が0個なら `g->dir`）。
- **採点観点（境界値含む）**：安全方向 0/1/3 個、`max_out < 安全件数` の切り詰め（配列外書込禁止）、`out == NULL`、`g` 不変、尻尾抜け許可の安全判定。
- **ありがちな間違い（2例）**：① `wrong_ignore_max_out.c`（`max_out` を無視して書き込み→配列範囲外 UB・見張りで停止）② `wrong_no_reverse_filter.c`（長さ3で逆方向を安全に含める→逆走テスト失敗）。
- **扱うエラー項目**：配列の範囲外、NULLポインタ、型の不一致。

#### 27. キューの実装（`c27-queue-implementation`）
- **前提 / 可視化 / クイズ**：26 / **あり**（リングバッファの `head`/`tail` 折り返しとヒープ確保/解放） / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：幅優先探索に使う FIFO キューを動的リングバッファで実装し、境界（空・満杯・折り返し）とメモリ管理を両立できるようにする。
- **新出用語・書き方**：キュー（FIFO）、リングバッファ（`(idx + 1) % cap`）、`PointQueue { Point *data; int head, tail, count, cap; }`。
- **基礎演習**：`int queue_init(PointQueue *q, int cap)`（`cap <= 0` は `0`）、`void queue_free(PointQueue *q)`、`int queue_is_empty(const PointQueue *q)`。
- **応用演習**：`int queue_push(PointQueue *q, Point p)`（満杯時 `0`）と `int queue_pop(PointQueue *q, Point *out)`（空時 `0` で `*out` 不変）。折り返しを正しく処理する。
- **採点観点（境界値含む）**：`cap=0`（ゼロ除算防止）、`cap=1`、満杯への `push`、空からの `pop`、`cap` 回以上の push/pop 交互実行による複数周回、リーク 0・二重解放安全。
- **ありがちな間違い（2例）**：① `wrong_no_wrap.c`（`tail++` のみで `% cap` 忘れ→周回テストで範囲外 UB・見張りで停止）② `wrong_lifo.c`（末尾から取り出しスタック化→FIFO 順序テスト失敗）。
- **扱うエラー項目**：メモリリーク、二重解放、配列の範囲外、ゼロ除算。

#### 28. 幅優先探索（`c28-bfs`）
- **前提 / 可視化 / クイズ**：27 / **あり**（キュー入出力と `visited`/`dist` の波紋広がり） / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：自作 `PointQueue` と `visited`/`dist` 配列を使い、壁や体を回り込む最短手数と到達可能マス数を正確に求められるようにする。
- **新出用語・書き方**：幅優先探索（BFS）、訪問済み配列 `visited`、距離配列 `dist`、キュー投入時マークの原則、早期 `return` 時の `queue_free`。
- **基礎演習**：`int bfs_distance(const GameState *g, Point start, Point goal, int ignore_tail)`（到達不能 `-1`、同座標 `0`、`start` が体上でも出発可能）。
- **応用演習**：`int bfs_reachable_area(const GameState *g, Point start, int ignore_tail)`（`start` から到達可能なマス数を返す。すべての出口で `queue_free` 漏れなし）。
- **採点観点（境界値含む）**：`start == goal`（`0`）、壁回り込み、到達不能（`-1`）、出発点が体上、閉鎖空間（面積 `1`）、リーク 0、`g` 不変。
- **ありがちな間違い（2例）**：① `wrong_leak_early_return.c`（ゴール到達時に `queue_free` せず `return`→メモリリーク検出で失敗）② `wrong_mark_on_pop.c`（取り出し時に `visited` を立てキューが溢れる／二重訪問→満杯・手数テスト失敗）。
- **扱うエラー項目**：メモリリーク、無限ループ、配列の範囲外、未初期化変数。

#### 29. 自動操作AI（`c29-auto-ai`）
- **前提 / 可視化 / クイズ**：28 / なし（ゲーム画面1ステップ確認） / `predict_output`, `choice`, `fill_blank`, `error_cause`
- **学習目標**：1手先を構造体コピーでシミュレーションし、BFS の到達可能面積・尻尾到達性・最短距離を組み合わせて行き止まりを避ける AI を作る（`game_mode: true`）。
- **新出用語・書き方**：構造体コピーによる非破壊先読み（`GameState next = *g;`）、安全優先評価、エサ到達不能時のフォールバック。
- **基礎演習**：`int can_reach_tail_after(const GameState *g, Direction dir)`（`dir` へ1手進んだ仮状態から尻尾へ BFS で到達できるか判定、元の `g` 不変）。
- **応用演習**：`Direction choose_ai_dir(const GameState *g)`（安全方向から「尻尾へ到達可能か／到達面積 >= 体長」→「エサへの最短手数」→「到達面積最大」の順で選択。エサ到達不能時は安全方向で面積最大を選ぶ）。
- **採点観点（境界値含む）**：行き止まり内のエサを回避、エサが孤立した盤面での退避、標準盤面の通しテスト（既定シードで無衝突・規定エサ数取得）、リーク 0、ティック制限時間内、`g` 不変。
- **ありがちな間違い（2例）**：① `wrong_greedy_trap.c`（距離だけ見て行き止まりのエサに入る→袋小路テスト失敗）② `wrong_no_fallback.c`（エサ到達不能時に全候補を捨てて壁へ進む→孤立エサテスト失敗）。
- **扱うエラー項目**：メモリリーク、無限ループ（ティックタイムアウト）、配列の範囲外、NULLポインタ。

#### 30. 卒業制作（`c30-capstone`）
- **前提 / 可視化 / クイズ**：29 / なし（ゲーム画面での実プレイ＆検証） / `choice`, `predict_output`, `error_cause`
- **学習目標**：全30課で学んだ C17 の文法・メモリ管理・構造体・BFS を統合し、複数条件の盤面で安定して動き続ける完成版 AI を仕上げる（`game_mode: true`）。
- **新出用語・書き方**：新文法なし。評価構造体 `MoveEval` による役割分割、複数盤面・制限時間・リーク0の総合検証。
- **基礎演習**：`MoveEval evaluate_direction(const GameState *g, Direction dir)`（`safe`, `tail_ok`, `food_dist`, `area` の4項目を計算して返す、元の `g` 不変）。
- **応用演習**：完成版 `Direction choose_final_dir(const GameState *g)`（標準盤面・障害物盤面・狭盤面の全通しテストで規定個数のエサを無衝突で取得し、メモリリーク 0・ティック制限時間内を達成）。
- **採点観点（境界値含む）**：袋小路回避、孤立エサ退避、狭盤面（例：`10x8`）、障害物盤面、複数シード通しテスト、全ケースでリーク 0・UB 0・元状態不変。
- **ありがちな間違い（2例）**：① `wrong_area_only.c`（広い場所を回るだけでエサを取りに行かない→通しエサ数テスト失敗）② `wrong_slow_ai.c`（不要な全探索でティック制限時間を超過→タイムアウト失敗）。
- **扱うエラー項目**：メモリリーク、二重解放、無限ループ（タイムアウト）、配列の範囲外、リンクエラー。

---

## 3. (a) エラー学習 19 項目の分類と対応レッスン

C言語はコンパイル・リンク・実行・サニタイザ・ゲーム制限の複数段階で失敗が起きる。以下の6分類を用いる：
- **コンパイルエラー**：文法違反・型制約違反などで翻訳が止まる。
- **警告**：コンパイルは通る場合があるが危険な書き方（学習では `-Wall -Wextra -Wformat` 等で表示、一部は `-Werror` 化の要否を判断）。
- **リンクエラー**：翻訳単位の結合時にシンボル未定義・多重定義で止まる。
- **実行時に止まるもの**：wasm の範囲外検査や見張り（UBSan と自作の検査）により実行中に停止するもの。
- **未定義動作（UB）**：C17 規格上、結果が保証されない操作。サニタイザ無しでは偶然動く場合があるため、解説では必ず規格と実装例を分ける。
- **ゲーム側の制限**：タイムアウト・メモリ上限・出力上限・禁止 API・採点ルール違反など、C 言語ではなくランナー側の制限。

> **注記**：実際の診断メッセージは [c_language_design.md](c_language_design.md) の 4.3 に載せた。`errors.json` の `patterns` は段階 11-D で、実際の出力から作る。

| # | エラー項目 | 主分類 | 規格・検出の補足（C17 準拠） | 主に扱うレッスン |
|---|---|---|---|---|---|
| 1 | セミコロン不足 | コンパイルエラー | 文・宣言・`struct`/`enum` 末尾の `;` 欠落。次行で報告されることが多い | 01, 02, 06, 07, 08, 16 |
| 2 | 括弧（`()` / `[]`） | コンパイルエラー | 開閉不一致・演算順序誤り | 02, 04, 06, 09, 11, 22 |
| 3 | 波括弧（`{}`） | コンパイルエラー | 関数・ブロックの開閉不一致。ファイル末尾で報告されやすい | 01, 06, 07, 21 |
| 4 | 未宣言の変数 | コンパイルエラー | つづり誤り・スコープ外参照・宣言前使用 | 03, 05, 07, 13 |
| 5 | 型の不一致 | コンパイルエラー／警告 | 互換性のないポインタ・構造体代入はエラー／縮小変換や符号違い等は警告 | 03, 05, 12, 14, 15, 16, 17, 21, 26 |
| 6 | 関数宣言の不足 | コンパイルエラー（一部環境で警告） | C17 では暗黙の関数宣言は無効。プロトタイプ不足・定義順誤り | 12 |
| 7 | ヘッダー不足 | コンパイルエラー（状況によりリンクエラー） | 標準関数・型・マクロの宣言欠落（`stdio.h`, `stdbool.h`, `string.h`, `stdlib.h`, `gc_io.h`） | 01, 05, 06, 10, 18 |
| 8 | returnの誤り | コンパイルエラー／警告／未定義動作 | `void` 関数で値を返すのはエラー。非 `void` で `return` 漏れし呼出側が値を使うと UB（`-Wreturn-type` で警告） | 01, 12, 13, 22, 25 |
| 9 | 書式指定子 | 未定義動作＋警告 | C17 規格上 `printf` の型不一致・引数不足は UB。`-Wformat` でコンパイル時に警告検出 | 02, 03, 04, 10 |
| 10 | 配列の範囲外 | 未定義動作＋実行時に止まるもの | 規格上 UB。見張りが見つけると停止、無効時は他変数破壊や見かけ上動作もあり得る | 09, 10, 11, 15, 19, 20, 22, 23, 24, 26〜30 |
| 11 | 未初期化変数 | 未定義動作＋警告 | 自動変数の初期値は不定。読み取りは UB になり得る。`-Wuninitialized` で検出（実行時停止しない例もある） | 03, 08, 09, 11, 13, 16, 19, 28 |
| 12 | NULLポインタ | 未定義動作＋実行時に止まるもの | `NULL` 逆参照は規格上 UB。多くの OS では異常終了、この環境では見張りで停止 | 14, 15, 17, 18〜21, 23〜26, 29 |
| 13 | 不正なメモリアクセス | 未定義動作＋実行時に止まるもの | 未初期化ポインタ・解放後使用（UAF）・ダングリング参照は UB。見張りや範囲外検査で停止 | 14, 15, 17, 18 |
| 14 | メモリリーク | 実行時に止まるもの／ゲーム側の制限 | C17 規格上の UB ではない。自作の見張りで検出、大量リークはメモリ上限超過 | 18, 27, 28, 29, 30 |
| 15 | 二重解放 | 未定義動作＋実行時に止まるもの | 同一領域への2回目の `free` は UB（`free(NULL)` は規格上安全）。見張りで停止 | 18, 27, 30 |
| 16 | ゼロ除算 | 未定義動作＋実行時に止まるもの | 整数の `/ 0`, `% 0` は UB（一般的環境で SIGFPE/UBSan 停止）。浮動小数点の `/ 0.0` は IEEE 754 処理系で無限大/NaN | 04, 27 |
| 17 | 整数オーバーフロー | 未定義動作＋実行時に止まるもの | 符号付きは UB（UBSan で停止。サニタイザ無しで折り返す実装も多いが保証なし）。符号なしは剰余折り返しが規格定義 | 04, 05, 25 |
| 18 | 無限ループ | ゲーム側の制限 | ランナーのウォールクロック／CPU 時間／出力上限で強制終了 | 08, 24, 28, 29, 30 |
| 19 | リンクエラー | リンクエラー | `main` 不足、宣言済み関数の本体未定義、シンボル多重定義、必須関数名不一致 | 01, 12, 30 |

---

## 4. (b) メモリ可視化の状態遷移データ（JSON 案）とポインタ入門の例

### 4.1 設計方針とスキーマ概要
- **仮番地の明示**：トップレベルに `address_mode: "virtual"` と画面表示用ラベル `address_notice` を必須項目として持たせ、学習者が「実際の実行番地」と誤解しないようにする。
- **対応する構造**：
  - `frames[]`：関数の枠（コールスタック）。`frame_id`, `function`, `depth`, `status`（`"active"` / `"returning"`）, `items[]`。
  - `items[]` の `kind`：
    - `"scalar"`：通常変数（`id`, `name`, `type`, `addr`, `value`, `initialized`）
    - `"array"`：配列（`id`, `name`, `elem_type`, `addr`, `length`, `elements: [{index, addr, value, initialized}]`。二次元配列は `dims: [rows, cols]` を付与）
    - `"struct"`：構造体（`id`, `name`, `type`, `addr`, `fields: [{name, type, offset, addr, value, initialized}]`）
    - `"pointer"`：ポインタ変数（`id`, `name`, `type`, `addr`, `value`（指す仮番地または `"NULL"`）, `state`: `"valid"|"null"|"dangling"|"uninitialized"`）
  - `arrows[]`：ポインタの矢印一覧（`from_id`, `to_id`, `to_addr`, `state`）。描画側が矢印色（有効／NULL／ダングリング）を統一表示できる。
  - `heap[]`：動的確保ブロック（`block_id`, `addr`, `size`, `status`: `"allocated"|"freed"|"leaked"`, `elem_type`, `elements[]`）。
  - `static_vars[]`：静的・グローバル変数（`items[]` と同形式、寿命がプログラム終了までであることを視覚的に分離）。
  - `steps[]`：1ステップごとの `step`, `line`, `explanation`（日本語説明）, `changes[]`（`op`: `"declare"|"write"|"call"|"return"|"alloc"|"free"|"leak"`, `target`, `before`, `after`）, `frames`, `static_vars`, `heap`, `arrows`, `stdout`。

### 4.2 ポインタ入門（`c14-pointer-basics`）の具体例
対象コードの中心の 4 行（実際の教材では、`#include` と `main` を含む、そのまま動くソースを付ける。この例は行4の出力のステップを省いている）：
```c
int x = 10;        // 行1
int *p = &x;       // 行2
*p = 20;           // 行3
printf("%d\n", x); // 行4
```

```json
{
  "schema_version": 1,
  "lesson_id": "c14-pointer-basics",
  "address_mode": "virtual",
  "address_notice": "表示されている番地（0x1000 など）は学習用の仮の番地です。実際の環境での番地とは異なります。",
  "code": "int x = 10;\nint *p = &x;\n*p = 20;\nprintf(\"%d\\n\", x);\n",
  "steps": [
    {
      "step": 1,
      "line": 1,
      "explanation": "main の枠に int 型の変数 x を作り、仮の番地 0x1000 に 10 を入れました。",
      "changes": [{"op": "declare", "target": "main.x", "before": null, "after": "10"}],
      "frames": [{
        "frame_id": "f0", "function": "main", "depth": 0, "status": "active",
        "items": [{"id": "main.x", "kind": "scalar", "name": "x", "type": "int", "addr": "0x1000", "value": "10", "initialized": true}]
      }],
      "static_vars": [], "heap": [], "arrows": [], "stdout": ""
    },
    {
      "step": 2,
      "line": 2,
      "explanation": "ポインタ変数 p を作り、&x で取り出した x の仮の番地 0x1000 を入れました。p から x へ矢印が張られます。",
      "changes": [{"op": "declare", "target": "main.p", "before": null, "after": "0x1000"}],
      "frames": [{
        "frame_id": "f0", "function": "main", "depth": 0, "status": "active",
        "items": [
          {"id": "main.x", "kind": "scalar", "name": "x", "type": "int", "addr": "0x1000", "value": "10", "initialized": true},
          {"id": "main.p", "kind": "pointer", "name": "p", "type": "int *", "addr": "0x1008", "value": "0x1000", "state": "valid"}
        ]
      }],
      "static_vars": [], "heap": [],
      "arrows": [{"from_id": "main.p", "to_id": "main.x", "to_addr": "0x1000", "state": "valid"}],
      "stdout": ""
    },
    {
      "step": 3,
      "line": 3,
      "explanation": "*p = 20 で矢印の先（0x1000）を書き換えたため、変数 x の値が 10 から 20 に変わりました。p の番地は変わりません。",
      "changes": [{"op": "write", "target": "main.x", "before": "10", "after": "20"}],
      "frames": [{
        "frame_id": "f0", "function": "main", "depth": 0, "status": "active",
        "items": [
          {"id": "main.x", "kind": "scalar", "name": "x", "type": "int", "addr": "0x1000", "value": "20", "initialized": true},
          {"id": "main.p", "kind": "pointer", "name": "p", "type": "int *", "addr": "0x1008", "value": "0x1000", "state": "valid"}
        ]
      }],
      "static_vars": [], "heap": [],
      "arrows": [{"from_id": "main.p", "to_id": "main.x", "to_addr": "0x1000", "state": "valid"}],
      "stdout": ""
    }
  ]
}
```
> 可視化データは教材の JSON に書き、検証ツールで実際の実行結果と比べる（[c_language_design.md](c_language_design.md) の 8章）。

---

## 5. (c) 関数・配列・構造体・引数の変更を採点する方法と弱点

### 5.1 採点方式の案（別ファイルハーネス結合方式）
- **01〜11課（`main` のみ）**：プレイヤーの `player.c`（数値入力を使う 05〜09・11 課は `gc_io.c` を結合）をそのままコンパイル・実行し、既存の `stdout` 比較と同じく `stdin` を与えて標準出力を正規化比較する。
- **12〜30課（関数・配列・構造体・ゲーム）**：
  1. レッスンごとに共通ヘッダー `lesson_api.h`（構造体・`enum`・要求関数のプロトタイプ）と、採点用 `main` を持つ `harness.c` を教材側（またはランナー生成）に用意する。
  2. `player.c` と `harness.c` を**別々の翻訳単位としてコンパイルしリンク**する（ケースごとに新しく起動し、そのケースの入力だけを渡す。正しい答えや、ほかの隠しテストは入れない）。
  3. 対象ごとの検証方法：
     - **関数**：`harness.c` から対象関数を呼び、戻り値を期待値と比較。
     - **配列**：入力配列の前後にガード値（カナリア）を配置し、呼び出し後にガード値不変を確認。`const` 配列は事前コピーと全要素比較（Python の `keep_args` 相当）。
     - **構造体**：共有ヘッダーの型を使い、戻り値や更新後構造体を**メンバ単位で比較**する（`memcmp` はパディングバイトの不定値で誤判定するため使わない）。不変性検査も事前コピーとメンバ単位比較。
     - **ポインタ経由の引数変更**：呼び出し前に出力先へ番兵値を入れ、成功時は期待値への更新、失敗時（`NULL` や不正引数）は番兵値が不変であることを検証。
     - **動的メモリ（18, 27〜30）**：リンク時ラッパー（`malloc`/`realloc`/`free` の見張り）で確保数＝解放数・リーク 0・二重解放 0・確保失敗時の安全処理を確認。
     - **ゲーム通し採点（25, 29, 30）**：今の `SnakeSim` が盤面を進め、毎ティック `update` を呼んで、無衝突・取得エサ数・制限時間を確かめる。

### 5.2 弱点・リスクと緩和策
1. **`main` 関数の衝突**：プレイヤーの `main.c` にはいつも `main` があるので、そのままでは採点側の `main` と重なる。
   - *緩和策*：採点のときだけ、プレイヤーの `main` を別名にしてコンパイルする。「実行」ではプレイヤーの `main` がそのまま動く。
2. **同一プロセス内でのハーネス破壊・結果偽装**：C はメモリ保護がプロセス単位のため、プレイヤーの配列範囲外書き込みが `harness.c` の判定変数を壊したり、`exit(0)` や `stdout` 出力で合格を偽装したりできる。
   - *緩和策*：ケースごとに新しく起動し、結果は標準出力と別の出口から返す。比較は隔離の外で行う（[c_language_design.md](c_language_design.md) の 7章）。
3. **グローバル変数・`static` 変数の持ち越し**：1プロセスで複数ケースを連続実行すると状態が汚染される。
   - *緩和策*：ケースごとに新しく起動する（13課の `static` 汚染検出ケースだけは同一プロセス内で2回連続呼び出しを行う）。
4. **型定義・マクロの食い違い**：プレイヤーが `lesson_api.h` を `#include` せず独自に構造体を再定義すると ABI 不一致が起きる。
   - *緩和策*：`starter.c` に `#include "lesson_api.h"` を記載し、ビルド時に `-I` で教材ヘッダーのみ解決する（翻訳単位分離により `player.c` 内の `#define` は `harness.c` へ漏れない）。
5. **未定義動作の見逃し**：見張りなしでは、配列範囲外などが偶然テストに通る場合がある。
   - *緩和策*：UBSan と自作の確保・読み書きの見張りを使う（実験済み。未初期化変数だけは警告で知らせる）。
6. **コンパイル時間・配布サイズ・ブラウザー版制約**：[c_language_design.md](c_language_design.md) の 4章と 9章に測定値がある。

---

## 6. 決めたこと

判断が要る点は [c_language_design.md](c_language_design.md) の 5.4・7章・11章で決めた。未確認の点は同じ文書の 12章にある。
