local config = require('himalaya.config')
local compose = require('himalaya.domain.email.compose')
local win = require('himalaya.ui.win')

local M = {}

local hdr_ns = vim.api.nvim_create_namespace('himalaya_write_headers')

--- Highlight header field labels (`From:`, `To:`, etc.) cleanly even when filetype=markdown.
--- @param bufnr number
local function highlight_headers(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  vim.api.nvim_buf_clear_namespace(bufnr, hdr_ns, 0, -1)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  for i, line in ipairs(lines) do
    if line == '' then
      break
    end
    local _, label_end = line:find('^([%a][%a%-]*):')
    if label_end then
      vim.api.nvim_buf_set_extmark(bufnr, hdr_ns, i - 1, 0, {
        end_col = label_end,
        hl_group = 'Title',
        priority = 120,
      })
    end
  end
end

--- Apply window options appropriate for the compose buffer.
--- @param bufnr number
local function apply_win_options(bufnr)
  vim.api.nvim_buf_call(bufnr, function()
    vim.wo.foldmethod = 'expr'
    vim.wo.foldexpr = "v:lua.require'himalaya.domain.email.thread'.foldexpr(v:lnum)"
    vim.wo.wrap = true
    vim.wo.linebreak = true
    vim.wo.number = false
    vim.wo.relativenumber = false
    vim.wo.signcolumn = 'no'
    vim.wo.colorcolumn = ''
    vim.opt_local.startofline = true
  end)
end

--- Apply `markdown` (when markdown compose editor mode is active) or `mail` filetype,
--- then restore compose window options and header highlights.
--- @param bufnr number
function M.apply_filetype(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local cfg_compose = config.get().compose or {}
  local md_editor = cfg_compose.markdown_editor ~= false
  local md_active = compose.is_markdown_enabled and compose.is_markdown_enabled(bufnr)
  vim.bo[bufnr].filetype = (md_editor and md_active) and 'markdown' or 'mail'
  apply_win_options(bufnr)
  highlight_headers(bufnr)
end

--- Scan buffer to find header region and compute label widths.
--- Returns a table mapping 0-based line index to label byte width (up to ": ").
--- Header region ends at the first blank line.
--- @param bufnr number
--- @return table<number, number> label_widths
--- @return number body_line 0-based line index of the body start
local function scan_headers(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local label_widths = {}
  local body_line = #lines
  for i, line in ipairs(lines) do
    if line == '' then
      body_line = i -- 1-based → 0-based is i-1, but body content is the next line
      break
    end
    local _, label_end = line:find(':%s*')
    if label_end then
      label_widths[i - 1] = label_end + 1 -- first column after ": "
    end
  end
  return label_widths, body_line
end

--- Update the compose window winbar to reflect account, mode, and Markdown/plain send format.
--- @param bufnr number
function M.update_winbar(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local account = vim.b[bufnr].himalaya_account or ''
  local bufname = vim.api.nvim_buf_get_name(bufnr)
  local kind = 'compose'
  if bufname:find('reply') then
    kind = 'reply'
  elseif bufname:find('forward') then
    kind = 'forward'
  elseif bufname:find('draft') then
    kind = 'draft'
  end
  local fmt = 'plain'
  local ok_md, md = pcall(require, 'himalaya.domain.email.markdown')
  local md_enabled = compose.is_markdown_enabled and compose.is_markdown_enabled(bufnr)
  if md_enabled and ok_md and md.has_pandoc and md.has_pandoc() then
    fmt = 'md->html'
  end
  local label = string.format(
    '  [%s] %s [%s]  [:w draft | gp preview | <C-s>/gs send | gm format | <Tab> next]',
    account,
    kind,
    fmt
  )
  local winid = win.find_by_bufnr and win.find_by_bufnr(bufnr) or nil
  if winid then
    vim.wo[winid].winbar = '%#HimalayaHead#' .. label:gsub('%%', '%%%%')
  end
end

--- Set up the writing buffer: options, completefunc, and autocmds.
--- @param bufnr number
function M.setup(bufnr)
  M.apply_filetype(bufnr)

  local cfg = config.get()
  if cfg.complete_contact_cmd then
    vim.bo[bufnr].completefunc = "v:lua.require'himalaya.domain.email'.complete_contact"
  end

  -- Protect header labels from accidental editing
  local label_widths, body_line = scan_headers(bufnr)

  local group = vim.api.nvim_create_augroup('himalaya_write_' .. bufnr, { clear = true })

  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
    group = group,
    buffer = bufnr,
    callback = function()
      highlight_headers(bufnr)
    end,
  })

  vim.api.nvim_create_autocmd('CursorMovedI', {
    group = group,
    buffer = bufnr,
    callback = function()
      local row = vim.fn.line('.') - 1
      local col = vim.fn.col('.')
      local min_col = label_widths[row]
      if min_col and col < min_col then
        vim.fn.cursor(row + 1, min_col)
      end
    end,
  })

  -- Header field navigation: <Tab> / <S-Tab> jumps between To / Cc / Bcc / Subject / Body
  -- while leaving <Tab> untouched inside the message body.
  local function jump_header(delta)
    local row = vim.api.nvim_win_get_cursor(0)[1]
    if row > body_line then
      return false
    end
    local target = row + delta
    if target < 1 then
      target = 1
    elseif target > body_line + 1 then
      target = body_line + 1
    end
    local line = vim.api.nvim_buf_get_lines(bufnr, target - 1, target, false)[1] or ''
    vim.api.nvim_win_set_cursor(0, { target, math.max(0, #line - 1) })
    return true
  end

  vim.keymap.set('i', '<Tab>', function()
    if vim.api.nvim_win_get_cursor(0)[1] <= body_line then
      jump_header(1)
      vim.cmd('startinsert!')
    else
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<Tab>', true, false, true), 'n', false)
    end
  end, { buffer = bufnr, silent = true })

  vim.keymap.set('i', '<S-Tab>', function()
    if vim.api.nvim_win_get_cursor(0)[1] <= body_line + 1 then
      local cur = vim.api.nvim_win_get_cursor(0)[1]
      local target = math.max(1, cur - 1)
      local line = vim.api.nvim_buf_get_lines(bufnr, target - 1, target, false)[1] or ''
      vim.api.nvim_win_set_cursor(0, { target, math.max(0, #line - 1) })
      vim.cmd('startinsert!')
    else
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<S-Tab>', true, false, true), 'n', false)
    end
  end, { buffer = bufnr, silent = true })

  vim.keymap.set('n', '<Tab>', function()
    if not jump_header(1) then
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<Tab>', true, false, true), 'n', false)
    end
  end, { buffer = bufnr, silent = true })

  vim.keymap.set('n', '<S-Tab>', function()
    if vim.api.nvim_win_get_cursor(0)[1] <= body_line + 1 then
      local cur = vim.api.nvim_win_get_cursor(0)[1]
      local target = math.max(1, cur - 1)
      local line = vim.api.nvim_buf_get_lines(bufnr, target - 1, target, false)[1] or ''
      vim.api.nvim_win_set_cursor(0, { target, math.max(0, #line - 1) })
    else
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<S-Tab>', true, false, true), 'n', false)
    end
  end, { buffer = bufnr, silent = true })

  -- Smart initial cursor placement:
  -- On reply/reply_all, To & Subject are already filled -> jump straight to body.
  -- On write/forward, jump to the first empty required field (To / Subject).
  vim.api.nvim_buf_call(bufnr, function()
    local mode = vim.b[bufnr].himalaya_compose_mode
    local bufname = vim.api.nvim_buf_get_name(bufnr)
    local is_reply = mode == 'reply' or mode == 'reply_all' or bufname:find('reply') ~= nil
    if not is_reply then
      local lines = vim.api.nvim_buf_get_lines(bufnr, 0, body_line, false)
      for i, line in ipairs(lines) do
        local name = line:match('^([%a][%a%-]*):')
        local lname = name and name:lower() or ''
        local _, label_end = line:find(':%s*')
        if label_end and #line == label_end and (lname ~= 'cc' and lname ~= 'bcc') then
          -- Empty primary value: position cursor after ": " and enter insert mode
          vim.fn.cursor(i, label_end + 1)
          vim.cmd('startinsert!')
          return
        end
      end
    end
    local target_row = math.min(body_line + 1, vim.api.nvim_buf_line_count(bufnr))
    vim.fn.cursor(target_row, 1)
    local body_first = vim.api.nvim_buf_get_lines(bufnr, target_row - 1, target_row, false)[1] or ''
    if is_reply and body_first == '' then
      vim.cmd('startinsert!')
    end
  end)

  vim.api.nvim_create_autocmd('BufWriteCmd', {
    group = group,
    buffer = bufnr,
    callback = function()
      compose.save_draft(bufnr)
    end,
  })

  vim.api.nvim_create_autocmd('BufHidden', {
    group = group,
    buffer = bufnr,
    callback = function(ev)
      compose.process_draft(ev.buf)
    end,
  })

  local keybinds = require('himalaya.keybinds')
  keybinds.define(bufnr, {
    {
      'n',
      '<C-s>',
      function()
        compose.confirm_send(bufnr)
      end,
      'email-send',
    },
    {
      'i',
      '<C-s>',
      function()
        vim.cmd('stopinsert')
        compose.confirm_send(bufnr)
      end,
      'email-send-insert',
    },
    {
      'n',
      'gs',
      function()
        compose.confirm_send(bufnr)
      end,
      'email-send-normal',
    },
    {
      'n',
      'gm',
      function()
        compose.toggle_markdown(bufnr)
      end,
      'email-toggle-markdown-compose',
    },
    {
      'n',
      'gp',
      function()
        compose.preview(bufnr)
      end,
      'email-preview',
    },
    { 'n', '?', keybinds.show_help, 'help' },
  })

  M.update_winbar(bufnr)
end

return M
