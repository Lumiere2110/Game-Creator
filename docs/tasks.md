# 作業表

同じファイルを2つの担当に渡さない。状態：作業中 → 確認中 → 取り込み済み。

## 2027-01-01：教材・文書・画面の確認

| 番号 | 担当 | 仕事 | 変えてよいファイル | 状態 |
|---|---|---|---|---|
| A1 | Gemini | スネーク 20 レッスンの確認 | `content/curriculum/python/snake/` | 確認中 |
| A2 | Gemini | セクター探索 14 レッスンの確認 | `content/curriculum/python/scout/` | 確認中 |
| A3 | Gemini | ウェブ 16 レッスンの確認 | `content/curriculum/web/website/` | 確認中 |
| B | Gemini | README・FAQ・公開用の説明 | `README.md`、`README_Windows.txt`、`docs/faq.md`、`docs/public_description.md` | 確認中 |
| D | Antigravity | ゲーム画面の確認 | `client/scenes/`、`client/theme/` | 確認中 |
| E | Claude Code | 統合、テスト、配布の確認 | 上のほか全部 | 確認中 |

C（公式サイト）は、対象になるサイトがまだないため行っていない。

### 確認の結果（Claude Code）

| 番号 | 結果 |
|---|---|
| A1 | 採用。別解 8 本は採点に全部合格 |
| A2 | 採用。s13 の UnboundLocalError の説明だけ、正確な言い方に直した。別解 8 本は採点に全部合格 |
| A3 | 採用。w08 の文を整え、報告にあった w05 の `./style.css` も正解にした。別解 8 本は採点に全部合格 |
| B | 採用。報告にあった `docs/architecture.md` などの食い違いも直した |
| D | 一部を変えて採用。ブラウザー版の全画面を消す変更は採らず、ページを開くときに全画面を終える形にした |

### 残っていること

- 一時停止の記号が、Windows では色付きの絵文字で出る。
- コース画面の「戻る」「復習する」などが一番下にあり、スクロールしないと見えない。
- ブラウザー版のレッスンには自動保存がない。保存する前にタブを閉じると、書いたコードが消えるおそれがある（未確認）。
