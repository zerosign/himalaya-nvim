local M = {}

local function resolve_current_account()
  local account_state = require('himalaya.state.account')
  local context = require('himalaya.state.context')

  -- Capture account now, while we are on the listing/reading buffer.
  -- list_async may fire its callback via vim.schedule, at which point
  -- the current-buffer context is no longer guaranteed.
  local current = context.resolve()

  -- When the initial listing was opened before warmup completed,
  -- himalaya_account may be empty.  Fall back to the CLI default
  -- so rotation/cycling still works on the first invocation.
  if current == '' then
    current = account_state.default()
  end
  return current
end

--- Switch to a specific account, targeting the active listing window when open
--- and closing any open reading buffer from the previous account.
--- @param name string
function M.switch(name)
  if not name or vim.trim(name) == '' then
    require('himalaya.log').warn('Account name is required')
    return
  end

  local win = require('himalaya.ui.win')
  local listing_win, listing_bufnr, listing_type = win.find_by_buftype({ 'listing', 'thread-listing' })

  local read_win = win.find_by_name('Himalaya/read email')
  if read_win and vim.api.nvim_win_is_valid(read_win) and read_win ~= listing_win then
    pcall(vim.api.nvim_win_close, read_win, true)
  end

  local in_thread = (listing_type == 'thread-listing')
    or (not listing_win and vim.b.himalaya_buffer_type == 'thread-listing')

  local function dispatch()
    if in_thread then
      require('himalaya.domain.email.thread_listing').list(name)
    else
      require('himalaya.domain.email').list(name)
    end
  end

  if listing_win and vim.api.nvim_win_is_valid(listing_win) and listing_bufnr then
    vim.api.nvim_win_call(listing_win, dispatch)
  else
    dispatch()
  end

  require('himalaya.events').emit('AccountChanged', { account = name })
end

--- Cycle to the next (+1) or previous (-1) configured account.
--- @param step? number  +1 for next (default), -1 for previous
function M.cycle(step)
  step = step or 1
  local account_state = require('himalaya.state.account')
  local current = resolve_current_account()

  account_state.list_async(function(names)
    if not names or #names == 0 then
      require('himalaya.log').warn('No accounts found')
      return
    end
    if #names == 1 then
      require('himalaya.log').info('Only one account configured: ' .. names[1])
      return
    end

    local current_idx = 0
    for i, name in ipairs(names) do
      if name == current then
        current_idx = i
        break
      end
    end

    local target_idx
    if current_idx == 0 then
      target_idx = step > 0 and 1 or #names
    else
      target_idx = ((current_idx - 1 + step) % #names) + 1
    end

    M.switch(names[target_idx])
  end)
end

function M.next()
  M.cycle(1)
end

function M.previous()
  M.cycle(-1)
end

function M.open_picker(callback)
  local account_state = require('himalaya.state.account')
  local pickers = require('himalaya.pickers')
  local current = resolve_current_account()

  account_state.list_async(function(names)
    -- Rotate so the account after the current one is first.
    -- ga<Enter> cycles to the next account.
    local start = 1
    for i, name in ipairs(names) do
      if name == current then
        start = i + 1
        break
      end
    end

    local items = {}
    for i = 0, #names - 1 do
      local idx = ((start - 1 + i) % #names) + 1
      items[#items + 1] = { name = names[idx] }
    end

    for _, item in ipairs(items) do
      if item.name == current then
        item.name = item.name .. ' (current)'
        break
      end
    end

    pickers.select(function(choice)
      callback(choice:gsub(' %(current%)$', ''))
    end, items, { prompt = 'Select account: ' })
  end)
end

function M.select()
  M.open_picker(function(name)
    M.switch(name)
  end)
end

return M
