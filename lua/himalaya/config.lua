local M = {}

local defaults = {
  -- Path to the himalaya CLI binary
  executable = 'himalaya',

  -- Path to a custom himalaya config file (nil = CLI default)
  config_path = nil,

  -- Picker backend for folder/account selection: 'snacks' | 'native' (nil = auto-detect, snacks when installed)
  folder_picker = nil,

  -- Shell command for contact completion (omnifunc); %s = query
  complete_contact_cmd = nil,

  -- Prompt before destructive actions (delete, move)
  always_confirm = true,

  -- Flag display characters in the listing
  flags = {
    header = 'FLGS',
    flagged = '!',
    unseen = '*',
    answered = 'R',
    attachment = '@',
  },

  -- Compact flags into the subject column instead of a separate column.
  -- nil/false: never (5-column layout), true: when narrow, "always": always.
  compact_flags = true,

  -- Compact IDs: remove the ID column and reclaim its width for the subject.
  -- nil/false: never, true: when narrow, "always": always.
  compact_ids = 'always',

  -- Show vertical separators between columns
  gutters = true,

  -- Date format (strftime, or 'smart' for aerc/Gmail-style today=HH:MM, year=Mon DD, older=YYYY-MM-DD)
  date_format = 'smart',

  -- Target folder/role for one-key archive (A)
  archive_folder = 'archive',

  -- Compact date format used when the listing is too narrow for the full FROM column.
  compact_date_format = '%m/%d',

  -- Start in thread view instead of flat listing
  thread_view = false,

  -- Show newest messages at top in thread view
  thread_reverse = false,

  -- Named search presets for quick access via g?
  search_presets = {},

  -- Override default keybinds (key = plug-name, value = key or false)
  keymaps = {},

  -- Per-account email signatures: string or { account_name = string }
  signature = nil,

  -- Reading pane split configuration.
  -- threshold: listing width at which 'over' vs 'under' is chosen.
  -- size: 0.0–1.0 = fraction of space; >1 = absolute cols/rows (shared default)
  -- over/under: direction string ('left'|'right'|'above'|'below')
  --   or table { side = direction, size = number } to override size per branch.
  reading_split = {
    threshold = 115,
    size = 0.6,
    over = 'below',
    under = 'below',
  },

  -- HTML -> Markdown rendering: text-native rich-mail viewing.
  -- Emails carrying HTML parts are converted with pandoc and displayed
  -- as Markdown (pairs with render-markdown.nvim / any markdown viewer).
  -- No browser, no image protocol, works in foot and over ssh.
  --   enabled: master switch; auto: convert HTML bodies right after open;
  --   binary: pandoc executable.
  html_markdown = {
    enabled = true,
    auto = true,
    binary = 'pandoc',
  },

  -- Outgoing compose formatting:
  --   markdown_html: compile Markdown compose bodies via pandoc into a
  --     multipart/alternative (text/plain + text/html) email on send so Gmail
  --     and rich-text clients render formatting cleanly while keeping drafts
  --     editable as Markdown (gm in compose buffer toggles per message).
  --   markdown_editor: use filetype=markdown in the compose buffer while
  --     markdown mode is active so render-markdown.nvim renders live previews.
  compose = {
    markdown_html = true,
    markdown_editor = true,
  },

  -- Enable mock mode (no CLI binary or email account needed)
  mock = false,
}

local current = vim.deepcopy(defaults)

function M.setup(opts)
  current = vim.tbl_deep_extend('force', vim.deepcopy(defaults), opts or {})
end

function M.get()
  return current
end

--- Set a single config key.
--- @param key string
--- @param value any
function M.set(key, value)
  current[key] = value
end

function M._reset()
  current = vim.deepcopy(defaults)
end

return M
