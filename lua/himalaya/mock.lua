local config = require('himalaya.config')
local data = require('himalaya.mock.data')

local M = {}

local noop_handle = {
  kill = function() end,
  wait = function() end,
}

--- Build the full subcmd string from opts (same logic as request._build_cmd).
--- Table arguments (e.g. from account.flag()) are joined with spaces.
--- @param opts table
--- @return string
local function subcmd(opts)
  local args = opts.args or {}
  if #args > 0 then
    local flat = {}
    for _, a in ipairs(args) do
      if type(a) == 'table' then
        flat[#flat + 1] = table.concat(a, ' ')
      else
        flat[#flat + 1] = a
      end
    end
    return string.format(opts.cmd, unpack(flat))
  end
  return opts.cmd
end

--- Schedule on_data callback to preserve async behavior.
--- @param opts table
--- @param result any
local function deliver(opts, result)
  if opts.is_stale and opts.is_stale() then
    return
  end
  vim.schedule(function()
    if opts.is_stale and opts.is_stale() then
      return
    end
    if opts.on_data then
      local rows, meta = require('himalaya.domain.v3').unwrap(result)
      opts.on_data(rows, meta)
    end
    vim.cmd('redraw')
  end)
end

--- Check whether mock mode is active.
--- @return boolean
function M.enabled()
  return config.get().mock == true
end

--- Check whether a single v3 envelope matches a v3 query (pimdir SEARCH 8
--- subset: field:value terms with subject/from/to/body, is:<flag>, tag:<kw>,
--- `or`, `not`, quoted phrases, bare words; date: terms pass everything).
--- @param env table
--- @param query string
--- @return boolean
local function envelope_matches(env, query)
  if not query or query == '' then
    return true
  end
  local q = query:lower()

  local subj = (env.subject or ''):lower()
  local fa = env.from and env.from[1] or {}
  local from_name = ((fa.name or '')):lower()
  local from_addr = ((fa.email or fa.addr or '')):lower()

  local function flag_has(iana)
    return require('himalaya.domain.v3').has_flag(env, iana)
  end
  local function tag_has(kw)
    for _, f in ipairs(env.flags or {}) do
      if type(f) == 'table' and (f.iana == nil or f.iana == vim.NIL) then
        local raw = (f.raw or ''):lower()
        if raw == kw or raw == '\\' .. kw then
          return true
        end
      end
    end
    return false
  end

  local function term_match(term)
    local field, value = term:match('^([%a]+):"?([^"]*)"?$')
    if not field then
      return subj:find(term, 1, true) or from_name:find(term, 1, true) or from_addr:find(term, 1, true)
    elseif field == 'date' then
      return true -- fixtures are small: date filtering is not simulated
    elseif field == 'is' then
      if value == 'unread' then
        return not flag_has('seen')
      elseif value == 'read' then
        return flag_has('seen')
      end
      return flag_has(value)
    elseif field == 'tag' then
      return tag_has(value)
    elseif field == 'has' then
      return env.hasAttachment == true
    elseif field == 'subject' or field == 'body' then
      return subj:find(value, 1, true) ~= nil
    elseif field == 'from' then
      return from_name:find(value, 1, true) ~= nil or from_addr:find(value, 1, true) ~= nil
    elseif field == 'to' then
      local ta = env.to and env.to[1] or {}
      return ((ta.email or ta.addr or '')):lower():find(value, 1, true) ~= nil
    end
    return true -- unknown fields never filter the fixture set
  end

  -- tokens: quoted phrases kept whole
  local toks = {}
  for tok in q:gmatch('"[^"]+"') do
    toks[#toks + 1] = tok
  end
  local rest = q:gsub('"[^"]+"', ' ')
  for tok in rest:gmatch('%S+') do
    toks[#toks + 1] = tok
  end
  if #toks == 0 then
    return true
  end

  -- disjuncts separated by 'or'; conjuncts by juxtaposition / 'and';
  -- 'not' negates the following term
  local disj_strings, cur = {}, {}
  for _, tok in ipairs(toks) do
    if tok == 'or' then
      disj_strings[#disj_strings + 1] = cur
      cur = {}
    elseif tok ~= 'and' then
      cur[#cur + 1] = tok
    end
  end
  disj_strings[#disj_strings + 1] = cur

  for _, conj in ipairs(disj_strings) do
    local i, ok = 1, true
    while i <= #conj do
      local tok = conj[i]:gsub('^[%(]+', ''):gsub('[%)]+$', '')
      if tok == '' then
        i = i + 1
      elseif tok == 'not' then
        if i < #conj then
          ok = ok and not term_match(conj[i + 1])
          i = i + 2
        else
          i = i + 1
        end
      elseif tok:sub(1, 1) == '-' and #tok > 1 then
        ok = ok and not term_match(tok:sub(2))
        i = i + 1
      else
        ok = ok and term_match(tok)
        i = i + 1
      end
    end
    if ok then
      return true
    end
  end
  return false
end

--- Mock replacement for request.json().
--- @param opts table  same shape as request.json opts
--- @return table handle  noop handle with kill/wait methods
function M.json(opts)
  local cmd = subcmd(opts)

  local result
  if cmd:match('^mailbox list') then
    result = data.folders()
  elseif cmd:match('^envelope') then
    local args = opts.args or {}
    local folder = args[2] or 'INBOX'
    local page_size = tonumber(args[3]) or 25
    local page = tonumber(args[4]) or 1
    local qry = args[5] or ''
    local filter = qry ~= '' and function(env)
      return envelope_matches(env, qry)
    end or nil
    result = data.envelopes(folder, page_size, page, filter)
  elseif cmd:match('^account list') then
    result = data.accounts()
  elseif cmd:match('^message read') then
    local id = cmd:match('(%d+)%s*$')
    local raw = data.message_body(id)
    local hdrs = {}
    local body_start = 1
    local lines = vim.split(raw:gsub('\r', ''), '\n', { plain = true })
    for i, l in ipairs(lines) do
      if l == '' then
        body_start = i + 1
        break
      end
      local k, v = l:match('^([%a][%a%-]*):%s*(.*)$')
      if k then
        hdrs[k:lower()] = v
      end
    end
    result = {
      id = tostring(id or ''),
      headers = {
        from = hdrs.from and { { name = '', email = hdrs.from } } or {},
        to = hdrs.to and { { name = '', email = hdrs.to } } or {},
        subject = hdrs.subject or '',
        date = hdrs.date or '',
      },
      text = table.concat(lines, '\n', body_start),
      parts = {},
    }
  elseif cmd:match('^message add') then
    result = { id = 'draft-1', saved = true, sent = false, queued = false, errors = {} }
  else
    result = {}
  end

  deliver(opts, result)
  return noop_handle
end

--- Mock replacement for request.plain().
--- @param opts table  same shape as request.plain opts
--- @return table handle  noop handle with kill/wait methods
function M.plain(opts)
  local cmd = subcmd(opts)

  local result
  if cmd:match('^message read') then
    local id = cmd:match('(%d+)%s*$')
    result = data.message_body(id)
  elseif cmd:match('^message forward') then
    local id = cmd:match('(%d+)%s*$')
    result = data.forward_template(id)
  elseif cmd:match('^message reply') then
    local id = cmd:match('(%d+)%s*$')
    result = data.reply_template(id)
  elseif cmd:match('^message compose') then
    result = data.write_template()
  elseif cmd:match('^message send') then
    result = ''
  elseif cmd:match('^message add') then
    result = ''
  elseif cmd:match('^flag') then
    result = ''
  elseif cmd:match('^message delete') then
    result = ''
  elseif cmd:match('^message copy') then
    result = ''
  elseif cmd:match('^message move') then
    result = ''
  elseif cmd:match('^attachment download') then
    result = ''
  else
    result = ''
  end

  deliver(opts, result)
  return noop_handle
end

return M
