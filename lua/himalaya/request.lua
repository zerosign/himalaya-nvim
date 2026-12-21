local config = require('himalaya.config')
local job = require('himalaya.job')
local log = require('himalaya.log')

local M = {}

function M._build_cmd(cmd_fmt, args, output_mode)
  local cfg = config.get()
  -- v3 spells JSON as the global --json flag; plain is the default output
  -- and takes no flag at all (v1's `--output <mode>` was removed).
  local parts = { cfg.executable }
  if output_mode == 'json' then
    table.insert(parts, '--json')
  end

  if cfg.config_path then
    table.insert(parts, '--config')
    table.insert(parts, cfg.config_path)
  end

  -- Parse the format string token by token instead of using string.format
  -- then splitting by whitespace (which breaks folder names with spaces).
  -- Format specifiers:
  --   %s = split by whitespace (for multi-token fragments like account flags, queries)
  --   %q = single token, kept as-is (for values like folder names that may contain spaces)
  --   %d = numeric, converted to string
  local arg_idx = 0
  local pos = 1
  while pos <= #cmd_fmt do
    local spec_start, spec_end, spec = cmd_fmt:find('(%%[qsd])', pos)
    if spec_start then
      local static = cmd_fmt:sub(pos, spec_start - 1)
      for word in static:gmatch('%S+') do
        table.insert(parts, word)
      end
      arg_idx = arg_idx + 1
      local val = args[arg_idx]
      if spec == '%q' then
        if val ~= nil and tostring(val) ~= '' then
          table.insert(parts, tostring(val))
        end
      elseif spec == '%d' then
        table.insert(parts, tostring(val))
      else -- %s: split by whitespace, or iterate table elements as individual tokens
        if type(val) == 'table' then
          for _, item in ipairs(val) do
            local s = tostring(item)
            if s ~= '' then
              table.insert(parts, s)
            end
          end
        else
          local s = tostring(val)
          if s ~= '' then
            for word in s:gmatch('%S+') do
              table.insert(parts, word)
            end
          end
        end
      end
      pos = spec_end + 1
    else
      local static = cmd_fmt:sub(pos)
      for word in static:gmatch('%S+') do
        table.insert(parts, word)
      end
      break
    end
  end

  return parts
end

local function extract_error_detail(stdout, stderr)
  if stderr and stderr ~= '' then
    local plain = stderr:gsub('\27%[[%d;]*m', '')
    return plain:match('^%s*([^\n]+)') or plain
  end
  if stdout and stdout ~= '' then
    local ok, decoded = pcall(vim.json.decode, stdout)
    if ok and type(decoded) == 'table' and type(decoded.error) == 'string' and decoded.error ~= '' then
      local detail = decoded.error
      if type(decoded.sources) == 'table' and type(decoded.sources[1]) == 'string' and decoded.sources[1] ~= '' then
        detail = detail .. ': ' .. decoded.sources[1]
      end
      return detail
    end
    local plain = stdout:gsub('\27%[[%d;]*m', '')
    return plain:match('^%s*([^\n]+)')
  end
  return nil
end

local function on_exit(cmd, opts, parse_fn)
  return function(stdout, stderr, code)
    -- When the caller provides is_stale(), bail out before any work.
    -- This lets killed-job callbacks exit immediately without parsing,
    -- logging, or invoking any user callbacks.
    if opts.is_stale and opts.is_stale() then
      return
    end

    local cmd_str = table.concat(cmd, ' ')
    log.debug('[himalaya] cmd: %s', cmd_str)
    log.debug('[himalaya] exit code: %d', code)
    if stderr ~= '' then
      log.debug('[himalaya] stderr: %s', stderr)
    end
    if stdout ~= '' then
      log.debug('[himalaya] stdout (%d chars): %s', #stdout, stdout:sub(1, 200))
    end

    -- v3 exits 3 on partial success: the command ran, per-item problems
    -- ride inside the payload's `errors` array. Deliver it as data.
    if code ~= 0 and code ~= 3 then
      if not opts.silent then
        local msg = string.format('%s [FAIL] (exit code %d)', opts.msg, code)
        local detail = extract_error_detail(stdout, stderr)
        if detail and detail ~= '' then
          msg = msg .. ': ' .. detail
        end
        msg = msg .. '\ncmd: ' .. cmd_str
        log.err(msg)
      end
      if opts.on_error then
        opts.on_error()
      end
      return
    end

    -- CLI may exit 0 but write errors to stderr (e.g. query parse failures).
    -- Strip ANSI escapes and check for the standard "Error:" prefix.
    if stderr ~= '' then
      local plain_stderr = stderr:gsub('\27%[[%d;]*m', '')
      if plain_stderr:match('^%s*Error:') then
        if not opts.silent then
          local first_line = plain_stderr:match('^%s*Error:%s*([^\n]+)') or plain_stderr:match('^[^\n]+')
          log.err(string.format('%s: %s', opts.msg, first_line))
        end
        if opts.on_error then
          opts.on_error()
        end
        return
      end
    end

    local data, meta = parse_fn(stdout)
    if data == nil then
      if opts.on_error then
        opts.on_error()
      end
      return
    end

    -- v3 reports per-item failures in the payload itself (and exits 3);
    -- the errors array, not the exit code, is the canonical signal
    if meta and meta.errors and #meta.errors > 0 and not opts.silent then
      local first = meta.errors[1]
      local detail = type(first) == 'table' and (first.error or first.code or '') or tostring(first)
      log.warn(string.format('%s: %d item(s) failed (first: %s)', opts.msg or 'himalaya', #meta.errors, detail))
    end

    opts.on_data(data, meta)
    vim.cmd('redraw')
  end
end

function M.json(opts)
  local mock = require('himalaya.mock')
  if mock.enabled() then
    return mock.json(opts)
  end

  local args = opts.args or {}
  local cmd = M._build_cmd(opts.cmd, args, 'json')

  return job.run(cmd, {
    stdin = opts.stdin,
    on_exit = on_exit(cmd, opts, function(stdout)
      if stdout:match('^%s*$') then
        return {}
      end
      local ok, data = pcall(vim.json.decode, stdout)
      if not ok then
        if not opts.silent then
          log.err('Failed to parse JSON: ' .. stdout)
        end
        return nil
      end
      local v3m = require('himalaya.domain.v3')
      v3m.strip_nils(data)
      return v3m.unwrap(data)
    end),
  })
end

function M.plain(opts)
  local mock = require('himalaya.mock')
  if mock.enabled() then
    return mock.plain(opts)
  end

  local args = opts.args or {}
  local cmd = M._build_cmd(opts.cmd, args, 'plain')

  return job.run(cmd, {
    stdin = opts.stdin,
    on_exit = on_exit(cmd, opts, function(stdout)
      return stdout
    end),
  })
end

return M
