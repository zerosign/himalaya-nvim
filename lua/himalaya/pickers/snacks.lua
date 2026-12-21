local M = {}

--- snacks.nvim picker backend (preferred when snacks is installed).
--- Falls back to native vim.ui.select on any API mismatch, so a snacks
--- upgrade can never break folder/account choosing.
--- @param callback fun(choice: string)
--- @param folders table[] rows with .name
--- @param opts? table Optional: { prompt = string }
function M.select(callback, folders, opts)
  local ok = pcall(function()
    local snacks = require('snacks')
    local picker_mod = snacks.picker or require('snacks.picker')
    local items = {}
    for _, f in ipairs(folders or {}) do
      local name = f.name or tostring(f)
      items[#items + 1] = { text = name, value = name }
    end
    local title = (opts and opts.prompt and opts.prompt:gsub('[:%s]+$', '')) or 'Himalaya'
    picker_mod.pick({
      title = title,
      layout = { preset = 'select' },
      finder = function()
        return items
      end,
      format = function(item)
        return { { item.text } }
      end,
      actions = {
        confirm = function(picker, item)
          pcall(function()
            picker:close()
          end)
          if item and item.value then
            callback(item.value)
          end
        end,
      },
    })
  end)

  if not ok then
    -- pass through the original rows: native.select expects {name=...}
    return require('himalaya.pickers.native').select(callback, folders, opts)
  end
end

return M
