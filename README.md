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
* `:C42InstallGuide [tool ...]` — 必要なツールの導入手順をウィンドウに表示 (省略すると、チェックを入れている項目で足りないもの)

## clangd の整形の無効化

`.clang-format` が無いと、clangd は LLVM style で整形し、enum の値を 1 行にまとめる (`enum e_state { INT, UINT, PTR, UIPTR };`) など Norm に反する形にします。そのため、既定 (`disable_clangd_format = true`) では clangd が attach したときに整形の capability (`documentFormattingProvider` / `documentRangeFormattingProvider` / `documentOnTypeFormattingProvider`) を外し、`vim.lsp.buf.format` や LSP の整形に頼る整形プラグインが clangd を使わないようにします。整形は c_formatter_42 (`checks.cFormatter`) で行ってください。

* capability は clangd の client 単位なので、同じ clangd が受け持つ C++ のバッファも整形されなくなります。
* 整形プラグインが `clang-format` コマンドを直接呼ぶ設定 (例: conform.nvim の `formatters_by_ft = { c = { "clang-format" } }`) は止められません。その設定は外すか `c_formatter_42` に替えてください。
* clangd で整形したいときは `setup({ disable_clangd_format = false })` にします。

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

## 42 ヘッダの自動追加 (保存時)

`.c` / `.h` を `:write` で保存したとき、先頭に 42 ヘッダが無ければ `c42checker-lsp` が追加し、開いているバッファを読み込み直します (カーソルはヘッダの分だけ下がります。未保存の変更があるときは読み込み直さず、警告します)。対象は検査と同じです (`normExclude` に一致するもの、既定では `main.c` は対象外)。

```lua
require("c42checker").setup({
  settings = {
    header = {
      autoAdd = true,                       -- false で自動追加を止める
      user = "login",                       -- 小文字の英数字・ハイフン・アンダースコア
      mail = "login@student.42tokyo.jp",    -- login@student.<キャンパス> の形
    },
  },
})
```

**`user` / `mail` が未設定、または形式が不正なときは、何も書かずに止めます。** エラー通知 (`vim.notify`) を出し、1 行目にエラーの診断 (`c42checker (header)`) を付けます。形式の検査は、設定した値だけが対象です (`marvin` のままも不可)。

## 必要なツールの導入手順

norminette など、必要なツールが見つからないときは、**導入手順を通知とウィンドウで案内します**: 保存時の検査で norminette が無いとき、`:C42Run` で項目が skip されたとき (ツールごとに 1 セッションに 1 回自動で出します)。いつでも `:C42InstallGuide` で見られます (`q` / `<Esc>` で閉じる。画面が無いときは標準出力)。手順は OS (macOS / Linux) に合わせた文章で、コマンドは実行して確かめたものではありません (パッケージ名は OS やバージョンで変わりえます)。

## .gitignore への自動追記

保存時の自動処理 (検査・ヘッダ追加) を始める最初の保存で、プロジェクトの `.gitignore` に `.c42checker/` を足します (無ければ作成、すでにあれば何もしません)。

この機能 (ヘッダ・導入手順・.gitignore) には、対応した `c42checker-lsp` (c42checker-base の Releases の新しいビルド) が必要です。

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
