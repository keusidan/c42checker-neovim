local lsp = require("c42checker.lsp")
local ui = require("c42checker.ui")
local proto = require("c42checker.proto")
local dap_mod = require("c42checker.dap")

local M = {}

local is_mac = vim.fn.has("mac") == 1

M.defaults = {
  lsp_path = nil,
  use_quickfix = true,
  auto_attach = true,
  -- clangd の整形 (textDocument/formatting / rangeFormatting) を無効にする。.clang-format が無いと clangd は
  -- LLVM style で整形し、enum の値を 1 行にまとめるなど Norm に反する形にするため。整形は c_formatter_42 で行う
  disable_clangd_format = true,
  settings = {
    targetDir = ".",
    failFast = "stage",
    -- .c / .h の保存時に、そのファイルだけを norminette と Norm (*) 規則で自動検査して診断を更新する
    -- severity: ソースごとの診断の色 ("error" | "warning" | "information" | "hint")。色はカラースキームの
    -- DiagnosticUnderline* / DiagnosticVirtualText* などが決める
    norm = {
      onSave = true,
      severity = {
        norminette = "error",
        normExtraError = "warning",
        normExtraReview = "information",
      },
    },
    -- .c / .h の保存時に 42 ヘッダが無ければ、先頭に自動で追加する。login / メールが未設定・形式が不正なときは、
    -- 何も書かずにエラーを出す (user は小文字の英数字、mail は login@student.<キャンパス> の形)
    header = {
      autoAdd = true,
      user = "",
      mail = "",
    },
    checks = {
      cFormatter = false,
      autotyping = false, -- ソースを書き換えるため既定は OFF
      norminette = true,
      normExtra = true,
      makefile = true,
      warnings = true,
      clangTidy = true,
      scanBuild = true,
      gccAnalyzer = true,
      flake8 = true,
      mypy = true,
      asanUbsan = true,
      tsan = false,
      msan = false,
      valgrind = not is_mac,
      leaks = is_mac,
      cbmc = false,
      framaC = false,
    },
  },
}

M.opts = vim.deepcopy(M.defaults)

function M.setup(user_opts)
  M.opts = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), user_opts or {})

  if M.opts.disable_clangd_format then
    local fgrp = vim.api.nvim_create_augroup("c42checker_clangd_format", { clear = true })
    vim.api.nvim_create_autocmd("LspAttach", {
      group = fgrp,
      callback = function(ev)
        lsp.disable_clangd_format(vim.lsp.get_client_by_id(ev.data.client_id))
      end,
    })
    for _, client in ipairs(vim.lsp.get_clients({ name = "clangd" })) do
      lsp.disable_clangd_format(client)
    end
  else
    pcall(vim.api.nvim_del_augroup_by_name, "c42checker_clangd_format")
  end

  if M.opts.auto_attach then
    local grp = vim.api.nvim_create_augroup("c42checker", { clear = true })
    vim.api.nvim_create_autocmd("FileType", {
      group = grp,
      pattern = { "c", "h", "python" },
      callback = function(ev)
        lsp.ensure_client(M.opts, ev.buf)
      end,
    })
  end
end

function M.run(selected)
  local req = selected and { selected = selected } or {}
  lsp.run_pipeline(M.opts, req, function(_, report)
    if not report then
      return
    end
    vim.schedule(function()
      if report.ok then
        vim.notify("[c42checker] 全ステップが通りました", vim.log.levels.INFO)
      else
        local reason = report.stoppedAt and report.stoppedAt.reason or "失敗しました"
        vim.notify("[c42checker] 失敗: " .. reason, vim.log.levels.WARN)
      end
    end)
  end)
end

function M.run_step(step_id)
  lsp.execute(M.opts, "c42checker.runStep", { stepId = step_id }, function(_, res)
    if not res then
      return
    end
    vim.schedule(function()
      lsp.state.steps[step_id] = res
      ui.render(M.opts)
      vim.notify(string.format("[c42checker] %s: %s", step_id, res.status), vim.log.levels.INFO)
    end)
  end)
end

function M.panel()
  lsp.ensure_client(M.opts)
  ui.open(M.opts)
end

function M.sync_prototypes(sync_opts)
  proto.sync(M.opts, sync_opts)
end

function M.regenerate_compdb()
  lsp.execute(M.opts, "c42checker.regenerateCompdb", {}, function(_, res)
    if res then
      vim.schedule(function()
        if res.ok then
          vim.notify(string.format("[c42checker] compile_commands.json を生成しました (%d 件)", res.entries or 0), vim.log.levels.INFO)
        else
          vim.notify("[c42checker] 生成失敗: " .. (res.error or ""), vim.log.levels.ERROR)
        end
      end)
    end
  end)
end

function M.clean()
  lsp.execute(M.opts, "c42checker.cleanWorkDir", {}, function(_, res)
    if res and res.ok then
      vim.schedule(function()
        vim.notify("[c42checker] .c42checker/ を削除しました", vim.log.levels.INFO)
      end)
    end
  end)
end

-- 必要なツールの導入手順をウィンドウに出す。tools (ツール名の配列) を省略すると、チェックを入れている項目に足りないもの
function M.install_guide(tools)
  lsp.ensure_client(M.opts)
  lsp.show_install_guide(M.opts, tools)
end

function M.cancel()
  lsp.execute(M.opts, "c42checker.cancel", {})
end

function M.debug(skip_checks)
  dap_mod.debug(M.opts, skip_checks)
end

return M
