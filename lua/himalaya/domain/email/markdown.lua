--- HTML -> Markdown reading, text-native.
---
--- Emails with HTML bodies are converted through pandoc (`gfm-raw_html`)
--- and shown as Markdown in the reading buffer: no browser, no image
--- protocol, no image.nvim — works in foot and over plain ssh. With
--- render-markdown.nvim (or any markdown viewer) active this gives rich
--- HTML mail a proper in-editor appearance. `gI` toggles between the
--- original text and the converted view.
---
--- TODO(image): if inline image display is ever wanted (remote images in
--- HTML mail, signatures), implement it on Neovim 0.13's native
--- `vim.ui.img` API — built in, no plugin, terminal protocol handled by
--- nvim. Explicitly out of scope for now: text-first is the design.
local log = require('himalaya.log')

local M = {}

local function md_cfg()
  return require('himalaya.config').get().html_markdown or {}
end

--- Configured pandoc binary name/path.
--- @return string
function M.binary()
  return md_cfg().binary or 'pandoc'
end

--- Check whether the configured pandoc binary is executable.
--- @return boolean
function M.has_pandoc()
  return vim.fn.executable(M.binary()) == 1
end

function M.available()
  local c = md_cfg()
  return c.enabled ~= false and M.has_pandoc()
end

--- Cheap HTML sniff: doctype/root tags up front, or >=3 opening tags
--- in the first chunk of the body.
--- @param text string
--- @return boolean
function M.looks_like_html(text)
  if not text or #text < 32 then
    return false
  end
  local head = text:sub(1, 4096):lower()
  if head:find('<html') or head:find('<!doctype html') or head:find('<body') then
    return true
  end
  local tags = 0
  for _ in head:gmatch('<[a-z][a-z0-9]*') do
    tags = tags + 1
    if tags >= 3 then
      return true
    end
  end
  return false
end

--- Convert HTML to GitHub-flavored Markdown via pandoc.
--- @param html string
--- @param on_done fun(markdown: string|nil)
function M.convert(html, on_done)
  vim.system({
    M.binary(),
    '-f',
    'html-native',
    '-t',
    'gfm-raw_html',
    '--wrap=none',
  }, { text = true, stdin = html }, function(result)
    vim.schedule(function()
      on_done(result.code == 0 and result.stdout or nil)
    end)
  end)
end

local EMAIL_HTML_CSS = table.concat({
  'body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; line-height: 1.5; color: #222; }',
  'pre, code { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-size: 0.92em; background: #f6f8fa; border-radius: 3px; }',
  'pre { padding: 10px 12px; overflow-x: auto; }',
  'code { padding: 1px 4px; }',
  'pre code { padding: 0; background: none; }',
  'blockquote { margin: 0.6em 0; padding-left: 12px; border-left: 3px solid #d0d7de; color: #57606a; }',
  'table { border-collapse: collapse; margin: 0.6em 0; }',
  'th, td { border: 1px solid #d0d7de; padding: 6px 10px; text-align: left; }',
}, '\n')

--- Wrap an HTML fragment in a minimal email-safe HTML document for Gmail/HTML clients.
--- @param fragment string
--- @return string
function M.wrap_email_html(fragment)
  local body = (fragment or ''):gsub('\r\n', '\n'):gsub('%s+$', '')
  return table.concat({
    '<!DOCTYPE html>',
    '<html>',
    '<head>',
    '<meta charset="utf-8">',
    '<style>',
    EMAIL_HTML_CSS,
    '</style>',
    '</head>',
    '<body>',
    body,
    '</body>',
    '</html>',
    '',
  }, '\n')
end

--- Synchronously convert Markdown (GFM) into a styled email HTML document via pandoc.
--- Returns nil when pandoc is unavailable, conversion fails, or input is blank.
--- @param md string
--- @return string|nil
function M.to_html(md)
  if type(md) ~= 'string' or md:match('^%s*$') or not M.has_pandoc() then
    return nil
  end
  local result = vim
    .system({
      M.binary(),
      '-f',
      'gfm',
      '-t',
      'html',
      '--wrap=none',
    }, { text = true, stdin = md })
    :wait()
  if result.code ~= 0 or not result.stdout or result.stdout == '' then
    return nil
  end
  return M.wrap_email_html(result.stdout)
end

--- Synchronously convert an HTML email document back into GFM Markdown via pandoc.
--- Used by pre-send preview so Neovim's Markdown renderer displays the compiled result.
--- @param html string
--- @return string|nil
function M.from_html_sync(html)
  if type(html) ~= 'string' or html:match('^%s*$') or not M.has_pandoc() then
    return nil
  end
  local result = vim
    .system({
      M.binary(),
      '-f',
      'html-native',
      '-t',
      'gfm-raw_html',
      '--wrap=none',
    }, { text = true, stdin = html })
    :wait()
  if result.code ~= 0 or not result.stdout then
    return nil
  end
  return result.stdout
end

--- Split a reading buffer into (header_end_line, body_start_line):
--- headers run until the first blank line after a `Header:`-looking start.
--- @param lines string[]
--- @return number? body_start  1-based index of the first body line
local function body_start(lines)
  if not (lines[1] or ''):match('^[%a][%a%-]*:%s') then
    return nil
  end
  for i, l in ipairs(lines) do
    if l == '' then
      if i >= #lines then
        return nil
      end
      return i + 1
    end
  end
  return nil
end

--- Toggle a reading buffer between its original view and a Markdown
--- rendering of the HTML body. `buf` may be a buffer number (auto path)
--- or nil for the current buffer (keybinding).
--- @param buf? number
--- @param opts? table { silent?: boolean }
function M.toggle(buf, opts)
  buf = buf or vim.api.nvim_get_current_buf()
  local silent = opts and opts.silent
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end

  local function reapply_header_highlights()
    local ok_mv, mv = pcall(require, 'himalaya.ui.message_view')
    if ok_mv and mv.apply_highlights then
      mv.apply_highlights(buf, vim.b[buf].himalaya_header_spans, vim.b[buf].himalaya_header_sep_row)
    end
  end

  -- back to the original view
  if vim.b[buf].himalaya_md_original then
    local saved = vim.b[buf].himalaya_md_original
    vim.b[buf].himalaya_md_original = nil
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, saved.lines)
    vim.bo[buf].filetype = 'himalaya-email-reading'
    vim.bo[buf].modified = false
    reapply_header_highlights()
    if not silent then
      log.info('Original view restored')
    end
    return
  end

  if not M.available() then
    if not silent then
      log.warn('pandoc not found; install it to render HTML mail as Markdown')
    end
    return
  end

  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local html_part = vim.b[buf].himalaya_html_body
  local header_count = vim.b[buf].himalaya_header_line_count
  local start = body_start(lines)
  local body

  if type(html_part) == 'string' and html_part ~= '' then
    body = html_part
    if type(header_count) == 'number' and header_count > 0 then
      start = header_count + 1
    end
  else
    if not start then
      if not silent then
        log.info('No HTML body detected')
      end
      return
    end
    body = table.concat(lines, '\n', start)
    if not M.looks_like_html(body) then
      if not silent then
        log.info('No HTML body detected')
      end
      return
    end
  end

  local email_id = vim.b[buf].himalaya_current_email_id
  M.convert(body, function(md)
    if md == nil or not vim.api.nvim_buf_is_valid(buf) then
      if not silent then
        log.warn('pandoc conversion failed')
      end
      return
    end
    -- guard against a stale buffer having been reused for another email
    if email_id and vim.b[buf].himalaya_current_email_id ~= email_id then
      return
    end
    vim.b[buf].himalaya_md_original = { lines = lines }
    local md_lines = {}
    local keep_headers = start and (start - 1) or 0
    for i = 1, keep_headers do
      md_lines[#md_lines + 1] = lines[i]
    end
    if keep_headers > 0 and md_lines[#md_lines] ~= '' then
      md_lines[#md_lines + 1] = ''
    end
    local ok_mv, mv = pcall(require, 'himalaya.ui.message_view')
    local cleaned_md = (ok_mv and mv.clean_body_lines) and mv.clean_body_lines(md)
      or vim.split(md:gsub('\r\n', '\n'), '\n', { plain = true })
    for _, l in ipairs(cleaned_md) do
      md_lines[#md_lines + 1] = l
    end
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, md_lines)
    vim.bo[buf].filetype = 'markdown'
    vim.bo[buf].modifiable = false
    vim.bo[buf].modified = false
    -- Built-in ftplugin/markdown.vim overwrites ]] and [[; restore reading binds & opts.
    local reading_ok, reading = pcall(require, 'himalaya.ui.reading')
    if reading_ok then
      if reading.apply_keybinds then
        reading.apply_keybinds(buf)
      end
      if reading.apply_win_options then
        local winid = require('himalaya.ui.win').find_by_bufnr(buf)
        if winid then
          reading.apply_win_options(winid)
        end
      end
    end
    reapply_header_highlights()
    if not silent then
      log.info('HTML rendered as Markdown (gI toggles back)')
    end
  end)
end

--- Auto path from the read flow: convert when configured and the body is
--- HTML. No-ops silently when no HTML body is present.
--- @param bufnr number
function M.auto_render(bufnr)
  local c = md_cfg()
  if not c.auto or not M.available() then
    return
  end
  if vim.b[bufnr].himalaya_md_original then
    return
  end
  M.toggle(bufnr, { silent = true })
end

return M
