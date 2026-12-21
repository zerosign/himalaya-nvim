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

function M.available()
  local c = md_cfg()
  return c.enabled ~= false and vim.fn.executable(c.binary or 'pandoc') == 1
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
  local c = md_cfg()
  vim.system({
    c.binary or 'pandoc',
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
