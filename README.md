# c42checker-neovim

42 Tokyo (C / 42 Norm) 向けの検証・ビルド・プロトタイプ同期・デバッグ支援を行う Neovim プラグインです。
バックエンドとして [c42checker-base](https://github.com/keusidan/c42checker-base) (`c42checker-lsp`) を使用します。

## 要件

* Neovim >= 0.10
* `c42checker-lsp` (`c42checker-base` をビルドして `PATH` に配置)
* 検証ツール: `norminette`, `clang`, `clang-tidy`, `scan-build`, `gcc`, `valgrind` (macOS は標準の `leaks`), `universal-ctags`, `c_formatter_42` 等
* デバッグ連携 (任意): `nvim-dap` + `codelldb` (Mason / Homebrew / VS Code 拡張から自動探索)

## macOS での利用

macOS 環境では既定で `valgrind` を OFF、`leaks (macOS)` を ON にします。

```bash
xcode-select --install
brew install llvm gcc universal-ctags
pipx install norminette
```

## インストール (`lazy.nvim`)

```lua
{
  "keusidan/c42checker-neovim",
  ft = { "c", "h", "python" },
  config = function()
    require("c42checker").setup({})
  end,
}
```

## コマンド

* `:C42Panel` — フローティングパネルを開く (`r` 実行 / `s` 単体実行 / `<Space>` トグル / `l` ログ表示 / `c` 中止 / `q` 閉じる)
* `:C42Run` — チェック済みのステップを段階的に実行
* `:C42RunStep <stepId>` — 指定したステップのみ実行
* `:C42SyncPrototypes` — ヘッダにプロトタイプを自動反映
* `:C42Compdb` — `compile_commands.json` / `.clangd` を再生成
* `:C42Debug` / `:C42Debug!` — `nvim-dap` (`codelldb`) でデバッグ実行 (`!` でチェックをスキップ)
* `:C42Clean` — `.c42checker/` を削除
* `:C42Cancel` — 実行中の検査を中止

## Python (flake8 / mypy / 型注釈の自動挿入)

`.py` を含むプロジェクトでは、パネルに次の項目が加わります (`c42checker-lsp` が実行し、結果は quickfix に出ます。コードは実行しません)。

* `autotyping` — [autotyping](https://github.com/JelleZijlstra/autotyping) で `-> None` などの型注釈を**静的に**挿入 (既定 OFF。ソースを書き換えます。変更前は `.c42checker/autotyping-backup/` に退避)
* `flake8` — flake8 の指摘 (既定 ON)
* `mypy` — `mypy --strict` (既定 ON。`settings = { python = { strict = false } }` で `--check-untyped-defs` のみ)

`autotyping` → `flake8` → `mypy` の順なので、注釈を挿入してから検査します。ツールは `pipx install flake8 mypy autotyping` で入ります。

## テスト

```bash
nvim --headless -u NONE -l tests/run_tests.lua
```
