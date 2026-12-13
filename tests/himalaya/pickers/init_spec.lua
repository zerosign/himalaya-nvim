describe('himalaya.pickers.init', function()
  before_each(function()
    package.loaded['himalaya.pickers.init'] = nil
    package.loaded['himalaya.config'] = nil
    package.loaded['telescope'] = nil
    package.loaded['fzf-lua'] = nil

    local config = require('himalaya.config')
    config._reset()
  end)

  describe('detect()', function()
    it('returns config override when folder_picker is set', function()
      local config = require('himalaya.config')
      config.setup({ folder_picker = 'native' })
      local pickers = require('himalaya.pickers.init')
      assert.are.equal('native', pickers.detect())
    end)

    it('detects snacks when loaded', function()
      package.loaded['snacks'] = {}
      local pickers = require('himalaya.pickers.init')
      assert.are.equal('snacks', pickers.detect())
      package.loaded['snacks'] = nil
    end)

    it('falls back to native when snacks absent', function()
      local pickers = require('himalaya.pickers.init')
      assert.are.equal('native', pickers.detect())
    end)
  end)

  describe('select()', function()
    it('routes to native by default', function()
      local pickers = require('himalaya.pickers.init')
      local got
      local orig_select = vim.ui.select
      vim.ui.select = function(items, _, cb)
        got = items
        cb(items[1])
      end
      pickers.select(function(choice)
        got = choice .. ':ok'
      end, { { name = 'INBOX' } })
      vim.wait(50, function()
        return type(got) == 'string'
      end)
      vim.ui.select = orig_select
      assert.are.equal('INBOX:ok', got)
    end)
  end)
end)
