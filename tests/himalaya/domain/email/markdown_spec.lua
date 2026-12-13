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
  end)
end)
