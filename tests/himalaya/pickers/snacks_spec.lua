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

  it('uses snacks.picker.pick when available', function()
    local confirmed, picked_items
    package.loaded['snacks'] = {
      picker = {
        pick = function(opts)
          picked_items = opts.finder()
          assert.are.equal(2, #picked_items)
          assert.are.same({ { 'INBOX' } }, opts.format(picked_items[1]))
          assert.are.equal('Select account', opts.title)
          -- simulate the user confirming the first entry
          opts.actions.confirm({ close = function() end }, picked_items[1])
        end,
      },
    }
    snacks_picker.select(function(choice)
      confirmed = choice
    end, { { name = 'INBOX' }, { name = 'Sent' } }, { prompt = 'Select account: ' })
    assert.are.equal('INBOX', confirmed)
    package.loaded['snacks'] = nil
  end)
end)
