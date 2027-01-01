# Game Creator

プログラミングを学びながら、自分のコードでゲームやウェブサイトを作るゲームです。

- 開発の指示書：[docs/instructions.md](docs/instructions.md)
- 設計：[docs/architecture.md](docs/architecture.md)

## 進み具合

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

## 遊び方

- ブラウザー：<https://lumiere2110.github.io/Game-Creator/>（パソコン向け。初めて開くときは読み込みに時間がかかります。進み具合はそのブラウザーの中に保存されます）
- Windows：[Releases](https://github.com/Lumiere2110/Game-Creator/releases/latest) の zip をダウンロードします。

## テスト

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
Windows 配布版に同梱する Godot Engine と Python のライセンスは、配布版の `THIRD_PARTY_LICENSES.txt` に原文があります（[THIRD_PARTY_LICENSES.txt](THIRD_PARTY_LICENSES.txt) も参照）。
ブラウザー版で使う部品（Godot Engine・Python・Pyodide・QuickJS-NG・フォント）のライセンスは、公開しているページの [THIRD_PARTY_LICENSES.txt](https://lumiere2110.github.io/Game-Creator/THIRD_PARTY_LICENSES.txt) に原文があります。
