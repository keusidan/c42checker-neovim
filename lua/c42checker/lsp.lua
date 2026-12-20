local M = {}

local ns = vim.api.nvim_create_namespace("c42checker")

M.state = {
  client_id = nil,
  root_dir = nil,
  running = false,
  steps = {},
  toggles = {},
  tools = {},
  last_report = nil,
  on_update = nil,
  -- 保存時の自動検査の直近の結果 (ファイルごと): { file, count, ran, notes, missingTools }
  norm_saved = {},
  -- 導入手順を自動で出したツール (1 セッションに 1 ツール 1 回)
  guide_shown = {},
}

function M.find_lsp_binary(configured_path)
  if configured_path and configured_path ~= "" and vim.fn.executable(configured_path) == 1 then
    return configured_path
  end
  if vim.fn.executable("c42checker-lsp") == 1 then
    return vim.fn.exepath("c42checker-lsp")
  end
  local candidates = {
    vim.fn.expand("~/.local/bin/c42checker-lsp"),
    vim.fn.expand("~/.cargo/bin/c42checker-lsp"),
    "/opt/homebrew/bin/c42checker-lsp",
    "/usr/local/bin/c42checker-lsp",
  }
  for _, p in ipairs(candidates) do
    if vim.fn.executable(p) == 1 then
      return p
    end
  end
  return nil
end

-- clangd の整形の capability を外す。vim.lsp.buf.format や、LSP の整形に頼る整形プラグインは clangd を使わなくなる。
-- capability は client 単位なので、同じ clangd が受け持つ C++ のバッファでも整形しなくなる。
function M.disable_clangd_format(client)
  if not client or client.name ~= "clangd" or not client.server_capabilities then
    return false
  end
  client.server_capabilities.documentFormattingProvider = false
  client.server_capabilities.documentRangeFormattingProvider = false
  client.server_capabilities.documentOnTypeFormattingProvider = nil
  return true
end

function M.find_root(bufnr)
  local fname = vim.api.nvim_buf_get_name(bufnr)
  local start = fname ~= "" and vim.fs.dirname(fname) or vim.fn.getcwd()
  local found = vim.fs.find({ "Makefile", "makefile", ".git", ".c42checker" }, {
    upward = true,
    path = start,
  })
  if found and #found > 0 then
    return vim.fs.dirname(found[1])
  end
  return vim.fn.getcwd()
end

local function update_quickfix(diags)
  local qf = {}
  for _, d in ipairs(diags or {}) do
    table.insert(qf, {
      filename = d.file,
      lnum = d.line or 1,
      col = d.col or 1,
      text = string.format("[%s] %s", d.source or "c42checker", d.message or ""),
      type = d.severity == "warning" and "W" or "E",
    })
  end
  vim.fn.setqflist(qf, "r")
end

-- 導入手順を、フローティングウィンドウに出す (q / <Esc> で閉じる)。ヘッドレスなどで画面が無いときは、標準出力に出す
function M.show_text_window(title, text)
  local lines = vim.split(text, "\n", { plain = true })
  while #lines > 0 and lines[#lines] == "" do
    table.remove(lines)
  end
  if #vim.api.nvim_list_uis() == 0 then
    print(text)
    return nil
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  local width = 40
  for _, l in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(l) + 2)
  end
  width = math.min(width, vim.o.columns - 4)
  local height = math.min(#lines, vim.o.lines - 6)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = math.max(height, 1),
    row = math.max(math.floor((vim.o.lines - height) / 2) - 1, 0),
    col = math.max(math.floor((vim.o.columns - width) / 2), 0),
    style = "minimal",
    border = "rounded",
    title = " " .. title .. " (q で閉じる) ",
    title_pos = "center",
  })
  for _, key in ipairs({ "q", "<Esc>" }) do
    vim.keymap.set("n", key, function()
      if vim.api.nvim_win_is_valid(win) then
        vim.api.nvim_win_close(win, true)
      end
    end, { buffer = buf, nowait = true, silent = true })
  end
  return win
end

-- 必要なツールの導入手順を LSP から取って、ウィンドウに出す (標準出力にも残す)。tools が nil ならチェックを入れている項目に足りないもの
function M.show_install_guide(opts, tools)
  M.execute(opts, "c42checker.installGuide", tools and { tools = tools } or nil, function(err, res)
    if err or not res or not res.text then
      return
    end
    vim.schedule(function()
      M.show_text_window("c42checker: ツールの導入手順", res.text)
    end)
  end)
end

-- まだ案内していないツールがあれば、通知して導入手順を出す。force なら案内済みでも出す
function M.offer_install_guide(opts, tools, force)
  local fresh = {}
  for _, t in ipairs(tools or {}) do
    if force or not M.state.guide_shown[t] then
      M.state.guide_shown[t] = true
      table.insert(fresh, t)
    end
  end
  if #fresh == 0 then
    return
  end
  vim.schedule(function()
    vim.notify(
      "[c42checker] 必要なツールが見つかりません: " .. table.concat(fresh, ", ") .. " (導入手順は :C42InstallGuide でも見られます)",
      vim.log.levels.WARN
    )
  end)
  M.show_install_guide(opts, fresh)
end

-- 42 ヘッダを書き足したファイルを、開いているバッファに読み込み直す (未保存の変更があるときは、触らない)
local function reload_after_header(file, lines)
  local buf = vim.fn.bufnr(file)
  if buf == -1 or not vim.api.nvim_buf_is_loaded(buf) then
    return
  end
  if vim.bo[buf].modified then
    vim.notify(
      "[c42checker] 42 ヘッダをファイルに追加しました。未保存の変更があるため読み込み直していません (保存し直すか :edit! で読み込み直してください)",
      vim.log.levels.WARN
    )
    return
  end
  local cursors = {}
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    cursors[win] = vim.api.nvim_win_get_cursor(win)
  end
  vim.api.nvim_buf_call(buf, function()
    vim.cmd("silent! edit!")
  end)
  for win, cur in pairs(cursors) do
    if vim.api.nvim_win_is_valid(win) then
      local row = math.min(cur[1] + (lines or 0), vim.api.nvim_buf_line_count(buf))
      pcall(vim.api.nvim_win_set_cursor, win, { row, cur[2] })
    end
  end
end

function M.ensure_client(opts, bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local bin = M.find_lsp_binary(opts.lsp_path)
  if not bin then
    vim.notify(
      "[c42checker] c42checker-lsp が見つかりません。c42checker-base をインストールして PATH に通してください。",
      vim.log.levels.ERROR
    )
    return nil
  end

  local root_dir = M.find_root(bufnr)
  if M.state.client_id then
    local client = vim.lsp.get_client_by_id(M.state.client_id)
    if client and not client:is_stopped() then
      if not vim.lsp.buf_is_attached(bufnr, M.state.client_id) then
        vim.lsp.buf_attach_client(bufnr, M.state.client_id)
      end
      return M.state.client_id
    end
  end

  local handlers = {
    ["$/c42checker/stage"] = function(_, result)
      if result and M.state.on_update then
        M.state.on_update("stage", result)
      end
    end,
    ["$/c42checker/stepStart"] = function(_, result)
      if result and M.state.on_update then
        M.state.on_update("stepStart", result)
      end
    end,
    ["$/c42checker/stepResult"] = function(_, result)
      if result then
        M.state.steps[result.id] = result
        if M.state.on_update then
          M.state.on_update("stepResult", result)
        end
      end
    end,
    ["$/c42checker/normSaved"] = function(_, result)
      if result and result.file then
        M.state.norm_saved[result.file] = result
        if result.missingTools and #result.missingTools > 0 then
          M.offer_install_guide(opts, result.missingTools)
        end
      end
    end,
    ["$/c42checker/headerAdded"] = function(_, result)
      if result and result.file then
        M.state.header_added = result
        vim.schedule(function()
          reload_after_header(result.file, result.lines)
        end)
      end
    end,
    ["$/c42checker/headerError"] = function(_, result)
      if result and result.message then
        M.state.header_error = result
        vim.schedule(function()
          vim.notify("[c42checker] " .. result.message, vim.log.levels.ERROR)
        end)
      end
    end,
    ["$/c42checker/gitignoreUpdated"] = function(_, result)
      vim.schedule(function()
        vim.notify("[c42checker] .gitignore に .c42checker/ を追加しました", vim.log.levels.INFO)
      end)
    end,
    ["$/c42checker/gitignoreFailed"] = function(_, result)
      vim.schedule(function()
        vim.notify("[c42checker] .gitignore を更新できませんでした: " .. tostring(result and result.error), vim.log.levels.WARN)
      end)
    end,
    ["$/c42checker/protoSynced"] = function(_, result)
      if result and result.message then
        vim.notify("[c42checker] " .. result.message, vim.log.levels.INFO)
      end
    end,
  }

  local id = vim.lsp.start({
    name = "c42checker-lsp",
    cmd = { bin },
    root_dir = root_dir,
    init_options = { c42checker = opts.settings or {} },
    handlers = handlers,
    on_attach = function(client, _)
      M.state.client_id = client.id
      M.state.root_dir = root_dir
    end,
  }, { bufnr = bufnr })

  M.state.client_id = id
  M.state.root_dir = root_dir
  return id
end

function M.execute(opts, cmd, arg, cb)
  local id = M.ensure_client(opts)
  if not id then
    return
  end
  local client = vim.lsp.get_client_by_id(id)
  if not client then
    return
  end
  client.request("workspace/executeCommand", {
    command = cmd,
    arguments = arg and { arg } or {},
  }, function(err, res)
    if err then
      vim.notify("[c42checker] LSP エラー: " .. (err.message or vim.inspect(err)), vim.log.levels.ERROR)
    end
    if cb then
      cb(err, res)
    end
  end)
end

function M.run_pipeline(opts, req, cb)
  M.state.running = true
  M.state.steps = {}
  if M.state.on_update then
    M.state.on_update("start", req or {})
  end
  M.execute(opts, "c42checker.run", req or {}, function(err, res)
    M.state.running = false
    if not err and res then
      M.state.last_report = res
      local all_diags = {}
      local missing = {}
      for _, r in ipairs(res.results or {}) do
        M.state.steps[r.id] = r
        if r.missingTool then
          table.insert(missing, r.missingTool)
        end
        for _, d in ipairs(r.diags or {}) do
          table.insert(all_diags, d)
        end
      end
      if opts.use_quickfix ~= false then
        update_quickfix(all_diags)
      end
      if #missing > 0 then
        M.offer_install_guide(opts, missing)
      end
    end
    if M.state.on_update then
      M.state.on_update("done", res)
    end
    if cb then
      cb(err, res)
    end
  end)
end

function M.update_settings(opts)
  if not M.state.client_id then
    return
  end
  local client = vim.lsp.get_client_by_id(M.state.client_id)
  if client and not client:is_stopped() then
    client.notify("workspace/didChangeConfiguration", {
      settings = { c42checker = opts.settings or {} },
    })
  end
end

M.namespace = ns

return M
