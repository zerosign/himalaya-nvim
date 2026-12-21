-- HTML -> Markdown reading (lua/himalaya/domain/email/markdown.lua)

describe('himalaya.domain.email.markdown', function()
  local md
  local orig_system, orig_executable

  before_each(function()
    package.loaded['himalaya.domain.email.markdown'] = nil
    package.loaded['himalaya.config'] = nil
    orig_system = vim.system
    orig_executable = vim.fn.executable
    local cfg = { html_markdown = { enabled = true, auto = true, binary = 'pandoc' } }
    package.loaded['himalaya.config'] = {
      get = function()
        return cfg
      end,
    }
    md = require('himalaya.domain.email.markdown')
    vim.fn.executable = function()
      return 1
    end
  end)

  after_each(function()
    vim.system = orig_system
    vim.fn.executable = orig_executable
  end)

  describe('looks_like_html', function()
    it('detects doctype and root tags', function()
      assert.is_true(md.looks_like_html('<!DOCTYPE html><html><body>hello</body></html>'))
      assert.is_true(md.looks_like_html('<html lang="en"><head></head><body>x</body></html>'))
    end)
    it('detects three-plus generic tags without html root', function()
      assert.is_true(md.looks_like_html('<table><tr><td>cell</td></tr></table>'))
    end)
    it('rejects plain text and short input', function()
      assert.is_false(md.looks_like_html('Just a plain sentence about a < project.'))
      assert.is_false(md.looks_like_html('tiny'))
      assert.is_false(md.looks_like_html(nil))
    end)
  end)

  describe('toggle', function()
    local function make_reading_buf(body)
      local buf = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
        'From: sender@example.org',
        'Subject: test html mail',
        '',
      })
      for _, l in ipairs(vim.split(body, '\n', { plain = true })) do
        local n = vim.api.nvim_buf_line_count(buf)
        vim.api.nvim_buf_set_lines(buf, n, n, false, { l })
      end
      vim.b[buf].himalaya_current_email_id = '77'
      return buf
    end

    it('replaces an HTML body with the pandoc output and restores on second toggle', function()
      local system_opts_seen
      vim.system = function(cmd, opts, cb)
        assert.are.same({ 'pandoc', '-f', 'html-native', '-t', 'gfm-raw_html', '--wrap=none' }, cmd)
        system_opts_seen = opts
        cb({ code = 0, stdout = '# Heading\n\n**bold**' })
        return { kill = function() end, wait = function() end }
      end

      local buf = make_reading_buf('<html><body><h1>Heading</h1></body></html>')
      md.toggle(buf)
      vim.wait(200, function()
        return vim.b[buf].himalaya_md_original ~= nil
      end)
      assert.is_not_nil(system_opts_seen.stdin:find('<h1>'))
      local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      assert.are.equal('From: sender@example.org', lines[1])
      local joined = table.concat(lines, '\n')
      assert.is_truthy(joined:find('# Heading'))
      assert.are.equal('markdown', vim.bo[buf].filetype)

      md.toggle(buf)
      lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      joined = table.concat(lines, '\n')
      assert.is_truthy(joined:find('<h1>'))
      assert.is_nil(vim.b[buf].himalaya_md_original)
      assert.are.equal('himalaya-email-reading', vim.bo[buf].filetype)
    end)

    it('leaves plain-text bodies untouched', function()
      local called = false
      vim.system = function(_, _, cb)
        called = true
        cb({ code = 0, stdout = '' })
        return { kill = function() end, wait = function() end }
      end
      local buf = make_reading_buf('Hello, plain world. Nothing to convert here at all.')
      md.toggle(buf)
      assert.is_false(called)
      assert.is_nil(vim.b[buf].himalaya_md_original)
    end)

    it('warns without pandoc and does not touch the buffer', function()
      vim.fn.executable = function()
        return 0
      end
      local buf = make_reading_buf('<html><body><h1>x</h1></body></html>')
      md.toggle(buf)
      assert.is_nil(vim.b[buf].himalaya_md_original)
      vim.api.nvim_buf_delete(buf, { force = true })
    end)

    it('auto_render is silent when no HTML body is present', function()
      local logged = false
      local log_mod = require('himalaya.log')
      local orig_info = log_mod.info
      log_mod.info = function()
        logged = true
      end
      local buf = make_reading_buf('Plain text email body.')
      md.auto_render(buf)
      log_mod.info = orig_info
      assert.is_false(logged)
      vim.api.nvim_buf_delete(buf, { force = true })
    end)

    it('converts stored himalaya_html_body while preserving header count', function()
      vim.system = function(_, _, cb)
        cb({ code = 0, stdout = '## HTML Section\n\nBody text' })
        return { kill = function() end, wait = function() end }
      end
      local buf = make_reading_buf('Plain fallback text')
      vim.b[buf].himalaya_header_line_count = 3
      vim.b[buf].himalaya_html_body = '<html><body><h2>HTML Section</h2><p>Body text</p></body></html>'
      md.auto_render(buf)
      vim.wait(200, function()
        return vim.b[buf].himalaya_md_original ~= nil
      end)
      local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      assert.are.equal('From: sender@example.org', lines[1])
      local joined = table.concat(lines, '\n')
      assert.is_truthy(joined:find('## HTML Section'))
      vim.api.nvim_buf_delete(buf, { force = true })
    end)
  end)

  describe('to_html', function()
    it('converts GFM markdown into a styled HTML email document via pandoc', function()
      local cmd_seen, stdin_seen
      vim.system = function(cmd, opts)
        cmd_seen = cmd
        stdin_seen = opts.stdin
        return {
          wait = function()
            return { code = 0, stdout = '<h1 id="hi">Hi</h1>\n<p><strong>bold</strong></p>\n' }
          end,
        }
      end

      local html = md.to_html('# Hi\n\n**bold**')
      assert.are.same({ 'pandoc', '-f', 'gfm', '-t', 'html', '--wrap=none' }, cmd_seen)
      assert.are.equal('# Hi\n\n**bold**', stdin_seen)
      assert.is_truthy(html:find('<!DOCTYPE html>', 1, true))
      assert.is_truthy(html:find('<style>', 1, true))
      assert.is_truthy(html:find('<h1 id="hi">Hi</h1>', 1, true))
    end)

    it('returns nil for blank input, missing pandoc, or conversion error', function()
      assert.is_nil(md.to_html('   \n  '))

      vim.fn.executable = function()
        return 0
      end
      assert.is_nil(md.to_html('# Hi'))

      vim.fn.executable = function()
        return 1
      end
      vim.system = function()
        return {
          wait = function()
            return { code = 1, stdout = '' }
          end,
        }
      end
      assert.is_nil(md.to_html('# Hi'))
    end)
  end)

  describe('from_html_sync', function()
    it('converts compiled HTML back to GFM markdown for preview', function()
      local cmd_seen, stdin_seen
      vim.system = function(cmd, opts)
        cmd_seen = cmd
        stdin_seen = opts.stdin
        return {
          wait = function()
            return { code = 0, stdout = '# Hi\n\n**bold**\n' }
          end,
        }
      end

      local out = md.from_html_sync('<html><body><h1>Hi</h1></body></html>')
      assert.are.same({ 'pandoc', '-f', 'html-native', '-t', 'gfm-raw_html', '--wrap=none' }, cmd_seen)
      assert.is_truthy(stdin_seen:find('<h1>Hi</h1>', 1, true))
      assert.are.equal('# Hi\n\n**bold**\n', out)
      assert.is_nil(md.from_html_sync(''))
    end)
  end)
end)
