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

## 保存時の自動検査 (norminette / Norm の (*) 規則)

`.c` / `.h` を `:write` で保存すると、`c42checker-lsp` が**そのファイルだけ**を norminette と Norm の `(*)` 規則で自動検査し、診断 (`vim.diagnostic`) を更新します。実行コマンドは不要です。静的解析だけで、ファイルは書き換えません。

* 対象は通常の実行と同じです (`targetDir` 内で `normExclude` に一致しないもの)。`checks` で OFF の検査は実行せず、`:C42Run` / `:C42RunStep` の実行中は何もしません (実行の結果が診断になります)。
* **診断の色はソースごとに分けます。** `settings.norm.severity` に `"error"` / `"warning"` / `"information"` / `"hint"` を指定すると、`vim.diagnostic.severity` になり、色はカラースキームの `DiagnosticUnderline*` などが決めます (任意の色は使えません)。コンパイラなどの診断は重大度のままです。通常の実行の診断にも同じ色を使います。

```lua
require("c42checker").setup({
  settings = {
    norm = {
      onSave = true, -- false で保存時の自動検査を止める
      severity = {
        norminette = "error",           -- norminette の指摘
        normExtraError = "warning",     -- Norm (*) 規則の error
        normExtraReview = "information", -- Norm (*) 規則の review (疑わしいだけ)
      },
    },
  },
})
```

この機能には、保存時の自動検査に対応した `c42checker-lsp` (c42checker-base の Releases の新しいビルド) が必要です。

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
