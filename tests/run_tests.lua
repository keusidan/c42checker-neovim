vim.opt.rtp:prepend(vim.fn.getcwd())

local c42 = require("c42checker")
local lsp = require("c42checker.lsp")
local dap = require("c42checker.dap")

local lsp_bin = os.getenv("C42CHECKER_LSP") or "/home/ponzu/tmp/c42checker-base/target/release/c42checker-lsp"
c42.setup({
  lsp_path = lsp_bin,
  auto_attach = false,
})

assert(c42.defaults.settings.checks.leaks ~= nil, "leaks default check should exist")
assert(c42.defaults.settings.checks.autotyping == false, "autotyping should default to OFF (it rewrites sources)")
assert(c42.defaults.settings.checks.flake8 == true and c42.defaults.settings.checks.mypy == true, "flake8 / mypy should default to ON")
assert(type(dap.find_codelldb()) == "string", "find_codelldb should return a string")

-- 保存時の自動検査: 既定は ON。診断の色は、ソースごとに norminette = error / Norm (*) error = warning / Norm (*) review = information
local norm_defaults = c42.defaults.settings.norm
assert(norm_defaults.onSave == true, "norm.onSave should default to ON")
assert(
  norm_defaults.severity.norminette == "error"
    and norm_defaults.severity.normExtraError == "warning"
    and norm_defaults.severity.normExtraReview == "information",
  "norm.severity defaults"
)

-- Verify plugin commands are registered
vim.cmd("runtime plugin/c42checker.lua")
local cmds = vim.api.nvim_get_commands({})
for _, name in ipairs({ "C42Run", "C42RunStep", "C42Panel", "C42SyncPrototypes", "C42Compdb", "C42Debug", "C42Clean", "C42Cancel" }) do
  assert(cmds[name] ~= nil, "Missing command: " .. name)
end

-- 保存時の自動検査 (norminette は偽の実行ファイル): :write で診断が出て、直して :write すると消える。
-- 診断の色 (severity) は設定 norm.severity.norminette が反映される
local function norm_on_save_e2e()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir .. "/.git", "p")
  vim.fn.mkdir(dir .. "/fakebin", "p")
  dir = (vim.uv or vim.loop).fs_realpath(dir) or dir -- macOS の /var → /private/var など、シンボリックリンクを解決する
  local fake = dir .. "/fakebin/norminette"
  vim.fn.writefile({
    "#!/bin/sh",
    'for f; do',
    'if grep -q BAD "$f"; then echo "$f: Error!"; echo "Error: TOO_MANY_LINES       (line:   2, col:   1):\tx"; exit 1; fi',
    'echo "$f: OK!"',
    "done",
    "exit 0",
  }, fake)
  vim.fn.setfperm(fake, "rwxr-xr-x")
  local file = dir .. "/a.c"
  vim.fn.writefile({ "#include <unistd.h>", "", "int\tmain_a(void)", "{", '\treturn (write(1, "a", 1));', "}" }, file)
  vim.env.PATH = dir .. "/fakebin:" .. vim.env.PATH

  -- 先に起動したクライアント (カレントディレクトリが root) を止めて、テスト用のプロジェクトを root にして起動し直す
  if lsp.state.client_id then
    local old = vim.lsp.get_client_by_id(lsp.state.client_id)
    if old then
      old:stop()
      vim.wait(5000, function()
        return old:is_stopped()
      end, 20)
    end
    lsp.state.client_id = nil
  end
  c42.setup({
    lsp_path = lsp_bin,
    auto_attach = false,
    settings = { norm = { severity = { norminette = "information" } } },
  })
  vim.cmd("edit " .. vim.fn.fnameescape(file))
  local bufnr = vim.api.nvim_get_current_buf()
  assert(lsp.ensure_client(c42.opts, bufnr) ~= nil, "LSP client failed to start for the norm-on-save test")
  assert(vim.wait(10000, function()
    local c = vim.lsp.get_clients({ bufnr = bufnr, name = "c42checker-lsp" })[1]
    return c ~= nil and c.initialized
  end, 20), "LSP client did not initialize")

  local function norminette_diags()
    local out = {}
    for _, d in ipairs(vim.diagnostic.get(bufnr)) do
      if d.source == "c42checker (norminette)" then
        table.insert(out, d)
      end
    end
    return out
  end

  vim.api.nvim_buf_set_lines(bufnr, -1, -1, false, { "/* BAD */" })
  vim.cmd("silent write")
  assert(vim.wait(15000, function()
    return #norminette_diags() > 0
  end, 50), "norminette diagnostics did not appear after :write")
  assert(
    norminette_diags()[1].severity == vim.diagnostic.severity.INFO,
    "norm.severity.norminette = information should be applied"
  )

  vim.api.nvim_buf_set_lines(bufnr, -2, -1, false, {})
  vim.cmd("silent write")
  assert(vim.wait(15000, function()
    return #norminette_diags() == 0
  end, 50), "norminette diagnostics did not clear after fixing and :write")
  assert(lsp.state.norm_saved[file] ~= nil, "normSaved notification should be recorded")
  vim.fn.delete(dir, "rf")
end

if vim.fn.executable(lsp_bin) == 1 then
  assert(lsp.find_lsp_binary(lsp_bin) == lsp_bin, "LSP binary should be found")

  -- Verify LSP client starts and responds to detectTools
  local done = false
  local got_steps = 0
  local id = lsp.ensure_client(c42.opts)
  assert(id ~= nil, "LSP client failed to start")

  lsp.execute(c42.opts, "c42checker.detectTools", {}, function(err, res)
    assert(err == nil, "detectTools error: " .. vim.inspect(err))
    assert(res ~= nil and res.steps ~= nil, "detectTools response missing steps")
    got_steps = #res.steps
    done = true
  end)

  local ok = vim.wait(5000, function()
    return done
  end, 20)
  assert(ok, "Timed out waiting for LSP detectTools response")
  assert(got_steps == 18, "Expected 18 steps, got " .. tostring(got_steps))

  if vim.fn.executable("sh") == 1 then
    norm_on_save_e2e()
  end
  print("PASS: c42checker-neovim headless tests (18 steps via c42checker-lsp)")
else
  print("PASS: c42checker-neovim headless unit tests (c42checker-lsp not built; LSP integration skipped)")
end

vim.cmd("qa!")
