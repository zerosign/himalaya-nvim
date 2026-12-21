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
  local prompt = string.format('Send to %s — "%s"?', target_str, subj_str)

  vim.ui.select({ 'Send email', 'Save as draft', 'Cancel' }, {
    prompt = prompt,
  }, function(choice)
    if choice == 'Send email' then
      M.send(bufnr, { close_after = true })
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
  local reply_id = vim.b[bufnr].himalaya_reply_id

  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.b[bufnr].himalaya_sending = true
  end

  request.plain({
    cmd = 'message send %s',
    args = { account_flag(account) },
    stdin = content,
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
