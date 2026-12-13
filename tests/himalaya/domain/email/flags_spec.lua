describe('himalaya.domain.email.flags', function()
  local flags
  local config

  before_each(function()
    package.loaded['himalaya.domain.email.flags'] = nil
    package.loaded['himalaya.config'] = nil
    config = require('himalaya.config')
    config._reset()
    flags = require('himalaya.domain.email.flags')
  end)

  it('returns default flags', function()
    local result = flags.complete_list()
    assert.is_truthy(vim.tbl_contains(result, 'seen'))
    assert.is_truthy(vim.tbl_contains(result, 'answered'))
    assert.is_truthy(vim.tbl_contains(result, 'flagged'))
    assert.is_truthy(vim.tbl_contains(result, 'important'))
    assert.is_truthy(vim.tbl_contains(result, 'draft'))
  end)

  it('includes custom flags from config', function()
    config.setup({ custom_flags = { 'Important', 'Urgent' } })
    local result = flags.complete_list()
    assert.is_truthy(vim.tbl_contains(result, 'Important'))
    assert.is_truthy(vim.tbl_contains(result, 'Urgent'))
    assert.is_truthy(vim.tbl_contains(result, 'seen'))
  end)

  describe('is_unseen', function()
    it('returns false when flags is nil (unknown state)', function()
      assert.is_false(flags.is_unseen({}))
    end)

    it('returns true when Seen flag is absent', function()
      assert.is_true(flags.is_unseen({ flags = { { iana = 'answered', raw = '\\Answered' } } }))
    end)

    it('returns false when Seen flag is present', function()
      assert.is_false(flags.is_unseen({ flags = { { iana = 'seen', raw = '\\Seen' } } }))
    end)

    it('returns false when Seen is among multiple flags', function()
      assert.is_false(flags.is_unseen({
        flags = {
          { iana = 'answered', raw = '\\Answered' },
          { iana = 'seen', raw = '\\Seen' },
          { iana = 'flagged', raw = '\\Flagged' },
        },
      }))
    end)
  end)

  describe('is_seen', function()
    it('returns true when flags is nil (unknown treated as not-unseen)', function()
      assert.is_true(flags.is_seen({}))
    end)

    it('returns true when Seen flag is present', function()
      assert.is_true(flags.is_seen({ flags = { { iana = 'seen', raw = '\\Seen' } } }))
    end)
  end)

  describe('count_unseen', function()
    it('counts envelopes without Seen flag', function()
      local envelopes = {
        { flags = { { iana = 'seen', raw = '\\Seen' } } },
        { flags = { { iana = 'answered', raw = '\\Answered' } } },
        {},
        { flags = { { iana = 'seen', raw = '\\Seen' }, { iana = 'flagged', raw = '\\Flagged' } } },
      }
      assert.equals(1, flags.count_unseen(envelopes))
    end)

    it('returns 0 for empty list', function()
      assert.equals(0, flags.count_unseen({}))
    end)
  end)

  describe('debug_flags', function()
    after_each(function()
      vim.g.himalaya_debug = nil
    end)

    it('is a no-op when himalaya_debug is unset', function()
      flags.debug_flags('test', { { flags = { { iana = 'seen', raw = '\\Seen' } } } })
    end)

    it('logs seen, unseen, and unknown counts', function()
      vim.g.himalaya_debug = true
      local orig_echo = vim.api.nvim_echo
      vim.api.nvim_echo = function() end
      flags.debug_flags('test', {
        { flags = { { iana = 'seen', raw = '\\Seen' } } },
        { flags = { { iana = 'answered', raw = '\\Answered' } } },
        {},
      })
      vim.api.nvim_echo = orig_echo
    end)
  end)

  describe('debug_flags_rows', function()
    after_each(function()
      vim.g.himalaya_debug = nil
    end)

    it('is a no-op when himalaya_debug is unset', function()
      flags.debug_flags_rows('test', { { env = { flags = { { iana = 'seen', raw = '\\Seen' } } } } })
    end)

    it('extracts envs from rows and logs', function()
      vim.g.himalaya_debug = true
      local orig_echo = vim.api.nvim_echo
      vim.api.nvim_echo = function() end
      flags.debug_flags_rows('test', {
        { env = { flags = { { iana = 'seen', raw = '\\Seen' } } } },
        { env = {} },
      })
      vim.api.nvim_echo = orig_echo
    end)
  end)

  describe('count_unseen_rows', function()
    it('counts rows whose .env lacks Seen flag', function()
      local rows = {
        { env = { flags = { { iana = 'seen', raw = '\\Seen' } } } },
        { env = { flags = { { iana = 'answered', raw = '\\Answered' } } } },
        { env = {} },
        { env = { flags = { { iana = 'seen', raw = '\\Seen' }, { iana = 'flagged', raw = '\\Flagged' } } } },
      }
      assert.equals(1, flags.count_unseen_rows(rows))
    end)

    it('returns 0 for empty list', function()
      assert.equals(0, flags.count_unseen_rows({}))
    end)
  end)
end)
