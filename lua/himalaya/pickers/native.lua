local M = {}

function M.select(callback, folders, opts)
  local names = {}
  for _, f in ipairs(folders) do
    table.insert(names, f.name)
  end

  local prompt = (opts and opts.prompt) or 'Select folder: '
  vim.ui.select(names, { prompt = prompt }, function(choice)
    if choice then
      callback(choice)
    end
  end)
end

return M
