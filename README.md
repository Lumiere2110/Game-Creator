# Game Creator

プログラミングを学びながら、自分のコードでゲームやウェブサイトを作る学習ゲームです（現在開発中）。

## できること

- **3つのコース（計 50 レッスン）**
  - **Python × グリッドアクション（スネーク系）**：20 レッスン。文法・アルゴリズム・設計を学びながらスネークゲームの AI を作ります。全レッスンをクリアすると、盤面やルールを変えて遊べる**自由開発モード**が使えます。
  - **Python × セクター探索（タクティカル・スカウト）**：14 レッスン。エネルギー管理・潜入・経路探索を学びながら探索 AI を作ります。
  - **HTML / CSS / JavaScript × ウェブサイト制作**：16 レッスン。複数ファイルを編集し、ブラウザーで見た目を確かめながら紹介サイトを作ります。
- **「動いた」と「分かった」の両方を確かめる学習**
  - 解説を読んでコードを書き、**実行・採点（自動テスト）**と**理解度クイズ**の両方に合格するとレッスンクリアになります。
  - 間隔をあけて出題される**復習機能**があります。
- **エラーの読み方と直し方を学ぶ仕組み**
  - エラーが出たときは、最初から答えを見せず**段階的なヒント**と原因・直し方を表示し、直した後に**類似問題**で確かめられます。

> **開発中の注意**：コード例・課題テスト・クイズの動作は自動検証で確認していますが、**レッスンの解説文は人の確認がまだ終わっていません**。

## 遊び方

ブラウザー版と Windows 版のどちらでも遊べます。どちらも Python のインストールは不要で、書いたコードや進み具合はお使いの端末の中だけに保存されます（ブラウザー版と Windows 版の保存データは別々です）。

- **ブラウザー版（インストール不要）**：<https://lumiere2110.github.io/Game-Creator/>
  - パソコン向けです。Chrome 系のブラウザーで動作確認しています（Firefox・Safari・スマートフォンは未確認）。
  - 初めて開くときは読み込みに時間がかかります。
  - 進み具合やコードはそのブラウザーの中に保存されます（閲覧データを消去すると消えます）。
- **Windows 版**：[Releases](https://github.com/Lumiere2110/Game-Creator/releases/latest) から `GameCreator-Windows.zip` をダウンロードし、**右クリック →「すべて展開」**してから中の `GameCreator.exe` を起動します。
  - Python 3.13 と実行に必要な部品を同梱しています。
  - 初めて起動するときに Windows の警告画面（SmartScreen）が出た場合は、「詳細情報」→「実行」で起動できます。
  - 詳しい手順・操作一覧・トラブル時の確認：[README_Windows.txt](README_Windows.txt)

よくある質問（保存場所・動作環境・起動できないとき・コードの安全性・進捗のリセットなど）は [docs/faq.md](docs/faq.md) にまとめています。

## 開発者向け情報

- 開発の指示書：[docs/instructions.md](docs/instructions.md)
- 設計：[docs/architecture.md](docs/architecture.md)
- 公開用の紹介文：[docs/public_description.md](docs/public_description.md)

### 進み具合

| 段階 | 内容 | 状態 |
|---|---|---|
| 0 | 土台（Godot プロジェクト、ランナーの雛形、CI） | 完了 |
| 1 | 実行ランナーの制限（メモリ・ファイル・ネットワーク） | 完了 |
| 2 | コードエディタ画面 | 完了 |
| 3 | 教材フォーマットと検証ツール、入門レッスン | 完了 |
| 4 | エラー学習システム | 完了 |
| 5 | スネーク系ゲームの組み込み | 完了 |
| 6 | 理解度判定・復習・進捗保存 | 完了 |
| 7 | カリキュラムを完成させる | 確認中（20 / 20 レッスン） |
| 8 | 自由開発モード、UI の仕上げ | 確認中 |
| 9 | ウェブサイト制作（HTML / CSS / JavaScript） | 確認中（16 / 16 レッスン） |
| 10 | 2つ目の Python ジャンル「セクター探索」 | 確認中（14 / 14 レッスン） |

### テスト

```
python tools/validate/validate_content.py
python -m unittest discover -s tests/python -v
godot --headless --path client --import
godot --headless --path client --script res://tests/run_tests.gd
```

Godot のテストは GitHub Actions（[.github/workflows/ci.yml](.github/workflows/ci.yml)）で自動実行されます。主な画面の画像も同じ所で撮り、`screens` として7日間残します。
Windows での Python のテストは [.github/workflows/release.yml](.github/workflows/release.yml) が、配布する Python を使って行います。文書だけの変更ではどちらも動きません（手動では実行できます）。

## ライセンス

Game Creator のソースコードと教材データは [MIT License](LICENSE) で公開しています。
Windows 配布版に同梱する Godot Engine・Python・QuickJS-NG（quickjs-ng）のライセンスは、配布版の `THIRD_PARTY_LICENSES.txt` に原文があります（[THIRD_PARTY_LICENSES.txt](THIRD_PARTY_LICENSES.txt) も参照）。
ブラウザー版で使う部品（Godot Engine・Python・Pyodide・QuickJS-NG・フォント）のライセンスは、公開しているページの [THIRD_PARTY_LICENSES.txt](https://lumiere2110.github.io/Game-Creator/THIRD_PARTY_LICENSES.txt) に原文があります。
