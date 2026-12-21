--- Clean email reading formatter and on-demand details popup.
--- Replaces raw MIME boilerplate with an aligned header card + divider,
--- collapses excessive blank lines, and exposes full headers/parts via gH.
local M = {}

local ns = vim.api.nvim_create_namespace('himalaya_reading_view')

function M.define_highlights()
  vim.api.nvim_set_hl(0, 'HimalayaReadLabel', { default = true, link = 'Comment' })
  vim.api.nvim_set_hl(0, 'HimalayaReadDivider', { default = true, link = 'FloatBorder' })
  vim.api.nvim_set_hl(0, 'HimalayaAttachment', { default = true, link = 'Special' })
end

--- Format byte count concisely.
--- @param bytes? number
--- @return string
function M.format_size(bytes)
  local n = tonumber(bytes) or 0
  if n >= 1024 * 1024 then
    return string.format('%.1f MB', n / (1024 * 1024))
  elseif n >= 1024 then
    return string.format('%.1f KB', n / 1024)
  end
  return string.format('%d B', n)
end

--- Format an RFC 3339 timestamp as `YYYY-MM-DD HH:MM` when possible.
--- @param raw? string
--- @return string
function M.format_date(raw)
  if type(raw) ~= 'string' or raw == '' then
    return ''
  end
  local y, m, d, hh, mm = raw:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)[T ](%d%d):(%d%d)')
  if y then
    return string.format('%s-%s-%s %s:%s', y, m, d, hh, mm)
  end
  return raw
end

--- Format an array of v3 address objects `{name, email}` into a single string.
--- @param list? table[]|string
--- @return string
function M.format_addrs(list)
  if type(list) == 'string' then
    return list
  end
  if type(list) ~= 'table' or #list == 0 then
    return ''
  end
  local out = {}
  for _, a in ipairs(list) do
    if type(a) == 'table' then
      local name = (a.name and a.name ~= vim.NIL) and a.name or ''
      local email = (a.email and a.email ~= vim.NIL) and a.email or (a.addr or '')
      if name ~= '' and email ~= '' then
        out[#out + 1] = string.format('%s <%s>', name, email)
      elseif email ~= '' then
        out[#out + 1] = email
      elseif name ~= '' then
        out[#out + 1] = name
      end
    elseif type(a) == 'string' and a ~= '' then
      out[#out + 1] = a
    end
  end
  return table.concat(out, ', ')
end

--- Clean body text: strip CRLF, drop MML part-header noise, collapse
--- consecutive blank lines to at most one, and trim outer blank lines.
--- @param text? string
--- @return string[]
function M.clean_body_lines(text)
  if type(text) ~= 'string' or text == '' then
    return {}
  end
  local raw_lines = vim.split(text:gsub('\r\n', '\n'):gsub('\r', ''), '\n', { plain = true })
  local cleaned = {}
  local blank_run = 0
  local i = 1
  while i <= #raw_lines do
    local line = raw_lines[i]
    -- Strip plain-mode MIME part summary lines like:
    --   [2] text/plain (460 B)
    --     Content-Type: text/plain; charset=utf-8
    --     Content-Transfer-Encoding: base64
    if line:match('^%[%d+%]%s+[%w%-%.]+/[%w%-%+%.;]+%s+%b()') then
      i = i + 1
      while i <= #raw_lines and raw_lines[i]:match('^%s+Content%-[%w%-]+:') do
        i = i + 1
      end
      while i <= #raw_lines and raw_lines[i]:match('^%s*$') do
        i = i + 1
      end
    else
      if line:match('^%s*$') then
        if #cleaned > 0 and blank_run == 0 then
          cleaned[#cleaned + 1] = ''
          blank_run = 1
        end
      else
        cleaned[#cleaned + 1] = line
        blank_run = 0
      end
      i = i + 1
    end
  end

  while #cleaned > 0 and cleaned[#cleaned] == '' do
    table.remove(cleaned)
  end
  return cleaned
end

local HEADER_LABELS = {
  { key = 'from', label = 'From:', hl = 'HimalayaSender' },
  { key = 'to', label = 'To:', hl = 'Normal' },
  { key = 'cc', label = 'Cc:', hl = 'Normal' },
  { key = 'bcc', label = 'Bcc:', hl = 'Normal' },
  { key = 'date', label = 'Date:', hl = 'HimalayaDate' },
  { key = 'subject', label = 'Subject:', hl = 'HimalayaSubject' },
  { key = 'files', label = 'Files:', hl = 'HimalayaAttachment' },
  { key = 'format', label = 'Format:', hl = 'HimalayaDate' },
}

local function build_header_block(values, divider_width)
  local rows = {}
  local spans = {}
  local label_col = 10 -- "Subject:  " width (9 + 1)

  for _, spec in ipairs(HEADER_LABELS) do
    local val = values[spec.key]
    if val and val ~= '' then
      local pad = string.rep(' ', math.max(1, label_col - #spec.label))
      local line = spec.label .. pad .. val
      rows[#rows + 1] = line
      spans[#spans + 1] = {
        row = #rows - 1,
        label_end = #spec.label,
        val_start = #spec.label + #pad,
        val_end = #line,
        hl = spec.hl,
      }
    end
  end

  local sep_row = nil
  if #rows > 0 then
    rows[#rows + 1] = string.rep('─', math.max(24, math.min(divider_width or 72, 88)))
    sep_row = #rows - 1
    rows[#rows + 1] = ''
  end

  return rows, spans, sep_row
end

M.build_header_block = build_header_block

--- Parse plain-text email output (used for fallback/tests) into header values + body.
local function parse_plain(raw)
  local lines = vim.split((raw or ''):gsub('\r\n', '\n'):gsub('\r', ''), '\n', { plain = true })
  if #lines > 1 and lines[#lines] == '' then
    table.remove(lines)
  end

  local headers = {}
  local body_start = 1
  if (lines[1] or ''):match('^[%a][%a%-]*:%s') then
    for i, l in ipairs(lines) do
      if l == '' then
        body_start = i + 1
        break
      end
      local k, v = l:match('^([%a][%a%-]*):%s*(.*)$')
      if k then
        headers[k:lower()] = v
      end
      if i == #lines then
        body_start = #lines + 1
      end
    end
  end

  local body_raw = table.concat(lines, '\n', body_start)
  return headers, body_raw
end

--- Build clean reading buffer content from either a v3 JSON message table
--- or a plain-text response string.
--- @param msg table|string
--- @param opts? table { divider_width?: number, account?: string, folder?: string, email_id?: string }
--- @return table result { lines, header_spans, sep_row, html, meta, header_line_count }
function M.build(msg, opts)
  opts = opts or {}
  local divider_width = opts.divider_width or 72

  local values = {}
  local body_text = ''
  local html = nil
  local attachments = {}
  local meta = {
    id = opts.email_id or '',
    account = opts.account or '',
    folder = opts.folder or '',
    headers = {},
    parts = {},
    flags = {},
    attachment_count = 0,
    has_html = false,
  }

  if type(msg) == 'table' and type(msg.headers) == 'table' then
    local h = msg.headers
    values.from = M.format_addrs(h.from)
    values.to = M.format_addrs(h.to)
    values.cc = M.format_addrs(h.cc)
    values.date = M.format_date(h.date)
    values.subject = (h.subject and h.subject ~= vim.NIL) and h.subject or ''

    for _, p in ipairs(msg.parts or {}) do
      meta.parts[#meta.parts + 1] = p
      if p.role == 'attachment' or (p.role == 'inline' and p.filename and p.filename ~= vim.NIL) then
        local name = (p.filename and p.filename ~= vim.NIL and p.filename ~= '') and p.filename or (p.mime or 'part')
        attachments[#attachments + 1] = string.format('%s (%s)', name, M.format_size(p.size))
      end
    end
    meta.attachment_count = #attachments
    if #attachments > 0 then
      values.files = table.concat(attachments, ', ')
    end

    if type(msg.text) == 'string' and msg.text ~= '' then
      body_text = msg.text
    end
    if type(msg.html) == 'string' and msg.html ~= '' then
      html = msg.html
      meta.has_html = true
    end

    meta.headers = {
      from = values.from,
      to = values.to,
      cc = values.cc,
      bcc = M.format_addrs(h.bcc),
      reply_to = M.format_addrs(h.replyTo),
      date = (h.date and h.date ~= vim.NIL) and h.date or '',
      subject = values.subject,
      message_id = (h.messageId and h.messageId ~= vim.NIL) and h.messageId or '',
      in_reply_to = type(h.inReplyTo) == 'table' and table.concat(h.inReplyTo, ', ') or '',
      list_id = (h.listId and h.listId ~= vim.NIL) and h.listId or '',
      list_unsubscribe = (h.listUnsubscribe and h.listUnsubscribe ~= vim.NIL) and h.listUnsubscribe or '',
    }
    meta.flags = msg.flags or {}
  else
    local hdrs, body_raw = parse_plain(tostring(msg or ''))
    values.from = hdrs.from or ''
    values.to = hdrs.to or ''
    values.cc = hdrs.cc or ''
    values.date = M.format_date(hdrs.date or '')
    values.subject = hdrs.subject or ''
    body_text = body_raw
    meta.headers = hdrs
  end

  local header_rows, spans, sep_row = build_header_block(values, divider_width)
  local body_lines = M.clean_body_lines(body_text)
  if #body_lines == 0 and html then
    body_lines = { '(HTML message — press gI to render Markdown)' }
  end

  local lines = {}
  for _, l in ipairs(header_rows) do
    lines[#lines + 1] = l
  end
  for _, l in ipairs(body_lines) do
    lines[#lines + 1] = l
  end
  if #lines == 0 then
    lines = { '(empty message)' }
  end

  return {
    lines = lines,
    header_spans = spans,
    sep_row = sep_row,
    header_line_count = #header_rows,
    html = html,
    meta = meta,
  }
end

--- Apply header label/value/divider extmark highlights to `bufnr`.
--- @param bufnr number
--- @param spans? table[]
--- @param sep_row? number
function M.apply_highlights(bufnr, spans, sep_row)
  if not (bufnr and vim.api.nvim_buf_is_valid(bufnr)) then
    return
  end
  M.define_highlights()
  vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)

  for _, sp in ipairs(spans or {}) do
    vim.api.nvim_buf_set_extmark(bufnr, ns, sp.row, 0, {
      end_col = sp.label_end,
      hl_group = 'HimalayaReadLabel',
      priority = 150,
    })
    if sp.val_end > sp.val_start and sp.hl ~= 'Normal' then
      vim.api.nvim_buf_set_extmark(bufnr, ns, sp.row, sp.val_start, {
        end_col = sp.val_end,
        hl_group = sp.hl,
        priority = 150,
      })
    end
  end

  if sep_row then
    local sep_line = vim.api.nvim_buf_get_lines(bufnr, sep_row, sep_row + 1, false)[1] or ''
    if #sep_line > 0 then
      vim.api.nvim_buf_set_extmark(bufnr, ns, sep_row, 0, {
        end_col = #sep_line,
        hl_group = 'HimalayaReadDivider',
        priority = 150,
      })
    end
  end
end

--- Open a floating popup showing full headers and MIME parts for `bufnr`.
--- @param bufnr? number
function M.open_details(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local meta = vim.b[bufnr].himalaya_message_meta
  if type(meta) ~= 'table' then
    require('himalaya.log').info('No extra message details available')
    return
  end

  local lines = {}
  local function add(line)
    lines[#lines + 1] = line
  end

  local flag_names = {}
  for _, f in ipairs(meta.flags or {}) do
    local name = type(f) == 'table' and (f.iana or f.raw) or f
    if name and name ~= '' then
      flag_names[#flag_names + 1] = tostring(name)
    end
  end

  add(string.format('Account:  %s', meta.account ~= '' and meta.account or '(default)'))
  add(string.format('Folder:   %s', meta.folder or ''))
  add(string.format('ID:       %s', meta.id or ''))
  if #flag_names > 0 then
    add(string.format('Flags:    %s', table.concat(flag_names, ', ')))
  end

  local h = meta.headers or {}
  local detail_headers = {
    { 'From', h.from },
    { 'To', h.to },
    { 'Cc', h.cc },
    { 'Bcc', h.bcc },
    { 'Reply-To', h.reply_to },
    { 'Date', h.date },
    { 'Subject', h.subject },
    { 'Message-ID', h.message_id },
    { 'In-Reply-To', h.in_reply_to },
    { 'List-ID', h.list_id },
    { 'Unsubscribe', h.list_unsubscribe },
  }

  add('')
  add('Headers')
  add(string.rep('─', 52))
  for _, pair in ipairs(detail_headers) do
    if pair[2] and pair[2] ~= '' then
      add(string.format('%-12s %s', pair[1] .. ':', pair[2]))
    end
  end

  if meta.parts and #meta.parts > 0 then
    add('')
    add('MIME Parts')
    add(string.rep('─', 52))
    for _, p in ipairs(meta.parts) do
      local fname = (p.filename and p.filename ~= vim.NIL and p.filename ~= '') and (' · ' .. p.filename) or ''
      local cs = (p.charset and p.charset ~= vim.NIL and p.charset ~= '') and (' [' .. p.charset .. ']') or ''
      add(
        string.format(
          '[%s] %-10s %-24s %8s%s%s',
          tostring(p.id or ''),
          tostring(p.role or ''),
          tostring(p.mime or ''),
          M.format_size(p.size),
          cs,
          fname
        )
      )
    end
  end

  local float_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[float_buf].buftype = 'nofile'
  vim.bo[float_buf].bufhidden = 'wipe'
  vim.api.nvim_buf_set_lines(float_buf, 0, -1, false, lines)
  vim.bo[float_buf].modifiable = false

  local width = 56
  for _, l in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(l) + 2)
  end
  width = math.min(width, math.max(40, vim.o.columns - 6))
  local height = math.min(#lines, math.max(10, vim.o.lines - 6))

  local win = vim.api.nvim_open_win(float_buf, true, {
    relative = 'editor',
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2),
    col = math.floor((vim.o.columns - width) / 2),
    style = 'minimal',
    border = 'rounded',
    title = ' Message Details ',
    title_pos = 'center',
  })

  vim.wo[win].wrap = true
  vim.wo[win].linebreak = true
  vim.wo[win].cursorline = true
  vim.wo[win].statuscolumn = ' '

  local function close()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end
  for _, key in ipairs({ 'q', '<Esc>', 'gH' }) do
    vim.keymap.set('n', key, close, { buffer = float_buf, nowait = true })
  end
end

local function sanitize_url(url)
  return (url:gsub('[.,;:)>%]"%\']+$', ''))
end

--- Extract unique HTTP(S) URLs from the reading buffer, HTML part, and List-Unsubscribe.
--- @param bufnr? number
--- @return string[]
function M.extract_links(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local seen = {}
  local links = {}

  local function scan_text(text)
    if type(text) ~= 'string' then
      return
    end
    for url in text:gmatch('https?://[^%s<>"]+') do
      url = sanitize_url(url)
      if url ~= '' and not seen[url] then
        seen[url] = true
        links[#links + 1] = url
      end
    end
  end

  if vim.api.nvim_buf_is_valid(bufnr) then
    for _, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
      scan_text(line)
    end
    scan_text(vim.b[bufnr].himalaya_html_body)
    local meta = vim.b[bufnr].himalaya_message_meta
    if type(meta) == 'table' and type(meta.headers) == 'table' then
      scan_text(meta.headers.list_unsubscribe)
    end
  end

  return links
end

--- Open a picker of links found in the email and launch the chosen URL via vim.ui.open.
--- @param bufnr? number
function M.open_links(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local links = M.extract_links(bufnr)
  if #links == 0 then
    require('himalaya.log').info('No links found in message')
    return
  end

  local items = {}
  for _, url in ipairs(links) do
    items[#items + 1] = { name = url }
  end
  require('himalaya.pickers').select(function(choice)
    if choice and choice ~= '' then
      vim.ui.open(choice)
    end
  end, items, { prompt = 'Open link: ' })
end

--- Open the URL under the cursor (if present) or fall back to the link picker.
--- @param bufnr? number
function M.open_link_at_cursor(bufnr)
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  local pos = 1
  while true do
    local s, e = line:find('https?://[^%s<>"]+', pos)
    if not s then
      break
    end
    if col >= s and col <= e then
      local url = sanitize_url(line:sub(s, e))
      if url ~= '' then
        vim.ui.open(url)
        return
      end
    end
    pos = e + 1
  end
  M.open_links(bufnr)
end

return M
