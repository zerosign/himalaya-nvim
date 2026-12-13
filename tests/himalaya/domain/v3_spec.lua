-- himalaya v3 domain layer (lua/himalaya/domain/v3.lua)

describe('himalaya.domain.v3', function()
  local v3

  before_each(function()
    package.loaded['himalaya.domain.v3'] = nil
    v3 = require('himalaya.domain.v3')
  end)

  describe('unwrap', function()
    it('splits listing objects into (rows, meta) with a pure array', function()
      local rows, meta = v3.unwrap({
        envelopes = { { id = '1', flags = {} } },
        total = 4123,
        nextPage = 'tok',
        errors = { { id = 'x', error = 'boom' } },
      })
      assert.are.equal(1, #rows)
      assert.are.equal(4123, meta.total)
      assert.are.equal('tok', meta.next_page)
      assert.are.equal(1, #meta.errors)
      -- no metadata keys on the array itself: vim.b-safe by construction
      for k in pairs(rows) do
        assert.is_equal('number', type(k))
      end
      vim.b.v3_test_rows = rows
      assert.are.equal(1, #vim.b.v3_test_rows)
    end)

    it('passes plain arrays through with nil meta', function()
      local arr = { { id = '1' } }
      local rows, meta = v3.unwrap(arr)
      assert.are.equal(arr, rows)
      assert.is_nil(meta)
    end)

    it('unwraps mailboxes/accounts/attachments', function()
      local mb, m1 = v3.unwrap({ mailboxes = { { name = 'INBOX' } }, errors = {} })
      assert.are.equal('INBOX', mb[1].name)
      assert.is_nil(m1) -- empty errors, no total: no meta
      local ac = v3.unwrap({ accounts = { { name = 'private' } } })
      assert.are.equal('private', ac[1].name)
      local at = v3.unwrap({ attachments = { { id = '2', filename = 'f.pdf' } } })
      assert.are.equal('f.pdf', at[1].filename)
    end)
  end)

  describe('address helpers', function()
    it('addr_first takes the first of a v3 array', function()
      local a = v3.addr_first({ { name = 'Ann', email = 'ann@x.y' }, { name = 'Other', email = 'o@x.y' } })
      assert.are.equal('Ann', a.name)
      assert.are.equal('ann@x.y', a.email)
    end)

    it('addr_first accepts normalized objects and strings', function()
      assert.are.equal('bob@x.y', v3.addr_first({ name = '', addr = 'bob@x.y' }).email)
      assert.are.equal('x@y.z', v3.addr_first('x@y.z').email)
      assert.are.equal('', v3.addr_first(nil).name)
    end)

    it('addr_label prefers name over email', function()
      assert.are.equal('Ann', v3.addr_label({ { name = 'Ann', email = 'ann@x.y' } }))
      assert.are.equal('ann@x.y', v3.addr_label({ { name = vim.NIL, email = 'ann@x.y' } }))
    end)
  end)

  describe('flags', function()
    local env = { flags = { { iana = 'seen', raw = '\\Seen' }, { iana = vim.NIL, raw = 'starred' } } }
    it('has_flag matches the iana enum', function()
      assert.is_true(v3.has_flag(env, 'seen'))
      assert.is_false(v3.has_flag(env, 'flagged'))
      assert.is_false(v3.has_flag({}, 'seen'))
    end)
    it('keyword_flags returns non-iana raws', function()
      assert.same({ 'starred' }, v3.keyword_flags(env))
    end)
  end)

  describe('thread_edges', function()
    it('links replies by messageId/inReplyTo and ghosts heads', function()
      local root = { id = '1', messageId = '<m1>', inReplyTo = {}, flags = {} }
      local reply = { id = '2', messageId = '<m2>', inReplyTo = { '<m1>' }, flags = {} }
      local edges = v3.thread_edges({ root, reply })
      assert.are.equal(2, #edges)
      assert.are.equal('0', tostring(edges[1][1].id))
      assert.are.equal('1', tostring(edges[1][2].id))
      assert.are.equal('1', tostring(edges[2][1].id))
      assert.are.equal('2', tostring(edges[2][2].id))
    end)
    it('as_edges keeps prebuilt tuples untouched', function()
      local edges = { { { id = '0' }, { id = '1', flags = {} }, 0 } }
      assert.are.equal(edges, v3.as_edges(edges))
    end)
  end)

  describe('sort_envs', function()
    it('leaves native date-desc untouched and inverts date-asc', function()
      local a = { id = 'a' }
      local b = { id = 'b' }
      assert.are.same({ a, b }, v3.sort_envs({ a, b }, 'date desc'))
      assert.same({ 'b', 'a' }, { v3.sort_envs({ a, b }, 'date asc')[1].id, v3.sort_envs({ a, b }, 'date asc')[2].id })
    end)
    it('sorts by from label client-side', function()
      local z = { id = 'z', from = { { name = 'Zoe', email = 'z@x' } } }
      local a = { id = 'a', from = { { name = 'Al', email = 'a@x' } } }
      local out = v3.sort_envs({ z, a }, 'from asc')
      assert.are.equal('a', out[1].id)
    end)
  end)

  describe('list dispatch', function()
    it('picks search only when a query exists', function()
      assert.are.equal('envelope list %s -m %q --page-size %d --page %d', v3.list_cmd(''))
      assert.are.equal('envelope search %s -m %q --page-size %d --page %d %q', v3.list_cmd('is:unread'))
      local args = v3.list_args({ '--account', 'p' }, 'INBOX', 25, 2, 'is:unread')
      assert.are.equal('is:unread', args[5])
      assert.are.equal(4, #v3.list_args({ '--account', 'p' }, 'INBOX', 25, 2, ''))
    end)
  end)
end)
