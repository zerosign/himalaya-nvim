local keybinds = require('himalaya.keybinds')
local email = require('himalaya.domain.email')
local compose = require('himalaya.domain.email.compose')
local win = require('himalaya.ui.win')

local M = {}

--- Navigate to the next or previous email in the listing and read it.
--- @param direction number  +1 for next, -1 for previous
local function navigate_email(direction)
  local winid, bufnr = win.find_by_buftype({ 'listing', 'thread-listing' })
  if not winid then
    return
  end
  vim.api.nvim_win_call(winid, function()
    local row = vim.api.nvim_win_get_cursor(winid)[1]
    local line_count = vim.api.nvim_buf_line_count(bufnr)
    local new_row = row + direction
    if new_row >= 1 and new_row <= line_count then
      vim.api.nvim_win_set_cursor(winid, { new_row, 0 })
      email.read()
    end
  end)
end

--- Apply window-local options cleanly for reading buffers.
--- @param winid number
function M.apply_win_options(winid)
  if not (winid and vim.api.nvim_win_is_valid(winid)) then
    return
  end
  vim.wo[winid].foldmethod = 'expr'
  vim.wo[winid].foldexpr = "v:lua.require'himalaya.domain.email.thread'.foldexpr(v:lnum)"
  vim.wo[winid].wrap = true
  vim.wo[winid].linebreak = true
  vim.wo[winid].breakindent = true
  vim.wo[winid].showbreak = '  '
  vim.wo[winid].number = false
  vim.wo[winid].relativenumber = false
  vim.wo[winid].signcolumn = 'no'
  vim.wo[winid].statuscolumn = '  '
  vim.wo[winid].colorcolumn = ''
  vim.wo[winid].list = false
end

--- Register reading-pane keybinds on `bufnr`.
--- Exposed separately so Markdown rendering can restore binds after filetype switches.
--- @param bufnr number
function M.apply_keybinds(bufnr)
  keybinds.define(bufnr, {
    { 'n', 'gw', compose.write, 'email-write' },
    { 'n', 'gr', compose.reply, 'email-reply' },
    { 'n', 'gR', compose.reply_all, 'email-reply-all' },
    { 'n', 'gf', compose.forward, 'email-forward' },
    {
      'n',
      'ga',
      function()
        require('himalaya.domain.account').select()
      end,
      'account-select',
    },
    {
      'n',
      ']a',
      function()
        require('himalaya.domain.account').next()
      end,
      'account-next',
    },
    {
      'n',
      '[a',
      function()
        require('himalaya.domain.account').previous()
      end,
      'account-prev',
    },
    { 'n', 'gA', email.download_attachments, 'email-download-attachments' },
    { 'n', 'gC', email.select_folder_then_copy, 'email-select-folder-then-copy' },
    { 'n', 'gM', email.select_folder_then_move, 'email-select-folder-then-move' },
    { 'n', 'A', email.archive, 'email-archive' },
    { 'n', '*', email.toggle_star, 'email-toggle-star' },
    { 'n', 'gu', email.toggle_seen, 'email-toggle-seen' },
    { 'n', 'gD', email.delete, 'email-delete' },
    { 'n', 'gb', email.open_browser, 'email-open-browser' },
    {
      'n',
      'gl',
      function()
        require('himalaya.ui.message_view').open_links()
      end,
      'email-open-link',
    },
    {
      'n',
      'gx',
      function()
        require('himalaya.ui.message_view').open_link_at_cursor()
      end,
      'email-open-link-at-cursor',
    },
    {
      'n',
      'gI',
      function()
        require('himalaya.domain.email.markdown').toggle()
      end,
      'email-toggle-markdown',
    },
    {
      'n',
      'gH',
      function()
        require('himalaya.ui.message_view').open_details()
      end,
      'email-details',
    },
    {
      'n',
      ']]',
      function()
        navigate_email(1)
      end,
      'email-next',
    },
    {
      'n',
      '[[',
      function()
        navigate_email(-1)
      end,
      'email-previous',
    },
    { 'n', '?', keybinds.show_help, 'help' },
  })
end

--- Set up the reading buffer: options, syntax, and keybinds.
--- @param bufnr number
function M.setup(bufnr)
  vim.bo[bufnr].bufhidden = 'wipe'
  vim.bo[bufnr].buftype = 'nofile'
  vim.bo[bufnr].filetype = 'mail'
  vim.bo[bufnr].modifiable = false

  local winid = win.find_by_bufnr(bufnr)
  if winid then
    M.apply_win_options(winid)
  else
    vim.api.nvim_buf_call(bufnr, function()
      M.apply_win_options(vim.api.nvim_get_current_win())
    end)
  end

  M.apply_keybinds(bufnr)

  keybinds.register_which_key_groups(bufnr, {
    { ']', 'Next' },
    { '[', 'Prev' },
  })

  local account = vim.b[bufnr].himalaya_account or ''
  local folder = vim.b[bufnr].himalaya_folder or ''
  local email_id = vim.b[bufnr].himalaya_current_email_id or ''
  local meta = vim.b[bufnr].himalaya_message_meta
  local hints = {}
  if type(meta) == 'table' then
    if meta.attachment_count and meta.attachment_count > 0 then
      hints[#hints + 1] = string.format('%d file%s', meta.attachment_count, meta.attachment_count == 1 and '' or 's')
    end
    if meta.has_html then
      hints[#hints + 1] = 'gI: html'
    end
    hints[#hints + 1] = 'gH: details'
  end
  local suffix = #hints > 0 and ('  [' .. table.concat(hints, ' | ') .. ']') or ''
  local label = string.format('  [%s] [%s] email %s%s', account, folder, email_id, suffix)
  if winid then
    vim.wo[winid].winbar = '%#HimalayaHead#' .. label:gsub('%%', '%%%%')
  end
end

return M
