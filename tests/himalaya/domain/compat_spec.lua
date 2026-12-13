-- himalaya v3 compatibility layer (lua/himalaya/domain/compat.lua)

describe('himalaya.domain.compat', function()
  local compat

  before_each(function()
    package.loaded['himalaya.domain.compat'] = nil
    compat = require('himalaya.domain.compat')
  end)

  describe('output normalization', function()
    it('unwraps envelopes, normalizes flags/attachment/addresses', function()
      local out = compat.output({
        envelopes = {
          {
            id = '1',
            messageId = '<m1@a>',
            inReplyTo = {},
            flags = { { iana = 'seen', raw = '\\Seen' }, { iana = vim.NIL, raw = 'important' } },
            hasAttachment = true,
            from = { { name = 'Ann', email = 'ann@x.y' } },
            to = { { name = vim.NIL, email = 'bob@x.y' } },
            subject = 'hi',
            date = '2026-12-13T09:00:00Z',
            size = 10,
          },
        },
        errors = {},
        nextPage = 'tok',
        total = 4123,
      })
      assert.are.equal(1, #out)
      local e = out[1]
      assert.are.same({ 'Seen', 'important' }, e.flags)
      assert.is_true(e.has_attachment)
      assert.are.equal('Ann', e.from.name)
      assert.are.equal('ann@x.y', e.from.addr)
      assert.are.equal('bob@x.y', e.to.addr)
      assert.are.equal(4123, out.total)
      assert.are.equal('tok', out.next_page)
      assert.is_nil(out.errors) -- empty errors array is dropped
    end)

    it('stays convertible to viml (buffer-var safe, no mixed keys)', function()
      local out = compat.output({ envelopes = { { id = '1', flags = {} } }, total = 1, errors = {} })
      -- this is what used to raise E5100 in domain/email.lua on_data
      vim.b.himalaya_test_envs = out
      assert.are.equal(1, #vim.b.himalaya_test_envs)
      local ok = pcall(function()
        return vim.fn.len(vim.b.himalaya_test_envs)
      end)
      assert.is_true(ok)
    end)

    it('unwraps mailboxes, accounts and attachments', function()
      local mb = compat.output({ mailboxes = { { id = 'a', name = 'INBOX', role = 'inbox' } }, errors = {} })
      assert.are.equal('INBOX', mb[1].name)
      local ac = compat.output({ accounts = { { name = 'x', default = true } } })
      assert.is_true(ac[1].default)
      local at = compat.output({ attachments = { { id = '2', filename = 'f.pdf', size = 3 } } })
      assert.are.equal('f.pdf', at[1].name)
    end)

    it('passes v1/mock shapes through untouched', function()
      local arr = { { id = '1', flags = { 'Seen' }, has_attachment = true } }
      local out = compat.output(arr)
      assert.are.equal(arr, out)
      assert.are.same({ 'Seen' }, out[1].flags)
    end)
  end)

  describe('thread_edges', function()
    it('synthesizes ghost roots and reply links from v3 fields', function()
      local root = { id = '1', messageId = '<m1>', inReplyTo = {}, flags = {} }
      local reply = { id = '2', messageId = '<m2>', inReplyTo = { '<m1>' }, flags = {} }
      local edges = compat.thread_edges({ root, reply })
      assert.are.equal(2, #edges)
      -- first envelope has no resolvable parent: ghost edge
      assert.are.equal('0', tostring(edges[1][1].id))
      assert.are.equal('1', tostring(edges[1][2].id))
      -- reply links to the root
      assert.are.equal('1', tostring(edges[2][1].id))
      assert.are.equal('2', tostring(edges[2][2].id))
    end)

    it('as_edges keeps prebuilt v1/mock edge tuples intact', function()
      local edges = { { { id = '0' }, { id = '1', flags = {} }, 0 } }
      assert.are.equal(edges, compat.as_edges(edges))
    end)
  end)

  describe('query translation', function()
    it('maps v1 popup fields to the v3 pimdir grammar', function()
      assert.are.equal('subject:hello', compat.query('subject hello'))
      assert.are.equal('from:john to:mary', compat.query('from john and to mary'))
      assert.are.equal('is:read', compat.query('flag Seen'))
      assert.are.equal('not is:read or is:flagged', compat.query('not flag Seen or flag Flagged'))
      assert.are.equal('date:2026-12-01..', compat.query('after 2026-12-01'))
      assert.are.equal('date:..2026-12-01', compat.query('before 2026-12-01'))
      assert.are.equal('date:2026-11-14', compat.query('date 2026-11-14'))
      assert.are.equal('', compat.query(''))
      assert.are.equal('tag:starred', compat.query('flag starred'))
    end)

    it('is idempotent on already-translated queries', function()
      assert.are.equal('subject:hello', compat.query('subject:hello'))
    end)
  end)

  describe('list dispatch', function()
    it('uses envelope search only when a query is present', function()
      assert.are.equal('envelope list %s -m %q --page-size %d --page %d', compat.list_cmd(''))
      assert.are.equal('envelope search %s -m %q --page-size %d --page %d %q', compat.list_cmd('from:x'))
      local args = compat.list_args({ '--account', 'a' }, 'INBOX', 25, 2, 'from:x')
      assert.are.equal('from:x', args[#args])
      local largs = compat.list_args({ '--account', 'a' }, 'INBOX', 25, 2, '')
      assert.are.equal(2, largs[#largs])
    end)
  end)
end)
