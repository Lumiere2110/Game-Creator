# 作業表

同じファイルを2つの担当に渡さない。状態：作業中 → 確認中 → 取り込み済み。

## 2027-01-01：教材・文書・画面の確認

| 番号 | 担当 | 仕事 | 変えてよいファイル | 状態 |
|---|---|---|---|---|
| A1 | Gemini | スネーク 20 レッスンの確認 | `content/curriculum/python/snake/` | 取り込み済み（PR 17） |
| A2 | Gemini | セクター探索 14 レッスンの確認 | `content/curriculum/python/scout/` | 取り込み済み（PR 17） |
| A3 | Gemini | ウェブ 16 レッスンの確認 | `content/curriculum/web/website/` | 取り込み済み（PR 17） |
| B | Gemini | README・FAQ・公開用の説明 | `README.md`、`README_Windows.txt`、`docs/faq.md`、`docs/public_description.md` | 取り込み済み（PR 17） |
| D | Antigravity | ゲーム画面の確認 | `client/scenes/`、`client/theme/` | 取り込み済み（PR 17） |
| E | Claude Code | 統合、テスト、配布の確認 | 上のほか全部 | 取り込み済み（PR 17） |

C（公式サイト）は、対象になるサイトがまだないため行っていない。

### 確認の結果（Claude Code）

| 番号 | 結果 |
|---|---|
| A1 | 採用。別解 8 本は採点に全部合格 |
| A2 | 採用。s13 の UnboundLocalError の説明だけ、正確な言い方に直した。別解 8 本は採点に全部合格 |
| A3 | 採用。w08 の文を整え、報告にあった w05 の `./style.css` も正解にした。別解 8 本は採点に全部合格 |
| B | 採用。報告にあった `docs/architecture.md` などの食い違いも直した |
| D | 一部を変えて採用。ブラウザー版の全画面を消す変更は採らず、ページを開くときに全画面を終える形にした |

## 2027-01-01：画面に残っていた3つの問題

| 番号 | 担当 | 仕事 | 変えてよいファイル | 状態 |
|---|---|---|---|---|
| F | Antigravity | 自動保存を全部のエディタへ広げる、一時停止の記号、コース画面のボタンの位置 | `client/scenes/`、`client/tests/` | 取り込み済み（PR 18） |

確認の結果：採用。保存に失敗した後は、止めたままにせず 30 秒あけてやり直す形に変えた。

## 2027-01-01：段階 11-A（C 言語の調査と設計）

| 番号 | 担当 | 仕事 | 変えてよいファイル | 状態 |
|---|---|---|---|---|
| G1 | Gemini | 言語に依存する所の調査 | なし（報告だけ） | 取り込み済み |
| G2 | Gemini | C の 30 レッスンの設計 | `docs/c_curriculum_plan.md` | 取り込み済み（PR 19） |
| G3 | Claude Code | 実験、方式の決定、設計書 | `docs/c_language_design.md` | 取り込み済み（PR 19） |
| G4 | Gemini | 設計書の見直し | なし（報告だけ） | 取り込み済み |

段階 11-B からは、設計が承認されてから始める。

確認の結果（Claude Code）：G4 の指摘 14 件を全部採用し、2つの文書を直した。G2 は、採点の方法、ゲームの関数の形、15 課の範囲外の調べ方を直して採用。

## 2027-01-01：段階 11-B（多言語の土台）

| 番号 | 担当 | 仕事 | 変えてよいファイル | 状態 |
|---|---|---|---|---|
| H1 | Gemini | 画面側で言語を最後まで渡す | `client/` | 取り込み済み（PR 20） |
| H2 | Gemini（試験と仕上げは Claude Code） | 教材の検証を言語ごとに分ける | `tools/validate/`、`tests/python/` | 取り込み済み（PR 20） |
| H3 | Claude Code | 言語の一覧、ブラウザー側、配布の確認、統合 | `content/catalog.json`、`runners/browser/`、`tests/web/`、`.github/` | 取り込み済み（PR 20） |

H2 は途中で Gemini の利用枠が切れたため、残りを Claude Code が引き継いだ。

## 2027-01-02：段階 11-C（C のコンパイルと隔離）

| 番号 | 担当 | 仕事 | 変えてよいファイル | 状態 |
|---|---|---|---|---|
| I1 | Claude Code | C のランナー、ブラウザー版、コンパイラの準備、攻撃的な試験 | `runners/c/`、`runners/browser/`、`tools/c_toolchain/`、`tests/c/`、`tests/web/`、`.github/` | 取り込み済み（PR 21） |

隔離と採点の土台なので、設計どおり Claude Code が1人で書いた。Gemini は利用枠が切れていて、この段階では使っていない。

## 2027-01-02：段階 11-D（C のエディタとエラー学習）

| 番号 | 担当 | 仕事 | 変えてよいファイル | 状態 |
|---|---|---|---|---|
| J1 | Claude Code | エディタの設定、コンパイルのボタン、警告の表示、エラー学習、検証 | `content/languages/c/`、`client/`、`tools/validate/`、`tests/`、`runners/c/`、`.github/` | 確認中 |

教材は Gemini、画面の確認は Antigravity に頼む予定だったが、利用枠が切れていたため Claude Code が行った。画面は CI で撮った画像で確かめた。
