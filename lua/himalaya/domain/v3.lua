--- himalaya CLI v3 domain layer.
---
--- v3 is the plugin's native dialect: envelopes keep their JSON fields as
--- emitted ({iana,raw} flags, hasAttachment, messageId/inReplyTo, from/to
--- address arrays). This module only (a) unwraps v3's listing envelopes and
--- carries page metadata as a SECOND on_data argument — never on the array,
--- keeping the array pure so vim.b/buffer conversion can never hit E5100 —
--- (b) synthesizes the thread edges and sorting that v3 does not provide
--- server-side, and (c) builds the list/search command templates.
local M = {}

--- Remove vim.NIL entries recursively: v3 JSON emits explicit nulls for
--- absent fields (null subject, null name, null hasAttachment...), which
--- vim.json.decode turns into the truthy vim.NIL sentinel. `x or ''`
--- fallbacks then silently yield the sentinel, corrupting widths and
--- string ops downstream. Stripping at the decode boundary keeps every
--- consumer's plain-Lua assumptions valid.
function M.strip_nils(t)
  if type(t) ~= 'table' then
    return t
  end
  for k, v in pairs(t) do
    if v == vim.NIL then
      t[k] = nil
    elseif type(v) == 'table' then
      M.strip_nils(v)
    end
  end
  return t
end

--- Unwrap a v3 listing response: returns (rows, meta).
--- rows is a plain integer-keyed array; meta carries total/next_page/errors.
--- Pass-through payloads (mocks, plain arrays) return as-is with meta = nil.
function M.unwrap(data)
  if type(data) ~= 'table' then
    return data, nil
  end
  local rows
  if type(data.envelopes) == 'table' then
    rows = data.envelopes
  elseif type(data.mailboxes) == 'table' then
    rows = data.mailboxes
  elseif type(data.accounts) == 'table' then
    rows = data.accounts
  elseif type(data.attachments) == 'table' then
    rows = data.attachments
  else
    return data, nil
  end
  local meta
  local has_meta = (data.total ~= nil and data.total ~= vim.NIL)
    or (data.nextPage ~= nil and data.nextPage ~= vim.NIL)
    or (type(data.errors) == 'table' and #data.errors > 0)
  if has_meta then
    meta = {
      total = (data.total ~= nil and data.total ~= vim.NIL) and data.total or nil,
      next_page = (data.nextPage ~= nil and data.nextPage ~= vim.NIL) and data.nextPage or nil,
      errors = (type(data.errors) == 'table' and #data.errors > 0) and data.errors or nil,
    }
  end
  return rows, meta
end

--- Best display value for an address-array field (from/to/cc/bcc):
--- v3 emits [{name, email}, ...]; UIs want one label.
function M.addr_label(list)
  if type(list) ~= 'table' then
    return ''
  end
  local first = list[1]
  if type(first) ~= 'table' then
    return tostring(first or '')
  end
  if first.name and first.name ~= vim.NIL and first.name ~= '' then
    return first.name
  end
  return first.email or ''
end

--- First address of a v3 array as {name, email} (never nil fields).
--- Accepts the three shapes that reach renderers: a v3 array, a tree-
--- normalized single object ({name, addr}), or a bare string.
function M.addr_first(list)
  local first = list
  if type(list) == 'table' and list[1] ~= nil and list.name == nil then
    first = list[1]
  end
  if type(first) ~= 'table' then
    return { name = '', email = '' }
  end
  return {
    name = (first.name and first.name ~= vim.NIL) and first.name or '',
    email = first.email or first.addr or '',
  }
end

--- Whether a v3 Envelope has IANA flag `iana` ('seen', 'flagged', ...).
function M.has_flag(env, iana)
  for _, f in ipairs(env and env.flags or {}) do
    if type(f) == 'table' and f.iana == iana then
      return true
    end
  end
  return false
end

--- Keyword (non-IANA) flags of a v3 Envelope, as their raw strings.
function M.keyword_flags(env)
  local out = {}
  for _, f in ipairs(env and env.flags or {}) do
    if type(f) == 'table' and (f.iana == nil or f.iana == vim.NIL) and f.raw then
      out[#out + 1] = f.raw
    end
  end
  return out
end

--- Thread edges ({parent_env, child_env, depth}) synthesized from a flat v3
--- listing: v3 dropped `envelope thread`, but every Envelope carries
--- messageId/inReplyTo, so replies link locally. Thread heads get the v1
--- ghost edge {parent={id='0'}, env, 0} that tree.build() expects; depth is
--- recomputed by the walker.
function M.thread_edges(envelopes)
  local by_mid = {}
  for _, e in ipairs(envelopes or {}) do
    local mid = e.messageId
    if mid and mid ~= vim.NIL and mid ~= '' then
      by_mid[mid] = e
    end
  end

  local ghost = nil
  local edges = {}
  for _, e in ipairs(envelopes or {}) do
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
      if not ghost then
        ghost = { id = '0', from = {}, subject = '', date = '', flags = {} }
      end
      edges[#edges + 1] = { ghost, e, 0 }
    end
  end
  return edges
end

--- Client-side sort: v3 has no server-side order-by. date-desc is native,
--- date-asc is the page inverse, other fields sort within the batch.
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
    elseif field == 'date' then
      return tree.date_to_epoch(env.date or '')
    elseif field == 'from' or field == 'to' then
      return M.addr_label(env[field])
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

--- Command templates for paged envelope fetches: v3 `list` takes no query,
--- so any filter goes to `envelope search` (pimdir SEARCH §8 grammar,
--- generated natively by the search popup).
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
