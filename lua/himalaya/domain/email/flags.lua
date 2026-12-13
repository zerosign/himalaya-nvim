local config = require('himalaya.config')

local M = {}

local default_flags = { 'seen', 'answered', 'flagged', 'draft', 'important', 'junk' }

--- v3 search-popup terms (pimdir SEARCH 8): the flag predicate `is:<x>`
--- plus `tag:<keyword>` entries from the custom flags config.
function M.search_terms()
  local cfg = config.get()
  local terms = { 'is:unread', 'is:read', 'is:flagged', 'is:answered', 'is:draft' }
  for _, c in ipairs(cfg.custom_flags or {}) do
    terms[#terms + 1] = 'tag:' .. c:lower()
  end
  return terms
end

function M.complete_list()
  local cfg = config.get()
  local all = vim.list_extend(vim.deepcopy(default_flags), cfg.custom_flags)
  return all
end

--- Check whether an envelope is confirmed unseen (has flags but no Seen flag).
--- Returns false when flags are nil (unknown state ≠ unseen).
--- @param env table
--- @return boolean
function M.is_unseen(env)
  if not env.flags then
    return false
  end
  return not require('himalaya.domain.v3').has_flag(env, 'seen')
end

--- CLI tokens for an envelope's current flags: IANA names where present,
--- raw keywords otherwise. Feeds the flag-remove picker and `flag` args.
--- @param env table
--- @return string[]
function M.token_list(env)
  local out = {}
  for _, f in ipairs(env and env.flags or {}) do
    if type(f) == 'table' then
      if f.iana and f.iana ~= vim.NIL and f.iana ~= '' then
        out[#out + 1] = f.iana
      elseif f.raw and f.raw ~= vim.NIL then
        out[#out + 1] = f.raw
      end
    elseif type(f) == 'string' then
      out[#out + 1] = f
    end
  end
  return out
end

--- Check whether an envelope has the Seen flag.
--- @param env table
--- @return boolean
function M.is_seen(env)
  return not M.is_unseen(env)
end

--- Count unseen envelopes in a flat list.
--- @param envelopes table[]
--- @return number
function M.count_unseen(envelopes)
  local n = 0
  for _, env in ipairs(envelopes) do
    if M.is_unseen(env) then
      n = n + 1
    end
  end
  return n
end

--- Count unseen envelopes in a list of display rows (where each row has an .env field).
--- @param rows table[]
--- @return number
function M.count_unseen_rows(rows)
  local n = 0
  for _, row in ipairs(rows) do
    if M.is_unseen(row.env) then
      n = n + 1
    end
  end
  return n
end

--- Log a per-page flag summary when vim.g.himalaya_debug is set.
--- @param label string  caller context (e.g. 'on_list_with:page_data')
--- @param envelopes table[]  flat envelope list (each has .flags or nil)
function M.debug_flags(label, envelopes)
  if not vim.g.himalaya_debug then
    return
  end
  local total = #envelopes
  local nil_flags, unseen, seen = 0, 0, 0
  for _, env in ipairs(envelopes) do
    if not env.flags then
      nil_flags = nil_flags + 1
    else
      local has_seen = false
      for _, f in ipairs(env.flags) do
        if f == 'Seen' then
          has_seen = true
          break
        end
      end
      if has_seen then
        seen = seen + 1
      else
        unseen = unseen + 1
      end
    end
  end
  local log = require('himalaya.log')
  log.debug('[flags] %s: total=%d seen=%d unseen=%d unknown=%d', label, total, seen, unseen, nil_flags)
end

--- Like debug_flags but for display rows (each row has .env).
--- @param label string
--- @param rows table[]
function M.debug_flags_rows(label, rows)
  if not vim.g.himalaya_debug then
    return
  end
  local envs = {}
  for _, row in ipairs(rows) do
    envs[#envs + 1] = row.env
  end
  M.debug_flags(label, envs)
end

return M
