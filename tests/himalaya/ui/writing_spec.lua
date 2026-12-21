describe('himalaya.ui.writing', function()
  local writing
  local bufnr
  local config_stub

  local noop = function() end

  before_each(function()
    for key in pairs(package.loaded) do
      if key:match('^himalaya') then
        package.loaded[key] = nil
      end
    end

    config_stub = { keymaps = {} }
    package.loaded['himalaya.config'] = {
      get = function()
        return config_stub
      end,
    }
    package.loaded['himalaya.domain.email.compose'] = {
      send = noop,
      confirm_send = noop,
      save_draft = noop,
      process_draft = noop,
      toggle_markdown = noop,
      preview = noop,
      is_markdown_enabled = function()
        return true
      end,
    }
    package.loaded['himalaya.ui.win'] = {
      find_by_bufnr = function(b)
        return vim.fn.bufwinid(b)
      end,
    }

    writing = require('himalaya.ui.writing')

    bufnr = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(bufnr)
  end)

  after_each(function()
    if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
      pcall(vim.api.nvim_del_augroup_by_name, 'himalaya_write_' .. bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end
  end)

  it('exposes a setup function', function()
    assert.is_function(writing.setup)
  end)

  it('setup() sets filetype=markdown when markdown editor enabled and mail otherwise', function()
    writing.setup(bufnr)
    assert.equals('markdown', vim.bo[bufnr].filetype)

    config_stub.compose = { markdown_editor = false }
    writing.setup(bufnr)
    assert.equals('mail', vim.bo[bufnr].filetype)
  end)

  it('setup() sets foldmethod=expr', function()
    writing.setup(bufnr)
    assert.equals('expr', vim.wo.foldmethod)
  end)

  it('setup() sets completefunc when complete_contact_cmd configured', function()
    config_stub.complete_contact_cmd = 'some-command'
    writing.setup(bufnr)
    assert.equals("v:lua.require'himalaya.domain.email'.complete_contact", vim.bo[bufnr].completefunc)
  end)

  it('setup() does not set completefunc when config has no complete_contact_cmd', function()
    writing.setup(bufnr)
    assert.equals('', vim.bo[bufnr].completefunc)
  end)

  it('setup() sets winbar with account context', function()
    vim.b[bufnr].himalaya_account = 'personal'
    vim.api.nvim_buf_set_name(bufnr, 'Himalaya/reply [42]')
    writing.setup(bufnr)
    local winid = vim.fn.bufwinid(bufnr)
    assert.is_truthy(vim.wo[winid].winbar:find('%[personal%]'))
    assert.is_truthy(vim.wo[winid].winbar:find('reply'))
  end)

  it('setup() creates BufWriteCmd, BufHidden, and CursorMovedI autocmds', function()
    writing.setup(bufnr)
    local autocmds = vim.api.nvim_get_autocmds({ group = 'himalaya_write_' .. bufnr })
    local events = {}
    for _, au in ipairs(autocmds) do
      events[au.event] = true
    end
    assert.is_not_nil(events['BufWriteCmd'])
    assert.is_not_nil(events['BufHidden'])
    assert.is_not_nil(events['CursorMovedI'])
  end)

  it('setup() detects forward kind from buffer name', function()
    vim.b[bufnr].himalaya_account = 'work'
    vim.api.nvim_buf_set_name(bufnr, 'Himalaya/forward [99]')
    writing.setup(bufnr)
    local winid = vim.fn.bufwinid(bufnr)
    assert.is_truthy(vim.wo[winid].winbar:find('forward'))
  end)

  it('BufWriteCmd autocmd calls compose.save_draft', function()
    local draft_called_with = nil
    package.loaded['himalaya.domain.email.compose'] = {
      send = noop,
      confirm_send = noop,
      save_draft = function(b)
        draft_called_with = b
      end,
      process_draft = noop,
    }
    package.loaded['himalaya.ui.writing'] = nil
    writing = require('himalaya.ui.writing')
    writing.setup(bufnr)
    -- set modified so BufWriteCmd triggers properly
    vim.bo[bufnr].modified = true
    vim.api.nvim_exec_autocmds('BufWriteCmd', { buffer = bufnr })
    assert.are.equal(bufnr, draft_called_with)
  end)

  it('gs and <C-s> keybinds call compose.confirm_send', function()
    local confirmed_buf = nil
    package.loaded['himalaya.domain.email.compose'] = {
      send = noop,
      confirm_send = function(b)
        confirmed_buf = b
      end,
      save_draft = noop,
      process_draft = noop,
    }
    package.loaded['himalaya.ui.writing'] = nil
    writing = require('himalaya.ui.writing')
    writing.setup(bufnr)
    vim.cmd('normal gs')
    assert.are.equal(bufnr, confirmed_buf)
  end)

  it('BufHidden autocmd calls compose.process_draft with buffer', function()
    local process_buf = nil
    package.loaded['himalaya.domain.email.compose'] = {
      send = noop,
      confirm_send = noop,
      save_draft = noop,
      process_draft = function(b)
        process_buf = b
      end,
      toggle_markdown = noop,
    }
    package.loaded['himalaya.ui.writing'] = nil
    writing = require('himalaya.ui.writing')
    writing.setup(bufnr)
    vim.api.nvim_exec_autocmds('BufHidden', { buffer = bufnr })
    assert.are.equal(bufnr, process_buf)
  end)

  it('gm toggles markdown compose mode', function()
    local toggled_buf = nil
    package.loaded['himalaya.domain.email.compose'] = {
      send = noop,
      confirm_send = noop,
      save_draft = noop,
      process_draft = noop,
      toggle_markdown = function(b)
        toggled_buf = b
      end,
      preview = noop,
      is_markdown_enabled = function()
        return false
      end,
    }
    package.loaded['himalaya.ui.writing'] = nil
    writing = require('himalaya.ui.writing')
    writing.setup(bufnr)
    vim.cmd('normal gm')
    assert.are.equal(bufnr, toggled_buf)
  end)

  it('gp opens compose preview', function()
    local preview_buf = nil
    package.loaded['himalaya.domain.email.compose'] = {
      send = noop,
      confirm_send = noop,
      save_draft = noop,
      process_draft = noop,
      toggle_markdown = noop,
      preview = function(b)
        preview_buf = b
      end,
      is_markdown_enabled = function()
        return true
      end,
    }
    package.loaded['himalaya.ui.writing'] = nil
    writing = require('himalaya.ui.writing')
    writing.setup(bufnr)
    vim.cmd('normal gp')
    assert.are.equal(bufnr, preview_buf)
  end)

  describe('header protection', function()
    local function setup_compose_buffer()
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
        'From: user@example.com',
        'To: ',
        'Subject: ',
        '',
        '',
      })
      vim.b[bufnr].himalaya_account = 'test'
      vim.api.nvim_buf_set_name(bufnr, 'Himalaya/write')
      writing.setup(bufnr)
    end

    it('places cursor at first empty header value on setup', function()
      setup_compose_buffer()
      local row = vim.fn.line('.')
      -- To: is the first empty header (line 2)
      assert.are.equal(2, row)
    end)

    it('places cursor at body when all headers are filled', function()
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
        'From: user@example.com',
        'To: alice@example.com',
        'Subject: Test',
        '',
        '',
      })
      vim.b[bufnr].himalaya_account = 'test'
      vim.api.nvim_buf_set_name(bufnr, 'Himalaya/reply3')
      writing.setup(bufnr)
      local row = vim.fn.line('.')
      assert.are.equal(5, row)
    end)

    it('creates CursorMovedI autocmd', function()
      setup_compose_buffer()
      local autocmds = vim.api.nvim_get_autocmds({ group = 'himalaya_write_' .. bufnr })
      local has_cursor_moved_i = false
      for _, au in ipairs(autocmds) do
        if au.event == 'CursorMovedI' then
          has_cursor_moved_i = true
        end
      end
      assert.is_true(has_cursor_moved_i)
    end)

    it('clamps cursor to after label in insert mode', function()
      setup_compose_buffer()
      -- Move cursor to From: line, column 1 (inside label)
      vim.fn.cursor(1, 1)
      -- Trigger CursorMovedI
      vim.api.nvim_exec_autocmds('CursorMovedI', { buffer = bufnr })
      local col = vim.fn.col('.')
      -- Should be clamped to after "From: " (7 bytes)
      assert.is_true(col >= 7)
    end)

    it('does not clamp cursor on body lines', function()
      setup_compose_buffer()
      vim.fn.cursor(5, 1)
      vim.api.nvim_exec_autocmds('CursorMovedI', { buffer = bufnr })
      assert.are.equal(1, vim.fn.col('.'))
    end)

    it('does not clamp cursor when already past label', function()
      -- Set up buffer with content after labels
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
        'From: user@example.com',
        'To: alice@example.com',
        'Subject: Test',
        '',
        '',
      })
      vim.b[bufnr].himalaya_account = 'test'
      vim.api.nvim_buf_set_name(bufnr, 'Himalaya/write2')
      writing.setup(bufnr)
      -- "To: " is 4 bytes; put cursor at col 6 inside the email address
      vim.fn.cursor(2, 6)
      vim.api.nvim_exec_autocmds('CursorMovedI', { buffer = bufnr })
      assert.are.equal(6, vim.fn.col('.'))
    end)

    it('places cursor at body on reply even when Cc and Bcc are empty', function()
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
        'From: user@example.com',
        'To: alice@example.com',
        'Cc: ',
        'Bcc: ',
        'Subject: Re: Test',
        '',
        '',
      })
      vim.b[bufnr].himalaya_account = 'test'
      vim.b[bufnr].himalaya_compose_mode = 'reply'
      vim.api.nvim_buf_set_name(bufnr, 'Himalaya/reply-cc')
      writing.setup(bufnr)
      assert.are.equal(7, vim.fn.line('.'))
    end)

    it('navigates between header lines with <Tab> and <S-Tab>', function()
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, {
        'From: user@example.com',
        'To: ',
        'Cc: ',
        'Bcc: ',
        'Subject: ',
        '',
      })
      vim.b[bufnr].himalaya_account = 'test'
      vim.api.nvim_buf_set_name(bufnr, 'Himalaya/write-nav')
      writing.setup(bufnr)

      vim.cmd('stopinsert')
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<Tab>', true, false, true), 'mx', false)
      assert.are.equal(3, vim.fn.line('.'))
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<Tab>', true, false, true), 'mx', false)
      assert.are.equal(4, vim.fn.line('.'))
    end)
  end)
end)
