describe('himalaya.ui.message_view', function()
  local mv

  before_each(function()
    package.loaded['himalaya.ui.message_view'] = nil
    mv = require('himalaya.ui.message_view')
  end)

  it('builds aligned header card, divider, and attachments from v3 JSON', function()
    local view = mv.build({
      id = '42',
      headers = {
        from = { { name = 'Alice', email = 'alice@example.org' } },
        to = { { name = '', email = 'bob@example.org' } },
        date = '2026-01-10T09:05:00Z',
        subject = 'Weekly update',
      },
      text = 'Hello Bob,\n\n\n\nFirst paragraph.\n\n\nSecond paragraph.\n\n',
      parts = {
        { id = '1', role = 'body', mime = 'text/plain', size = 50 },
        { id = '2', role = 'attachment', mime = 'application/pdf', filename = 'report.pdf', size = 2048 },
      },
    }, { divider_width = 40, account = 'work', folder = 'INBOX', email_id = '42' })

    assert.are.equal('From:     Alice <alice@example.org>', view.lines[1])
    assert.are.equal('To:       bob@example.org', view.lines[2])
    assert.are.equal('Date:     2026-01-10 09:05', view.lines[3])
    assert.are.equal('Subject:  Weekly update', view.lines[4])
    assert.are.equal('Files:    report.pdf (2.0 KB)', view.lines[5])
    assert.are.equal(string.rep('─', 40), view.lines[6])
    assert.are.equal('', view.lines[7])
    assert.are.equal('Hello Bob,', view.lines[8])
    assert.are.equal('', view.lines[9])
    assert.are.equal('First paragraph.', view.lines[10])
    assert.are.equal('', view.lines[11])
    assert.are.equal('Second paragraph.', view.lines[12])
    assert.are.equal(12, #view.lines)
    assert.are.equal(1, view.meta.attachment_count)
  end)

  it('strips MML MIME part header noise from plain-text bodies', function()
    local raw = table.concat({
      'From: sender@example.org',
      'Subject: Plain test',
      '',
      '[2] text/plain (460 B)',
      '  Content-Type: text/plain; charset=utf-8',
      '  Content-Transfer-Encoding: base64',
      '',
      'Hi there,',
      '',
      '',
      'Done.',
    }, '\n')

    local view = mv.build(raw, { divider_width = 30 })
    local joined = table.concat(view.lines, '\n')
    assert.is_falsy(joined:find('Content%-Transfer%-Encoding'))
    assert.is_falsy(joined:find('%[2%] text/plain'))
    assert.is_truthy(joined:find('Hi there,'))
    assert.is_truthy(joined:find('Done%.'))
  end)

  it('opens and closes details floating window via open_details()', function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    vim.b[buf].himalaya_message_meta = {
      account = 'work',
      folder = 'INBOX',
      id = '42',
      flags = { { iana = 'seen' } },
      headers = {
        from = 'Alice <alice@example.org>',
        message_id = 'msg-42@example.org',
      },
      parts = {
        { id = '1', role = 'body', mime = 'text/plain', size = 128, charset = 'utf-8' },
      },
    }

    local before = #vim.api.nvim_tabpage_list_wins(0)
    mv.open_details(buf)
    assert.are.equal(before + 1, #vim.api.nvim_tabpage_list_wins(0))

    local float_buf = vim.api.nvim_get_current_buf()
    local detail_lines = vim.api.nvim_buf_get_lines(float_buf, 0, -1, false)
    local joined = table.concat(detail_lines, '\n')
    assert.is_truthy(joined:find('msg%-42@example%.org'))
    assert.is_truthy(joined:find('%[1%] body'))

    vim.cmd('normal q')
    assert.are.equal(before, #vim.api.nvim_tabpage_list_wins(0))
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it('extracts unique links from buffer, HTML part, and List-Unsubscribe', function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
      'Visit https://example.org/docs. Also https://example.org/docs,',
    })
    vim.b[buf].himalaya_html_body = '<a href="https://example.org/portal">link</a>'
    vim.b[buf].himalaya_message_meta = {
      headers = { list_unsubscribe = '<https://example.org/unsub>' },
    }

    local links = mv.extract_links(buf)
    assert.are.same({
      'https://example.org/docs',
      'https://example.org/portal',
      'https://example.org/unsub',
    }, links)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)

  it('opens URL under cursor with vim.ui.open', function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'Check https://example.org/hello.' })
    vim.api.nvim_win_set_cursor(0, { 1, 10 })

    local opened
    local orig_open = vim.ui.open
    vim.ui.open = function(url)
      opened = url
    end
    mv.open_link_at_cursor(buf)
    vim.ui.open = orig_open

    assert.are.equal('https://example.org/hello', opened)
    vim.api.nvim_buf_delete(buf, { force = true })
  end)
end)
