--- himalaya CLI v3 compatibility layer.
---
--- The plugin was written against the v1-era CLI dialect: a global
--- `--output json|plain`, `--folder`, `folder list`, flat envelope arrays,
--- flags as strings (`'Seen'`), `has_attachment`, `message export`, the
--- `template` family, `envelope thread`, and an `order by` query clause.
--- v3 renamed/reshaped all of it; this module normalizes v3 output back to
--- the internal shapes so domain/UI code stays untouched, and translates
--- the v1 query DSL to the pimdir SEARCH §8 grammar v3 accepts.
local M = {}

local function capitalize(s)
  return (s:gsub('^%l', string.upper))
end

--- v3 Envelope -> internal (v1) shape. Idempotent for v1/mock data.
--- flags: [{iana,raw}] -> {'Seen','Answered','Flagged','Draft',...} (iana
--- capitalized to match the renderer's comparisons; bare keywords keep raw).
--- from/to: [{name,email},...] -> the single {name,addr} object the
--- renderer, initials and tree sort expect (extra .email alias for safety).
--- hasAttachment -> has_attachment.
function M.envelope(env)
  if type(env) ~= 'table' then
    return env
  end

  local out = {}
  for _, f in ipairs(env.flags or {}) do
    if type(f) == 'table' then
      local iana = f.iana
      if iana and iana ~= vim.NIL and iana ~= '' then
        out[#out + 1] = capitalize(iana)
      elseif f.raw and f.raw ~= vim.NIL and f.raw ~= '' then
        out[#out + 1] = f.raw
      end
    elseif type(f) == 'string' then
      out[#out + 1] = f
    end
  end
  env.flags = out

  if env.has_attachment == nil then
    env.has_attachment = env.hasAttachment
  end

  for _, field in ipairs({ 'from', 'to' }) do
    local v = env[field]
    if type(v) == 'table' and v[1] ~= nil and v.name == nil then
      local a = v[1]
      local addr = a.email
      if addr == nil or addr == vim.NIL then
        addr = a.addr or ''
      end
      env[field] = { name = a.name or '', addr = addr, email = addr }
    end
  end

  return env
end

--- Wrap a v3 listing object ({envelopes|mailboxes|accounts|attachments,
--- errors, total, nextPage}) as the plain array the plugin expects, keeping
--- the metadata fields on the array table so probe/paging can use them.
function M.output(data)
  if type(data) ~= 'table' then
    return data
  end

  local rows
  if type(data.envelopes) == 'table' then
    rows = data.envelopes
    for _, e in ipairs(rows) do
      M.envelope(e)
    end
  elseif type(data.mailboxes) == 'table' then
    rows = data.mailboxes
  elseif type(data.accounts) == 'table' then
    rows = data.accounts
  elseif type(data.attachments) == 'table' then
    rows = data.attachments
    for _, a in ipairs(rows) do
      a.name = a.name or a.filename
    end
  else
    return data
  end

  local meta = {
    total = (data.total ~= nil and data.total ~= vim.NIL) and data.total or nil,
    next_page = (data.nextPage ~= nil and data.nextPage ~= vim.NIL) and data.nextPage or nil,
    errors = (type(data.errors) == 'table' and #data.errors > 0) and data.errors or nil,
  }
  -- Metadata goes through __index, NOT real keys: callers store this array
  -- in buffer vars (vim.b.himalaya_envelopes), and viml conversion rejects
  -- mixed integer/string tables with E5100.
  return setmetatable(rows, { __index = meta })
end

--- Thread edges from a flat listing, replacing v3's removed `envelope
--- thread`: v3 Envelopes carry messageId + inReplyTo, so parent/child pairs
--- are resolvable locally. Matches the v1 wire shape exactly: every thread
--- head gets a ghost edge {parent={id='0'}, env, 0}, every reply a real
--- {parent_env, env, 0}; tree.build() re-derives depth from the graph.
function M.thread_edges(envelopes)
  local by_mid = {}
  for _, e in ipairs(envelopes) do
    local mid = e.messageId
    if mid and mid ~= vim.NIL and mid ~= '' then
      by_mid[mid] = e
    end
  end

  local ghost = nil

  local function ghost_edge(e)
    if not ghost then
      ghost = { id = '0', from = { name = '', addr = '' }, subject = '', date = '', flags = {} }
    end
    return { ghost, e, 0 }
  end

  local edges = {}
  for _, e in ipairs(envelopes) do
    local parent
    local refs = e.inReplyTo
    if type(refs) == 'table' then
      for _, ref in ipairs(refs) do
        local cand = by_mid[ref]
        if cand and cand ~= e then
          parent = cand
          break
        end
      end
    end
    if parent then
      edges[#edges + 1] = { parent, e, 0 }
    else
      edges[#edges + 1] = ghost_edge(e)
    end
  end
  return edges
end

--- Client-side replacement for the dropped `order by` clause. v3 listings
--- arrive newest-first, matching the default 'date desc'; 'date asc' is the
--- exact inverse, other fields sort within each fetched batch.
function M.sort_envs(envs, sort)
  if not sort or sort == '' or sort == 'date desc' then
    return envs
  end
  local field, dir = sort:match('^(%a+)%s+(%a+)$')
  if not field then
    return envs
  end
  if field == 'date' then
    if dir == 'asc' then
      local copy = {}
      for i = #envs, 1, -1 do
        copy[#copy + 1] = envs[i]
      end
      return copy
    end
    return envs
  end

  local tree = require('himalaya.domain.email.tree')
  local function key(env)
    if field == 'subject' then
      return env.subject or ''
    elseif field == 'from' or field == 'to' then
      local a = env[field]
      if type(a) == 'table' then
        return a.name or a.addr or ''
      end
      return a or ''
    elseif field == 'date' then
      return tree.date_to_epoch(env.date or '')
    end
    return ''
  end

  local sorted = {}
  for _, e in ipairs(envs) do
    sorted[#sorted + 1] = e
  end
  table.sort(sorted, function(a, b)
    local ka, kb = key(a), key(b)
    if dir == 'asc' then
      return ka < kb
    end
    return ka > kb
  end)
  return sorted
end

--- Return thread edges for a fetch payload, transparently accepting either
--- a flat envelope array (v3: synthesize locally) or prebuilt edge tuples
--- (v1 wire shape / mock data). Edge tuples lack .id and have [1]/[2]
--- sub-tables; envelopes always carry .id.
function M.as_edges(data)
  local first = data and data[1]
  if type(first) == 'table' and first.id == nil and first[1] ~= nil and first[2] ~= nil then
    return data
  end
  return M.thread_edges(data or {})
end

--- Map v1 query fragments (what the search popup builds: `from john`,
--- `flag Seen`, `after 2026-12-01`, ` and `, `not`) to the v3 pimdir
--- SEARCH §8 grammar (`field:value`, `is:<flag>`, `date:a..b`,
--- juxtaposed AND, `or`/`not`/parens unchanged).
local FLAG_TERMS = {
  seen = 'is:read',
  unread = 'is:unread',
  flagged = 'is:flagged',
  answered = 'is:answered',
  draft = 'is:draft',
}

function M.query(v1_query)
  if type(v1_query) ~= 'string' or v1_query == '' then
    return ''
  end
  local s = v1_query

  -- backslash-escaped spaces (v1 quoting) -> quoted phrases (v3)
  s = s:gsub('([^%s\\]-)\\ (%S-)%s*', function(a, b)
    return '"' .. a .. ' ' .. b .. '" '
  end)
  -- flag: <name> -> is:<x> / tag:<name>
  s = s:gsub('(%f[%w])flag%s+([%w%-]+)', function(pre, name)
    local term = FLAG_TERMS[name:lower()]
    if term then
      return pre .. term
    end
    return pre .. 'tag:' .. name:lower()
  end)
  -- date/after/before -> date: ranges
  s = s:gsub('(%f[%w])after%s+([%w:%-%.%+]+)', '%1date:%2..')
  s = s:gsub('(%f[%w])before%s+([%w:%-%.%+]+)', '%1date:..%2')
  s = s:gsub('(%f[%w])date%s+([%w:%-%.%+]+)', '%1date:%2')
  -- keyword fields -> field:value (frontier uncaptured: LuaJIT misbehaves
  -- on `(%f[%w])(a|b|c)` alternation captures)
  for _, kw in ipairs({ 'from', 'to', 'cc', 'bcc', 'subject', 'body' }) do
    s = s:gsub('%f[%w]' .. kw .. '%s+', kw .. ':')
  end
  -- 'and' is juxtaposition in v3; drop the token
  s = s:gsub('%f[%w]and%s+', '')
  -- collapse whitespace introduced above
  s = s:gsub('%s+', ' '):gsub('^%s*(.-)%s*$', '%1')
  return s
end

--- Command templates for paged envelope fetches, dispatching between
--- `list` (no query) and `search` (v3 has no query clause on list).
--- Args are always {acct_flag, folder, page_size, page[, query]}.
function M.list_cmd(qry)
  if qry and qry ~= '' then
    return 'envelope search %s -m %q --page-size %d --page %d %q'
  end
  return 'envelope list %s -m %q --page-size %d --page %d'
end

function M.list_args(acct_flag, folder, page_size, page, qry)
  if qry and qry ~= '' then
    return { acct_flag, folder, page_size, page, qry }
  end
  return { acct_flag, folder, page_size, page }
end

return M
