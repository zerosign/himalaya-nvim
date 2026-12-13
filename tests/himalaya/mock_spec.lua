describe('himalaya.mock', function()
  local mock

  before_each(function()
    package.loaded['himalaya.mock'] = nil
    package.loaded['himalaya.mock.data'] = nil
    package.loaded['himalaya.config'] = nil

    package.loaded['himalaya.config'] = {
      get = function()
        return { mock = true }
      end,
    }

    mock = require('himalaya.mock')
  end)

  describe('enabled', function()
    it('returns true when mock config is set', function()
      assert.is_true(mock.enabled())
    end)

    it('returns false when mock config is not set', function()
      package.loaded['himalaya.config'] = {
        get = function()
          return { mock = false }
        end,
      }
      package.loaded['himalaya.mock'] = nil
      mock = require('himalaya.mock')
      assert.is_false(mock.enabled())
    end)
  end)

  describe('json', function()
    it('routes mailbox list command', function()
      local received
      mock.json({
        cmd = 'mailbox list %s',
        args = { '' },
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.is_not_nil(received)
      assert.is_true(#received >= 4)
      assert.are.equal('INBOX', received[1].name)
    end)

    it('routes envelope list command with pagination', function()
      local received
      mock.json({
        cmd = 'envelope list --folder %s %s --page-size %d --page %d %s',
        args = { 'INBOX', '', 5, 1, '' },
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.is_not_nil(received)
      assert.are.equal(5, #received)
    end)

    it('routes envelope list page 2', function()
      local received
      mock.json({
        cmd = 'envelope list --folder %s %s --page-size %d --page %d %s',
        args = { 'INBOX', '', 10, 2, '' },
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.is_not_nil(received)
      assert.are.equal(9, #received)
    end)

    it('filters envelopes by subject query', function()
      local received
      mock.json({
        cmd = 'envelope list %s -m %q --page-size %d --page %d',
        args = { {}, 'INBOX', 50, 1, 'subject:alpha' },
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.is_not_nil(received)
      -- Only "Project Alpha release timeline" threads match
      assert.are.equal(5, #received)
      for _, env in ipairs(received) do
        assert.is_truthy(env.subject:lower():find('alpha'))
      end
    end)

    it('filters envelopes by from query', function()
      local received
      mock.json({
        cmd = 'envelope list %s -m %q --page-size %d --page %d',
        args = { {}, 'INBOX', 50, 1, 'from:bob' },
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.is_not_nil(received)
      -- Bob: three fixture messages
      assert.are.equal(3, #received)
      for _, env in ipairs(received) do
        assert.is_truthy(env.from[1].name:lower():find('bob'))
      end
    end)

    it('filters envelopes by compound query', function()
      local received
      mock.json({
        cmd = 'envelope list %s -m %q --page-size %d --page %d',
        args = { {}, 'INBOX', 50, 1, 'subject:alpha from:bob' },
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.is_not_nil(received)
      assert.are.equal(2, #received)
      for _, env in ipairs(received) do
        assert.is_truthy(env.subject:lower():find('alpha'))
        assert.is_truthy(env.from[1].name:lower():find('bob'))
      end
    end)

    it('filters envelopes by flag query', function()
      local received
      mock.json({
        cmd = 'envelope list %s -m %q --page-size %d --page %d',
        args = { {}, 'INBOX', 50, 1, 'is:flagged' },
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.is_not_nil(received)
      assert.are.equal(3, #received)
      for _, env in ipairs(received) do
        local has_flagged = false
        for _, f in ipairs(env.flags) do
          if f.iana == 'flagged' then
            has_flagged = true
          end
        end
        assert.is_true(has_flagged)
      end
    end)

    it('filters envelopes with not flag query', function()
      local received
      mock.json({
        cmd = 'envelope list %s -m %q --page-size %d --page %d',
        args = { {}, 'INBOX', 50, 1, 'not is:read' },
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.is_not_nil(received)
      assert.are.equal(3, #received)
      for _, env in ipairs(received) do
        local has_seen = false
        for _, f in ipairs(env.flags) do
          if f.iana == 'seen' then
            has_seen = true
          end
        end
        assert.is_false(has_seen)
      end
    end)

    it('date terms never filter the fixture set out', function()
      local received
      mock.json({
        cmd = 'envelope list %s -m %q --page-size %d --page %d',
        args = { {}, 'INBOX', 50, 1, 'date:2024-01-01..' },
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.is_not_nil(received)
      assert.are.equal(19, #received)
    end)

    it('threads synthesize client-side from fixture references', function()
      local v3m = require('himalaya.domain.v3')
      local mdata = require('himalaya.mock.data')
      local envs = mdata.envelopes('INBOX', 100, 1)
      local edges = v3m.thread_edges(envs)
      assert.are.equal(#envs, #edges)
      local linked = 0
      for _, e in ipairs(edges) do
        if tostring(e[1].id) ~= '0' then
          linked = linked + 1
        end
      end
      -- 9 of the 19 fixture messages reply to another listed message
      assert.are.equal(9, linked)
    end)

    it('returns empty table for unknown commands', function()
      local received
      mock.json({
        cmd = 'unknown command',
        args = {},
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.are.same({}, received)
    end)

    it('respects is_stale callback', function()
      local received
      mock.json({
        cmd = 'mailbox list %s',
        args = { '' },
        is_stale = function()
          return true
        end,
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.is_nil(received)
    end)

    it('returns noop handle with kill method', function()
      local handle = mock.json({
        cmd = 'folder list %s',
        args = { '' },
        on_data = function() end,
      })
      assert.is_not_nil(handle)
      assert.is_function(handle.kill)
      assert.is_function(handle.wait)
      -- should not error
      handle:kill()
      handle:wait()
    end)
  end)

  describe('plain', function()
    it('routes message read command', function()
      local received
      mock.plain({
        cmd = 'message read %s --folder %s %s',
        args = { '', 'INBOX', '1' },
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.is_not_nil(received)
      assert.is_truthy(received:find('Project Alpha release timeline'))
    end)

    it('routes message compose command', function()
      local received
      mock.plain({
        cmd = 'message compose %s',
        args = { '' },
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.is_not_nil(received)
      assert.is_truthy(received:find('From:'))
      assert.is_truthy(received:find('Subject:'))
    end)

    it('routes message reply command', function()
      local received
      mock.plain({
        cmd = 'message reply %s -m %q %s',
        args = { '', 'INBOX', '19' },
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.is_not_nil(received)
      assert.is_truthy(received:find('Re:'))
      assert.is_truthy(received:find('events@techconf.io'))
    end)

    it('routes message forward command', function()
      local received
      mock.plain({
        cmd = 'message forward %s -m %q %s',
        args = { '', 'INBOX', '19' },
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.is_not_nil(received)
      assert.is_truthy(received:find('Fwd:'))
    end)

    it('routes template send command', function()
      local received
      mock.plain({
        cmd = 'template send %s',
        args = { '' },
        stdin = 'From: alice@localhost\nTo: test@test.com\n\nbody\n',
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.are.equal('', received)
    end)

    it('routes flag add command', function()
      local received
      mock.plain({
        cmd = 'flag add %s -m %q -f %q %s',
        args = { '', 'INBOX', 'seen', '1' },
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.are.equal('', received)
    end)

    it('routes message delete command', function()
      local received
      mock.plain({
        cmd = 'message delete %s --folder %s %s',
        args = { '', 'INBOX', '1' },
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.are.equal('', received)
    end)

    it('routes attachment download command', function()
      local received
      mock.plain({
        cmd = 'attachment download %s --folder %s %s',
        args = { '', 'INBOX', '1' },
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.are.equal('', received)
    end)

    it('returns body for all INBOX messages', function()
      local received
      mock.plain({
        cmd = 'message read %s --folder %s %s',
        args = { '', 'INBOX', '19' },
        on_data = function(d)
          received = d
        end,
      })
      vim.wait(100, function()
        return received ~= nil
      end)
      assert.is_not_nil(received)
      assert.is_truthy(received:find('Conference talk accepted'))
    end)
  end)
end)

describe('himalaya.mock.data', function()
  local data

  before_each(function()
    package.loaded['himalaya.mock.data'] = nil
    data = require('himalaya.mock.data')
  end)

  describe('accounts', function()
    it('returns one account', function()
      local accounts = data.accounts()
      assert.are.equal(1, #accounts)
    end)

    it('has one default account', function()
      local accounts = data.accounts()
      local defaults = 0
      for _, a in ipairs(accounts) do
        if a.default then
          defaults = defaults + 1
        end
      end
      assert.are.equal(1, defaults)
    end)

    it('account is named test', function()
      local accounts = data.accounts()
      assert.are.equal('test', accounts[1].name)
    end)
  end)

  describe('folders', function()
    it('returns six folders', function()
      local folders = data.folders()
      assert.are.equal(6, #folders)
    end)

    it('includes INBOX', function()
      local folders = data.folders()
      local found = false
      for _, f in ipairs(folders) do
        if f.name == 'INBOX' then
          found = true
        end
      end
      assert.is_true(found)
    end)
  end)

  describe('envelopes', function()
    it('returns paginated results', function()
      local page1 = data.envelopes('INBOX', 10, 1)
      assert.are.equal(10, #page1)

      local page2 = data.envelopes('INBOX', 10, 2)
      assert.are.equal(9, #page2)

      local page3 = data.envelopes('INBOX', 10, 3)
      assert.are.equal(0, #page3)
    end)

    it('returns envelopes with required fields', function()
      local envs = data.envelopes('INBOX', 5, 1)
      for _, env in ipairs(envs) do
        assert.is_not_nil(env.id)
        assert.is_not_nil(env.subject)
        assert.is_not_nil(env.from)
        assert.is_not_nil(env.from[1].name)
        assert.is_not_nil(env.date)
        assert.is_not_nil(env.flags)
      end
    end)

    it('returns empty table for empty folders', function()
      local envs = data.envelopes('Spam', 10, 1)
      assert.are.same({}, envs)
    end)

    it('returns sent folder data', function()
      local envs = data.envelopes('Sent', 10, 1)
      assert.are.equal(2, #envs)
    end)
  end)

  describe('thread_edges', function()
    it('returns edges for INBOX', function()
      local edges = data.thread_edges('INBOX')
      assert.is_true(#edges > 0)
    end)

    it('each edge has parent, child, depth', function()
      local edges = data.thread_edges('INBOX')
      for _, edge in ipairs(edges) do
        assert.is_not_nil(edge[1]) -- parent
        assert.is_not_nil(edge[2]) -- child
        assert.is_not_nil(edge[3]) -- depth
        assert.is_not_nil(edge[1].id)
        assert.is_not_nil(edge[2].id)
      end
    end)

    it('returns empty for non-INBOX folders', function()
      local edges = data.thread_edges('Spam')
      assert.are.same({}, edges)
    end)

    it('has ghost parent edges for root messages', function()
      local edges = data.thread_edges('INBOX')
      local ghost_count = 0
      for _, edge in ipairs(edges) do
        if edge[1].id == '0' then
          ghost_count = ghost_count + 1
        end
      end
      -- 4 thread roots + 6 standalone = 10 ghost edges
      assert.are.equal(10, ghost_count)
    end)
  end)

  describe('message_body', function()
    it('returns body for known IDs', function()
      local body = data.message_body(1)
      assert.is_truthy(body:find('Project Alpha'))
    end)

    it('returns body for string IDs', function()
      local body = data.message_body('19')
      assert.is_truthy(body:find('Conference talk accepted'))
    end)

    it('returns fallback for unknown IDs', function()
      local body = data.message_body(9999)
      assert.is_truthy(body:find('Message not found'))
    end)
  end)

  describe('templates', function()
    it('write_template has From/To/Subject headers', function()
      local t = data.write_template()
      assert.is_truthy(t:find('From:'))
      assert.is_truthy(t:find('To:'))
      assert.is_truthy(t:find('Subject:'))
    end)

    it('reply_template includes Re: prefix', function()
      local t = data.reply_template(19)
      assert.is_truthy(t:find('Re:'))
    end)

    it('forward_template includes Fwd: prefix', function()
      local t = data.forward_template(19)
      assert.is_truthy(t:find('Fwd:'))
    end)

    it('reply_template falls back to write_template for unknown IDs', function()
      local t = data.reply_template(9999)
      assert.are.equal(data.write_template(), t)
    end)
  end)
end)
