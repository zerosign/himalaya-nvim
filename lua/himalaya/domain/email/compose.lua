local request = require('himalaya.request')
local log = require('himalaya.log')
local account_state = require('himalaya.state.account')
local win = require('himalaya.ui.win')

local M = {}

local account_flag = account_state.flag

local function context_email_id()
  return require('himalaya.domain.email').context_email_id()
end

--- Set buffer content, replacing carriage returns and trailing blank line.
--- @param content string
local function set_buffer_content(content)
  vim.bo.modifiable = true
  vim.cmd('silent! %d')
  local lines = vim.split(content:gsub('\r', ''), '\n')
  vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  -- Remove trailing empty line (matches VimScript `$d`)
  local last = vim.api.nvim_buf_line_count(0)
  if last > 1 and vim.api.nvim_buf_get_lines(0, last - 1, last, false)[1] == '' then
    vim.api.nvim_buf_set_lines(0, last - 1, last, false, {})
  end
end

--- Append a signature to the given buffer (blank line + signature lines).
--- @param bufnr number
--- @param sig string
local function append_signature(bufnr, sig)
  local lines = vim.split(sig, '\n')
  local last = vim.api.nvim_buf_line_count(bufnr)
  vim.api.nvim_buf_set_lines(bufnr, last, last, false, { '' })
  vim.api.nvim_buf_set_lines(bufnr, last + 1, last + 1, false, lines)
end

local COMPOSE_HEADERS = { 'To', 'Cc', 'Bcc', 'Subject' }

--- Ensure To, Cc, Bcc, Subject exist in the header block (with trailing space on empty lines)
--- so the user can fill targets directly without manually typing header names.
--- @param content string
--- @param prefill_to? string
--- @return string
function M._normalize_headers(content, prefill_to)
  local normalized = (content or ''):gsub('\r\n', '\n'):gsub('\r', '')
  local lines = vim.split(normalized, '\n', { plain = true })

  local header_end = #lines
  for i, l in ipairs(lines) do
    if l == '' then
      header_end = i - 1
      break
    end
  end

  local seen = {}
  local out_headers = {}
  local from_idx = 0
  for i = 1, header_end do
    local line = lines[i]
    local k, v = line:match('^([%a][%a%-]*):%s*(.*)$')
    if k then
      local lk = k:lower()
      seen[lk] = true
      if lk == 'to' and prefill_to and prefill_to ~= '' and v == '' then
        line = k .. ': ' .. prefill_to
      elseif v == '' then
        line = k .. ': '
      end
      if lk == 'from' then
        from_idx = #out_headers + 1
      end
    end
    out_headers[#out_headers + 1] = line
  end

  local missing = {}
  for _, h in ipairs(COMPOSE_HEADERS) do
    if not seen[h:lower()] then
      if h == 'To' and prefill_to and prefill_to ~= '' then
        missing[#missing + 1] = 'To: ' .. prefill_to
      else
        missing[#missing + 1] = h .. ': '
      end
    end
  end

  if #missing > 0 then
    local insert_at = from_idx > 0 and (from_idx + 1) or (#out_headers + 1)
    for idx, hline in ipairs(missing) do
      table.insert(out_headers, insert_at + idx - 1, hline)
    end
  end

  local result = {}
  for _, l in ipairs(out_headers) do
    result[#result + 1] = l
  end
  if header_end < #lines then
    for i = header_end + 1, #lines do
      result[#result + 1] = lines[i]
    end
  else
    result[#result + 1] = ''
  end
  return table.concat(result, '\n')
end

--- Strip blank optional recipient headers (To/Cc/Bcc/Reply-To) before sending
--- so unused template fields never cause MIME address parse errors.
--- @param content string
--- @return string
function M._strip_empty_headers(content)
  local lines = vim.split((content or ''):gsub('\r\n', '\n'), '\n', { plain = true })
  local out = {}
  local in_headers = true
  for _, l in ipairs(lines) do
    if in_headers and l == '' then
      in_headers = false
      out[#out + 1] = l
    elseif
      not (
        in_headers
        and (
          l:match('^%s*[Tt][Oo]:%s*$')
          or l:match('^%s*[Cc][Cc]:%s*$')
          or l:match('^%s*[Bb][Cc][Cc]:%s*$')
          or l:match('^%s*[Rr]eply%-[Tt]o:%s*$')
        )
      )
    then
      out[#out + 1] = l
    end
  end
  return table.concat(out, '\n')
end

--- Internal: open a write/reply/forward buffer with template content.
--- @param msg string buffer name suffix
--- @param content string template content
--- @param account? string account to stamp on buffer
--- @param folder? string folder to stamp on buffer
--- @param reply_id? string email ID being replied to
--- @param mode? string compose mode ('write', 'reply', 'reply_all', 'forward')
--- @param prefill_to? string optional recipient to prefill in To:
local function open_write_buffer(msg, content, account, folder, reply_id, mode, prefill_to)
  local bufname = string.format('Himalaya/%s', msg)
  -- Prefer the reading window so the listing stays visible
  local reading_win = win.find_by_name('Himalaya/read email')
  if reading_win then
    vim.api.nvim_set_current_win(reading_win)
    vim.cmd(string.format('silent! edit %s', vim.fn.fnameescape(bufname)))
  else
    local listing_winid = vim.api.nvim_get_current_win()
    local buf = vim.fn.bufnr(bufname)
    if buf == -1 then
      buf = vim.api.nvim_create_buf(true, false)
      vim.api.nvim_buf_set_name(buf, bufname)
    end
    win.open_split(buf, listing_winid)
  end
  if account then
    vim.b.himalaya_account = account
  end
  if folder then
    vim.b.himalaya_folder = folder
  end
  if reply_id then
    vim.b.himalaya_reply_id = reply_id
  end
  if mode then
    vim.b.himalaya_compose_mode = mode
  end
  local cfg_compose = (require('himalaya.config').get().compose or {})
  vim.b.himalaya_compose_markdown = cfg_compose.markdown_html ~= false
  set_buffer_content(M._normalize_headers(content, prefill_to))
  if mode ~= 'draft' then
    local cfg = require('himalaya.config').get()
    local sig = cfg.signature
    if type(sig) == 'table' then
      sig = sig[account]
    end
    if type(sig) == 'string' and sig ~= '' then
      append_signature(vim.api.nvim_get_current_buf(), sig)
    end
  end
  vim.bo.filetype = 'himalaya-email-writing'
  vim.bo.modified = false
  require('himalaya.events').emit('ComposeOpened', {
    account = account,
    folder = folder,
    mode = mode or 'write',
    bufnr = vim.api.nvim_get_current_buf(),
    reply_id = reply_id,
  })
end

--- Compose a new email. If template is provided, use it; otherwise fetch from CLI.
--- @param template? string
--- @param to_addr? string optional recipient address(es) to prefill in To:
function M.write(template, to_addr)
  local context = require('himalaya.state.context')
  local account, folder = context.resolve()
  if template then
    open_write_buffer('edit', template, account, folder, nil, 'write', to_addr)
  else
    request.plain({
      cmd = 'message compose %s',
      args = { account_flag(account) },
      msg = 'Fetching new template',
      on_data = function(data)
        open_write_buffer('write', data, account, folder, nil, 'write', to_addr)
      end,
    })
  end
end

--- Reply to current email.
function M.reply()
  local context = require('himalaya.state.context')
  local account, folder = context.resolve()
  local id = context_email_id()
  request.plain({
    cmd = 'message reply %s -m %q %s',
    args = { account_flag(account), folder, id },
    msg = 'Fetching reply template',
    on_data = function(data)
      open_write_buffer(string.format('reply [%s]', id), data, account, folder, id, 'reply')
    end,
  })
end

--- Reply-all to current email.
function M.reply_all()
  local context = require('himalaya.state.context')
  local account, folder = context.resolve()
  local id = context_email_id()
  request.plain({
    cmd = 'message reply %s -m %q -A %s',
    args = { account_flag(account), folder, id },
    msg = 'Fetching reply all template',
    on_data = function(data)
      open_write_buffer(string.format('reply all [%s]', id), data, account, folder, id, 'reply_all')
    end,
  })
end

--- Forward current email.
function M.forward()
  local context = require('himalaya.state.context')
  local account, folder = context.resolve()
  local id = context_email_id()
  request.plain({
    cmd = 'message forward %s -m %q %s',
    args = { account_flag(account), folder, id },
    msg = 'Fetching forward template',
    on_data = function(data)
      open_write_buffer(string.format('forward [%s]', id), data, account, folder, nil, 'forward')
    end,
  })
end

--- Extract header summary fields (to, cc, bcc, subject) from a compose buffer.
--- @param bufnr number
--- @return table
local function parse_compose_summary(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local out = { to = '', cc = '', bcc = '', subject = '' }
  for _, line in ipairs(lines) do
    if line == '' then
      break
    end
    local k, v = line:match('^([%a][%a%-]*):%s*(.*)$')
    if k then
      local lk = k:lower()
      if out[lk] ~= nil then
        out[lk] = vim.trim(v)
      end
    end
  end
  return out
end

--- Save current buffer content as a draft in Himalaya Drafts (`:w`).
--- Tracks `himalaya_draft_id` across saves and replaces the previous draft copy
--- so repeated `:w` saves never leave duplicates.
--- @param bufnr? number  buffer handle (defaults to current buffer)
function M.save_draft(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if vim.b[bufnr].himalaya_sent then
    return
  end

  local account = vim.b[bufnr].himalaya_account or ''
  local draft_folder = vim.b[bufnr].himalaya_draft_folder or 'drafts'
  local old_draft_id = vim.b[bufnr].himalaya_draft_id
  local raw = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), '\n') .. '\n'
  local content = M._strip_empty_headers(raw)

  request.json({
    cmd = 'message add %s -m %q -f draft -f seen',
    args = { account_flag(account), draft_folder },
    stdin = content,
    msg = 'Saving draft',
    on_data = function(data)
      local new_id = (type(data) == 'table' and data.id and data.id ~= vim.NIL and data.id ~= '') and tostring(data.id)
        or nil
      if vim.api.nvim_buf_is_valid(bufnr) then
        vim.b[bufnr].himalaya_draft_saved = true
        vim.bo[bufnr].modified = false
        if new_id then
          vim.b[bufnr].himalaya_draft_id = new_id
          vim.b[bufnr].himalaya_draft_folder = draft_folder
        end
      end
      if new_id and old_draft_id and old_draft_id ~= '' and old_draft_id ~= new_id then
        request.plain({
          cmd = 'message delete %s -m %q %s',
          args = { account_flag(account), draft_folder, old_draft_id },
          silent = true,
          msg = 'Removing previous draft copy',
          on_data = function() end,
        })
      end
      log.info('Draft saved')
      require('himalaya.events').emit('DraftSaved', { account = account, id = new_id })
    end,
  })
end

--- Build editable RFC 5322 text from a v3 `message read --json` payload.
--- @param data table|string
--- @return string
function M._build_draft_text(data)
  if type(data) ~= 'table' or type(data.headers) ~= 'table' then
    return tostring(data or '')
  end
  local mv = require('himalaya.ui.message_view')
  local h = data.headers
  local lines = {}
  local function add_hdr(name, val)
    if val and val ~= '' then
      lines[#lines + 1] = name .. ': ' .. val
    end
  end
  add_hdr('From', mv.format_addrs(h.from))
  add_hdr('To', mv.format_addrs(h.to))
  add_hdr('Cc', mv.format_addrs(h.cc))
  add_hdr('Bcc', mv.format_addrs(h.bcc))
  add_hdr('Subject', (h.subject and h.subject ~= vim.NIL) and h.subject or '')
  if type(h.inReplyTo) == 'table' and #h.inReplyTo > 0 then
    lines[#lines + 1] = 'In-Reply-To: ' .. table.concat(h.inReplyTo, ' ')
  end
  if type(h.references) == 'table' and #h.references > 0 then
    lines[#lines + 1] = 'References: ' .. table.concat(h.references, ' ')
  end
  lines[#lines + 1] = ''
  local body = (type(data.text) == 'string' and data.text ~= vim.NIL) and data.text or ''
  for _, l in ipairs(vim.split(body:gsub('\r\n', '\n'):gsub('\r', ''), '\n', { plain = true })) do
    lines[#lines + 1] = l
  end
  return table.concat(lines, '\n')
end

--- Open an existing draft message in the compose buffer for editing (`ge` / `<CR>` in Drafts).
--- @param id? string
function M.edit_draft(id)
  local context = require('himalaya.state.context')
  local account, folder = context.resolve()
  id = id or context_email_id()
  if not id or id == '' then
    return
  end
  request.json({
    cmd = 'message read %s -m %q %s',
    args = { account_flag(account), folder, id },
    msg = string.format('Opening draft %s', id),
    on_data = function(data)
      local text = M._build_draft_text(data)
      open_write_buffer(string.format('draft [%s]', id), text, account, folder, nil, 'draft')
      local cur = vim.api.nvim_get_current_buf()
      vim.b[cur].himalaya_draft_id = tostring(id)
      vim.b[cur].himalaya_draft_folder = folder
      vim.b[cur].himalaya_draft_saved = true
    end,
  })
end

--- Check whether Markdown -> multipart/alternative compilation is enabled for a compose buffer.
--- @param bufnr? number
--- @return boolean
function M.is_markdown_enabled(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if vim.api.nvim_buf_is_valid(bufnr) then
    local buf_val = vim.b[bufnr].himalaya_compose_markdown
    if type(buf_val) == 'boolean' then
      return buf_val
    end
  end
  local cfg = require('himalaya.config').get()
  return (cfg.compose or {}).markdown_html ~= false
end

--- Toggle Markdown -> HTML multipart compilation on/off for the compose buffer.
--- @param bufnr? number
function M.toggle_markdown(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local next_val = not M.is_markdown_enabled(bufnr)
  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.b[bufnr].himalaya_compose_markdown = next_val
  end
  local md = require('himalaya.domain.email.markdown')
  if next_val and not md.has_pandoc() then
    log.warn('pandoc not found; outgoing mail will fall back to plain text')
  elseif next_val then
    log.info('Compose format: Markdown -> multipart/alternative HTML')
  else
    log.info('Compose format: plain text')
  end
  local ok_w, writing = pcall(require, 'himalaya.ui.writing')
  if ok_w then
    if writing.apply_filetype then
      writing.apply_filetype(bufnr)
    end
    if writing.update_winbar then
      writing.update_winbar(bufnr)
    end
  end
end

--- Split a raw RFC 5322 string at the first blank line into header lines and body.
--- @param content string
--- @return string[] header_lines
--- @return string body
function M._split_message(content)
  local normalized = (content or ''):gsub('\r\n', '\n')
  local lines = vim.split(normalized, '\n', { plain = true })
  for i, l in ipairs(lines) do
    if l == '' then
      local headers = {}
      for h = 1, i - 1 do
        headers[#headers + 1] = lines[h]
      end
      local body = table.concat(lines, '\n', i + 1)
      return headers, body
    end
  end
  return lines, ''
end

--- Base64-encode a string and wrap at 76 characters per RFC 2045.
--- @param text string
--- @return string
function M._chunk_base64(text)
  local encoded = vim.base64.encode(text or '')
  local chunks = {}
  for i = 1, #encoded, 76 do
    chunks[#chunks + 1] = encoded:sub(i, i + 75)
  end
  return table.concat(chunks, '\n')
end

--- Build a MIME multipart/alternative message carrying text/plain and text/html parts.
--- Filters any existing top-level Content-Type/Content-Transfer-Encoding/MIME-Version headers.
--- @param header_lines string[]
--- @param plain_body string
--- @param html_body string
--- @param boundary? string
--- @return string
function M._build_multipart_alternative(header_lines, plain_body, html_body, boundary)
  local bnd = boundary or string.format('=_himalaya_%d_%d', vim.uv.hrtime(), vim.fn.getpid())
  local out = {}
  for _, h in ipairs(header_lines) do
    local key = h:match('^([%a][%a%-]*):')
    local lkey = key and key:lower() or ''
    if lkey ~= 'content-type' and lkey ~= 'content-transfer-encoding' and lkey ~= 'mime-version' then
      out[#out + 1] = h
    end
  end
  out[#out + 1] = 'MIME-Version: 1.0'
  out[#out + 1] = string.format('Content-Type: multipart/alternative; boundary="%s"', bnd)
  out[#out + 1] = ''
  out[#out + 1] = '--' .. bnd
  out[#out + 1] = 'Content-Type: text/plain; charset=utf-8'
  out[#out + 1] = 'Content-Transfer-Encoding: base64'
  out[#out + 1] = ''
  out[#out + 1] = M._chunk_base64(plain_body)
  out[#out + 1] = ''
  out[#out + 1] = '--' .. bnd
  out[#out + 1] = 'Content-Type: text/html; charset=utf-8'
  out[#out + 1] = 'Content-Transfer-Encoding: base64'
  out[#out + 1] = ''
  out[#out + 1] = M._chunk_base64(html_body)
  out[#out + 1] = ''
  out[#out + 1] = '--' .. bnd .. '--'
  out[#out + 1] = ''
  return table.concat(out, '\n')
end

--- Prepare outgoing message payload for `message send`.
--- Compiles Markdown body via pandoc into multipart/alternative when enabled, pandoc is
--- available, and the message doesn't already carry a custom MIME Content-Type.
--- @param bufnr number
--- @param content string
--- @return string payload
--- @return string format 'multipart/alternative'|'plain'|'custom'
function M._prepare_send_payload(bufnr, content)
  if not M.is_markdown_enabled(bufnr) then
    return content, 'plain'
  end
  local header_lines, body = M._split_message(content)
  if body:match('^%s*$') then
    return content, 'plain'
  end
  for _, h in ipairs(header_lines) do
    local key, val = h:match('^([%a][%a%-]*):%s*(.*)$')
    local lkey = key and key:lower() or ''
    if lkey == 'mime-version' then
      return content, 'custom'
    end
    if lkey == 'content-type' and not val:lower():match('^text/plain') then
      return content, 'custom'
    end
  end
  local md = require('himalaya.domain.email.markdown')
  if not md.has_pandoc() then
    return content, 'plain'
  end
  local html = md.to_html(body)
  if not html then
    return content, 'plain'
  end
  return M._build_multipart_alternative(header_lines, body, html), 'multipart/alternative'
end

local function extract_header_map(header_lines)
  local map = {}
  for _, h in ipairs(header_lines) do
    local k, v = h:match('^([%a][%a%-]*):%s*(.*)$')
    if k and v ~= '' then
      map[k:lower()] = v
    end
  end
  return map
end

--- Open a read-only preview split of the compose buffer as it will look after compilation.
--- Shows rendered Markdown (via render-markdown.nvim when filetype=markdown) by default,
--- with `gh` toggling raw compiled HTML and `<C-s>`/`gs` opening send confirmation.
--- @param bufnr? number
function M.preview(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end

  local account = vim.b[bufnr].himalaya_account or ''
  local raw = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), '\n') .. '\n'
  local content = M._strip_empty_headers(raw)
  local header_lines, body = M._split_message(content)
  local hdrs = extract_header_map(header_lines)

  local md = require('himalaya.domain.email.markdown')
  local is_md = M.is_markdown_enabled(bufnr) and not body:match('^%s*$') and md.has_pandoc()
  local html = is_md and md.to_html(body) or nil
  local rendered_body = body
  if html then
    rendered_body = (md.from_html_sync and md.from_html_sync(html)) or body
  end
  local fmt_label = html and 'multipart/alternative (text/plain + text/html)' or 'text/plain'

  local mv = require('himalaya.ui.message_view')
  local ref_win = win.find_by_bufnr and win.find_by_bufnr(bufnr) or vim.api.nvim_get_current_win()
  local win_w = (ref_win and vim.api.nvim_win_is_valid(ref_win)) and vim.api.nvim_win_get_width(ref_win) or 80
  local header_rows, spans, sep_row = mv.build_header_block({
    from = hdrs.from,
    to = hdrs.to,
    cc = hdrs.cc,
    bcc = hdrs.bcc,
    subject = hdrs.subject or '(no subject)',
    format = fmt_label,
  }, math.max(40, win_w - 4))

  local clean_body = mv.clean_body_lines(rendered_body)
  local md_lines = {}
  for _, l in ipairs(header_rows) do
    md_lines[#md_lines + 1] = l
  end
  if #clean_body == 0 then
    md_lines[#md_lines + 1] = '(empty body)'
  else
    for _, l in ipairs(clean_body) do
      md_lines[#md_lines + 1] = l
    end
  end

  local html_lines = nil
  if html then
    html_lines = {}
    for _, l in ipairs(header_rows) do
      html_lines[#html_lines + 1] = l
    end
    for _, l in ipairs(vim.split(html:gsub('\r\n', '\n'), '\n', { plain = true })) do
      html_lines[#html_lines + 1] = l
    end
  end

  local pwin = win.find_by_name and win.find_by_name('Himalaya/preview') or nil
  local pbuf
  if pwin and vim.api.nvim_win_is_valid(pwin) then
    pbuf = vim.api.nvim_win_get_buf(pwin)
    vim.api.nvim_set_current_win(pwin)
  else
    local existing = vim.fn.bufnr('Himalaya/preview')
    pbuf = existing ~= -1 and existing or vim.api.nvim_create_buf(false, true)
    if existing == -1 then
      vim.api.nvim_buf_set_name(pbuf, 'Himalaya/preview')
    end
    win.open_split(pbuf, ref_win)
    pwin = vim.api.nvim_get_current_win()
  end

  vim.bo[pbuf].buftype = 'nofile'
  vim.bo[pbuf].bufhidden = 'wipe'
  vim.bo[pbuf].modifiable = true
  vim.api.nvim_buf_set_lines(pbuf, 0, -1, false, md_lines)
  vim.bo[pbuf].filetype = html and 'markdown' or 'mail'
  vim.bo[pbuf].modifiable = false
  vim.bo[pbuf].modified = false

  vim.b[pbuf].himalaya_preview_source = bufnr
  vim.b[pbuf].himalaya_preview_html = html
  vim.b[pbuf].himalaya_preview_html_lines = html_lines
  vim.b[pbuf].himalaya_preview_md_lines = md_lines
  vim.b[pbuf].himalaya_preview_mode = 'rendered'
  vim.b[pbuf].himalaya_header_spans = spans
  vim.b[pbuf].himalaya_header_sep_row = sep_row

  local ok_read, reading = pcall(require, 'himalaya.ui.reading')
  if ok_read and reading.apply_win_options and pwin and vim.api.nvim_win_is_valid(pwin) then
    reading.apply_win_options(pwin)
  end
  mv.apply_highlights(pbuf, spans, sep_row)

  local function set_preview_winbar(mode_name)
    if not (pwin and vim.api.nvim_win_is_valid(pwin)) then
      return
    end
    local hint = html and 'q close | gh html | <C-s>/gs send' or 'q close | <C-s>/gs send'
    local label = string.format('  [%s] preview [%s]  [%s]', account, mode_name, hint)
    vim.wo[pwin].winbar = '%#HimalayaHead#' .. label:gsub('%%', '%%%%')
  end
  set_preview_winbar(html and 'md->html' or 'plain')

  local function close_preview()
    local cur_win = vim.api.nvim_get_current_win()
    if #vim.api.nvim_tabpage_list_wins(0) > 1 then
      pcall(vim.api.nvim_win_close, cur_win, true)
    elseif vim.api.nvim_buf_is_valid(bufnr) then
      vim.api.nvim_win_set_buf(cur_win, bufnr)
    end
  end

  local keybinds = require('himalaya.keybinds')
  keybinds.define(pbuf, {
    { 'n', 'q', close_preview, 'preview-close' },
    { 'n', '<Esc>', close_preview, 'preview-close-esc' },
    {
      'n',
      'gh',
      function()
        if not vim.b[pbuf].himalaya_preview_html_lines then
          log.info('Plain-text mode: no HTML part generated (press gm in compose buffer to enable)')
          return
        end
        local show_raw = vim.b[pbuf].himalaya_preview_mode ~= 'html'
        vim.b[pbuf].himalaya_preview_mode = show_raw and 'html' or 'rendered'
        local next_lines = show_raw and vim.b[pbuf].himalaya_preview_html_lines or vim.b[pbuf].himalaya_preview_md_lines
        vim.bo[pbuf].modifiable = true
        vim.api.nvim_buf_set_lines(pbuf, 0, -1, false, next_lines)
        vim.bo[pbuf].filetype = show_raw and 'html' or 'markdown'
        vim.bo[pbuf].modifiable = false
        vim.bo[pbuf].modified = false
        if ok_read and reading.apply_win_options and pwin and vim.api.nvim_win_is_valid(pwin) then
          reading.apply_win_options(pwin)
        end
        mv.apply_highlights(pbuf, vim.b[pbuf].himalaya_header_spans, vim.b[pbuf].himalaya_header_sep_row)
        set_preview_winbar(show_raw and 'raw html' or 'md->html')
      end,
      'preview-toggle-html',
    },
    {
      'n',
      '<C-s>',
      function()
        close_preview()
        if vim.api.nvim_buf_is_valid(bufnr) then
          M.confirm_send(bufnr)
        end
      end,
      'preview-send',
    },
    {
      'n',
      'gs',
      function()
        close_preview()
        if vim.api.nvim_buf_is_valid(bufnr) then
          M.confirm_send(bufnr)
        end
      end,
      'preview-send-gs',
    },
  })
end

--- Prompt with a confirmation popup before sending the compose buffer.
--- @param bufnr? number  buffer handle (defaults to current buffer)
function M.confirm_send(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if vim.b[bufnr].himalaya_sent then
    log.info('Email already sent from this buffer')
    return
  end

  local summary = parse_compose_summary(bufnr)
  local targets = {}
  if summary.to ~= '' then
    targets[#targets + 1] = summary.to
  end
  if summary.cc ~= '' then
    targets[#targets + 1] = 'Cc: ' .. summary.cc
  end
  if summary.bcc ~= '' then
    targets[#targets + 1] = 'Bcc: ' .. summary.bcc
  end
  if #targets == 0 then
    log.warn('Add at least one recipient (To, Cc, or Bcc) before sending')
    return
  end

  local target_str = table.concat(targets, ', ')
  local subj_str = summary.subject ~= '' and summary.subject or '(no subject)'
  local md_ok = M.is_markdown_enabled(bufnr) and require('himalaya.domain.email.markdown').has_pandoc()
  local mode_tag = md_ok and ' [md->html]' or ' [plain]'
  local prompt = string.format('Send%s to %s — "%s"?', mode_tag, target_str, subj_str)

  vim.ui.select({ 'Send email', 'Preview', 'Save as draft', 'Cancel' }, {
    prompt = prompt,
  }, function(choice)
    if choice == 'Send email' then
      M.send(bufnr, { close_after = true })
    elseif choice == 'Preview' then
      M.preview(bufnr)
    elseif choice == 'Save as draft' then
      M.save_draft(bufnr)
    end
  end)
end

--- Send the current compose buffer.
--- @param bufnr? number  buffer handle (defaults to current buffer)
--- @param opts? table { close_after?: boolean }
function M.send(bufnr, opts)
  opts = opts or {}
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if vim.b[bufnr].himalaya_sent then
    log.info('Email already sent from this buffer')
    return
  end

  local account = vim.b[bufnr].himalaya_account or ''
  local folder = vim.b[bufnr].himalaya_folder or 'INBOX'
  local draft_id = vim.b[bufnr].himalaya_draft_id
  local draft_folder = vim.b[bufnr].himalaya_draft_folder or 'drafts'
  local raw = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), '\n') .. '\n'
  local content = M._strip_empty_headers(raw)
  local payload = M._prepare_send_payload(bufnr, content)
  local reply_id = vim.b[bufnr].himalaya_reply_id

  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.b[bufnr].himalaya_sending = true
  end

  request.plain({
    cmd = 'message send %s',
    args = { account_flag(account) },
    stdin = payload,
    msg = 'Sending email',
    on_error = function()
      if vim.api.nvim_buf_is_valid(bufnr) then
        vim.b[bufnr].himalaya_sending = false
      end
    end,
    on_data = function()
      if vim.api.nvim_buf_is_valid(bufnr) then
        vim.b[bufnr].himalaya_sending = false
        vim.b[bufnr].himalaya_sent = true
        vim.b[bufnr].himalaya_draft_id = nil
        vim.bo[bufnr].modified = false
      end
      log.info('Send [OK]')
      require('himalaya.events').emit('EmailSent', {
        account = account,
        folder = folder,
        reply_id = reply_id,
      })

      -- Clean up tracked draft once sent
      if draft_id and draft_id ~= '' then
        request.plain({
          cmd = 'message delete %s -m %q %s',
          args = { account_flag(account), draft_folder, draft_id },
          silent = true,
          msg = 'Deleting sent draft',
          on_data = function() end,
        })
      end

      -- Add "answered" flag only for replies
      if reply_id and reply_id ~= '' then
        request.plain({
          cmd = 'flag add %s -m %q -f answered %s',
          args = { account_flag(account), folder, reply_id },
          msg = 'Adding answered flag',
        })
      end

      if opts.close_after and vim.api.nvim_buf_is_valid(bufnr) then
        local winid = win.find_by_bufnr(bufnr)
        if winid and vim.api.nvim_win_is_valid(winid) and #vim.api.nvim_tabpage_list_wins(0) > 1 then
          pcall(vim.api.nvim_win_close, winid, true)
        else
          pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
        end
      end
    end,
  })
end

--- Process draft: prompt for (d)raft, (q)uit, (c)ancel.
--- Called from BufHidden so the compose buffer may already be hidden.
--- Skips the prompt if already sent, sending, or saved cleanly to Drafts.
--- @param bufnr? number  buffer handle (defaults to current buffer)
function M.process_draft(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local already_saved = vim.b[bufnr].himalaya_draft_saved and not vim.bo[bufnr].modified
  if vim.b[bufnr].himalaya_sending or vim.b[bufnr].himalaya_sent or already_saved then
    if vim.api.nvim_buf_is_valid(bufnr) then
      vim.b[bufnr].himalaya_sent = false
    end
    return
  end
  local ok, err = pcall(function()
    while true do
      local choice = vim.fn.input('(d)raft, (q)uit or (c)ancel? ')
      choice = choice:lower():sub(1, 1)
      vim.cmd('redraw | echo')

      if choice == 'd' then
        M.save_draft(bufnr)
        return
      elseif choice == 'q' or choice == '' then
        return
      elseif choice == 'c' then
        -- Re-display the hidden compose buffer instead of creating a new one
        vim.cmd('botright split')
        vim.api.nvim_win_set_buf(0, bufnr)
        return
      end
    end
  end)

  if not ok then
    log.err(tostring(err))
  end
end

return M
