-- snacks picker backend (lua/himalaya/pickers/snacks.lua)

describe('himalaya.pickers.snacks', function()
  local snacks_picker

  before_each(function()
    package.loaded['himalaya.pickers.snacks'] = nil
    package.loaded['himalaya.pickers.native'] = nil
    snacks_picker = require('himalaya.pickers.snacks')
  end)

  after_each(function()
    package.loaded['snacks'] = nil
  end)

  it('falls back to native when snacks is missing', function()
    package.loaded['snacks'] = nil
    local orig = vim.ui.select
    local called = nil
    vim.ui.select = function(items, _, cb)
      called = items
      cb(items[1])
    end
    snacks_picker.select(function() end, { { name = 'INBOX' } })
    vim.ui.select = orig
    assert.are.same({ 'INBOX' }, called)
  end)

  it('uses snacks.pickers.pick when available', function()
    local confirmed, picked_items
    package.loaded['snacks'] = {
      pickers = {
        pick = function(opts)
          picked_items = opts.finder()
          assert.are.equal(2, #picked_items)
          -- simulate the user confirming the first entry
          opts.actions.confirm({ close = function() end }, picked_items[1])
        end,
      },
    }
    snacks_picker.select(function(choice)
      confirmed = choice
    end, { { name = 'INBOX' }, { name = 'Sent' } })
    assert.are.equal('INBOX', confirmed)
    package.loaded['snacks'] = nil
  end)
end)
