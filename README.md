<div align="center">
  <img src="./logo.svg" alt="Logo" width="128" height="128" />
  <h1>Himalaya Nvim</h1>
  <p>Neovim front-end for the <a href="https://github.com/pimalaya/himalaya">Himalaya CLI</a> — text-first mail for the terminal.</p>
  <p><em>🌱 Simplified himalaya-v3 fork of <a href="https://github.com/xav-ie/himalaya-nvim">xav-ie/himalaya-nvim</a>, descended from <a href="https://github.com/pimalaya/himalaya-vim">pimalaya/himalaya-vim</a></em></p>
</div>

## About this fork

> **⚠️ AI-assisted development.** This fork's work — the himalaya v3
> port, the browser-stack removal, the pandoc pipeline, layout changes,
> and most test migrations — was produced with substantial assistance
> from AI coding agents under human direction and review. Behavior is
> guarded by the bundled spec suite, but expect AI-shaped prose,
> occasional stale comments, and judgment calls that deserve a second
> look. Please file issues against **zerosign/himalaya-nvim** for
> anything introduced here; upstream (`xav-ie/himalaya-nvim`) is not
> responsible for this fork's changes.

This is a deliberately **simplified** fork, built to daily-drive mail on
foot + Neovim with the **himalaya CLI v3**:

- **v3-native end to end** — `--json`, `{iana,raw}` flags, `hasAttachment`,
  address arrays, `mailbox list`, `-m`, exit-3 partial results, per-item
  `errors` surfaced, listing `total`/`nextPage` metadata
- **No browser stack** — the image/chrome/cdp/websocket renderer
  (~4,500 lines, chrome-headless-shell + ImageMagick + a forked image.nvim)
  is gone. HTML mail is converted with **pandoc → Markdown** and styled by
  your Markdown plugin (`gI` toggles raw ↔ Markdown)
- **Pickers: snacks.nvim + native** — telescope/fzf integrations removed;
  falls back to `vim.ui.select`
- **Threads synthesized client-side** from `messageId`/`inReplyTo`
  (v3 removed `envelope thread`); `order by` replaced by client sorting
- **Dead-weight trim** — nix packaging, CI workflows, demo pipeline, debug
  instrumentation, and every v1-era compatibility path removed
- Requires **himalaya CLI ≥ 3.0** (main branch of this repo keeps the
  v1/v2-compatible `master`-era behavior at tag/commit `9652b54`)

### Thanks

- **[xavier / xav-ie](https://github.com/xav-ie)** — for
  [himalaya-nvim](https://github.com/xav-ie/himalaya-nvim): the thread
  view, search popup, listing UX, test harness, and docs this fork builds
  directly upon, and for the generous state-maintainer handoff of the
  original `pimalaya/himalaya-vim`
- **[Clément / soywod](https://github.com/soywod)** and the whole
  **[pimalaya](https://pimalaya.org)** project — the Himalaya CLI v3
  (plus ortie, neverest, cardamum, calendula, mml) and the original
  himalaya-vim plugin that started all of this
- **[Neovim](https://neovim.io)** maintainers — `vim.pack`, `winbar`,
  extmarks, and the UI model that make a terminal mail client this nice
  possible

<!-- GEN:media src="himalaya" alt="Himalaya demo" -->
<img src="https://himalaya-nvim.xav.ie/himalaya.svg?v=1" width="100%" alt="Himalaya demo">
<p align="center"><a href="https://himalaya-nvim.xav.ie/himalaya.mp4?v=1">▶ Watch as video</a></p>
<!-- /GEN:media -->

## Features

- **Flat envelope listing** — adaptive column layout, pagination, flag indicators, unread highlighting
- **Threaded view** — Unicode tree connectors, reverse toggle, per-thread grouping
- **Structured search** — popup with per-field input, field negation, date presets, live query preview
- **Sort toggle** — sort by date, from, subject, or to in ascending/descending order
- **Email reading** — split view with quoted-text folding and `]]`/`[[` navigation between emails
- **HTML as Markdown** — HTML bodies are converted through pandoc and shown as Markdown (`gI` toggles); text-native, works in any terminal, no browser or image protocol required
- **Composing** — write, reply, reply-all, forward with auto-save drafts and contact completion
- **Flag management** — mark seen/unseen, add/remove arbitrary flags, visual-mode bulk operations
- **Folder operations** — switch folders, copy/move emails between folders
- **Per-account signatures** — global or per-account email signatures
- **Manual refresh** — `R` re-fetches the current listing (no background poller)
- **Events system** — hook into `EmailsListed`, `EmailRead`, `ComposeOpened`, and more
- **Picker integration** — [snacks.nvim](https://github.com/folke/snacks.nvim) when installed, native `vim.ui.select` otherwise
- **Mock mode** — try the plugin without a real email account or CLI binary

## Requirements

- Neovim >= 0.10
- [Himalaya CLI v3](https://pimalaya.org/himalaya/cli/latest/installation/) — this fork requires >= 3.0 (not needed in mock mode)

**HTML mail**: converted through [pandoc](https://pandoc.org) (`pacman -S pandoc`)
into Markdown in the reading pane; pair with
[render-markdown.nvim](https://github.com/MeanderingProgrammer/render-markdown.nvim).
No conversion happens if pandoc is missing (plain text remains, `gI` is a no-op).

**HTML as Markdown** (default): requires `pandoc` (`pacman -S pandoc`). Pair with [render-markdown.nvim](https://github.com/MeanderingProgrammer/render-markdown.nvim) for styled display; `gI` toggles between the original text and the Markdown view.


## Installation

Install and configure the [Himalaya CLI](https://github.com/xav-ie/himalaya), then add
the plugin with [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  'xav-ie/himalaya-nvim',
  cmd = 'Himalaya',
  config = function()
    require('himalaya').setup({})
  end,
}
```

> **Note:** `require('himalaya').setup()` is required. It validates the CLI binary and applies configuration.

> **Try it without an account:** pass `mock = true` to explore the full UI with built-in sample data — no CLI binary or email account needed. See [mock mode](#mock-mode) in CONTRIBUTING.md.

## Configuration

All options with their defaults:

<!-- GEN:config -->
```lua
require('himalaya').setup({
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

  -- Date format (strftime)
  date_format = '%Y-%m-%d %H:%M',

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

  -- Outgoing compose formatting: compile Markdown body via pandoc into
  -- multipart/alternative (text/plain + text/html) on send and use
  -- filetype=markdown in the compose buffer for live Markdown rendering.
  compose = {
    markdown_html = true,
    markdown_editor = true,
  },

  -- Enable mock mode (no CLI binary or email account needed)
  mock = false,
})
```
<!-- /GEN:config -->

## Usage

Open the email listing:

```vim
:Himalaya
```

<!-- GEN:media src="listing" alt="Listing demo" -->
<img src="https://himalaya-nvim.xav.ie/listing.svg?v=1" width="100%" alt="Listing demo">
<p align="center"><a href="https://himalaya-nvim.xav.ie/listing.mp4?v=1">▶ Watch as video</a></p>
<!-- /GEN:media -->

### Flat listing

| Key         | Action                       |
| ----------- | ---------------------------- |
| `Enter`     | Read email under cursor      |
| `]]`        | Next page                    |
| `[[`        | Previous page                |
| `gt`        | Switch to thread view        |
| `g/`        | Open search popup            |
| `g?`        | Apply search preset          |
| `go`        | Toggle sort field/direction  |
| `]u` / `[u` | Jump to next/previous unread |
| `]r` / `[r` | Jump to next/previous read   |
| `?`         | Show keybind help            |

### Thread view

| Key         | Action                               |
| ----------- | ------------------------------------ |
| `Enter`     | Read email under cursor              |
| `]]`        | Next page                            |
| `[[`        | Previous page                        |
| `gt`        | Switch to flat listing               |
| `gT`        | Toggle reverse order (newest on top) |
| `g/`        | Open search popup                    |
| `g?`        | Apply search preset                  |
| `go`        | Toggle sort field/direction          |
| `]u` / `[u` | Jump to next/previous unread         |
| `?`         | Show keybind help                    |

<!-- GEN:media src="reply" alt="Reply demo" -->
<img src="https://himalaya-nvim.xav.ie/reply.svg?v=1" width="100%" alt="Reply demo">
<p align="center"><a href="https://himalaya-nvim.xav.ie/reply.mp4?v=1">▶ Watch as video</a></p>
<!-- /GEN:media -->

### Reading

| Key  | Action                                |
| ---- | ------------------------------------- |
| `]]` | Next email                            |
| `[[` | Previous email                        |
| `gr` | Reply                                 |
| `gR` | Reply all                             |
| `gf` | Forward                               |
| `gA` | Download attachments                  |
| `gC` | Copy to folder                        |
| `gM` | Move to folder                        |
| `A`  | Archive                               |
| `*`  | Toggle star (`flagged`)               |
| `gu` | Toggle read/unread (`seen`)           |
| `gD` | Delete                                |
| `gl` | Pick and open link in browser         |
| `gx` | Open link under cursor (or link list) |
| `gb` | View raw RFC 5322 source              |
| `gI` | Toggle Markdown view of the HTML body |
| `gH` | Toggle full headers & MIME parts      |
| `?`  | Show keybind help                     |

### HTML as Markdown

HTML-only emails are auto-converted with pandoc (`gfm-raw_html`) into the
reading buffer and highlighted by your Markdown plugin. `gI` toggles back
to the raw text view; `html_markdown = { enabled = false }` disables it.

## Search

The search popup (`g/`) provides structured per-field input:

| Field   | Description                                           |
| ------- | ----------------------------------------------------- |
| folder  | Target folder (Tab to complete)                       |
| subject | Subject text pattern                                  |
| body    | Body text pattern (linked to subject by default)      |
| from    | Sender pattern                                        |
| to      | Recipient pattern                                     |
| when    | Date filter (Tab for presets: today, past week, etc.) |
| flag    | Flag filter (Tab to complete: Seen, Flagged, etc.)    |
| query   | Live-updated composite query                          |

- **Tab** / **Shift-Tab** — navigate between fields (or complete on completable fields)
- **Ctrl-x** — toggle field negation
- **Enter** — submit search
- **Esc** — cancel

<!-- GEN:media src="compose" alt="Compose demo" -->
<img src="https://himalaya-nvim.xav.ie/compose.svg?v=1" width="100%" alt="Compose demo">
<p align="center"><a href="https://himalaya-nvim.xav.ie/compose.mp4?v=1">▶ Watch as video</a></p>
<!-- /GEN:media -->

### Composing

| Key  | Action                      |
| ---- | --------------------------- |
| `gw` | Write new email             |
| `gr` | Reply to email under cursor |
| `gR` | Reply all                   |
| `gf` | Forward email               |

In the compose buffer:

- `:w` saves the email to Drafts (tracking its draft ID so subsequent `:w` updates replace the old copy instead of duplicating, and sending deletes the draft; drafts remain raw Markdown)
- `<CR>` on a draft in `Drafts` (or `ge`) opens the draft for editing
- Compose buffers default to `filetype = 'markdown'` so `render-markdown.nvim` renders headings, bold, code blocks, and tables inline while typing (`compose.markdown_editor = false` keeps `filetype = 'mail'`)
- `gp` (or choosing `Preview` in the `<C-s>`/`gs` popup) opens a rendered preview split (`gh` toggles raw generated HTML, `<C-s>`/`gs` sends, `q` closes back to editing)
- `<C-s>` (insert/normal) or `gs` / `:HimalayaSend` opens a confirmation popup (`Send email` / `Preview` / `Save as draft` / `Cancel`) and sends (compiling Markdown via `pandoc` into `multipart/alternative` `text/plain` + `text/html` when `pandoc` is installed)
- `gm` toggles between `md->html` and `plain` per compose buffer (set `compose = { markdown_html = false }` to default to plain text)
- Closing an unsaved buffer prompts `(d)raft, (q)uit or (c)ancel?`
- `<Tab>` / `<S-Tab>` jumps between `To:` / `Cc:` / `Bcc:` / `Subject:` / body
- Contact completion: `Ctrl-x Ctrl-u` (requires `complete_contact_cmd`)

### Common bindings (listing and thread view)

| Key   | Action                        |
| ----- | ----------------------------- |
| `ga`  | Switch account (picker)       |
| `]a`  | Switch to next account        |
| `[a`  | Switch to previous account    |
| `gi`  | Jump to INBOX                 |
| `gm`  | Switch folder                 |
| `gw`  | Write new email               |
| `A`   | Archive email                 |
| `*`   | Toggle star (`flagged`)       |
| `gu`  | Toggle read/unread (`seen`)   |
| `dd`  | Delete email                  |
| `gs`  | Mark as seen                  |
| `gS`  | Mark as unseen                |
| `gFa` | Add flag                      |
| `gFr` | Remove flag                   |
| `gC`  | Copy to folder                |
| `gM`  | Move to folder                |
| `gA`  | Download attachments          |
| `gb`  | View raw RFC 5322 source      |

Visual mode: `d`, `A`, `*`, `gu`, `gs`, `gS`, `gFa`, `gFr`, `gC`, `gM` work on selected range.

## Customization

### Keymap overrides

Remap any binding by its plug name, or set to `false` to disable:

```lua
require('himalaya').setup({
  keymaps = {
    ['email-read'] = 'o',           -- open email with 'o' instead of Enter
    ['email-delete'] = false,       -- disable dd delete
    ['email-toggle-sort'] = 'gO',   -- remap sort toggle
  },
})
```

### Events

Subscribe to plugin events for custom behavior:

```lua
local events = require('himalaya.events')

events.on('EmailsListed', function(data) ... end)
events.on('EmailRead', function(data) ... end)
events.on('ComposeOpened', function(data) ... end)
```

See [CONTRIBUTING.md](./CONTRIBUTING.md#all-events) for the full list of events and their payloads.

### Signatures

Set a global signature or per-account signatures:

```lua
require('himalaya').setup({
  -- Global signature
  signature = '\n--\nSent with himalaya',

  -- Or per-account
  signature = {
    personal = '\n--\nJohn Doe',
    work = '\n--\nJohn Doe\nSoftware Engineer\nAcme Corp',
  },
})
```

### Search presets

Define named search presets for quick access via `g?`:

```lua
require('himalaya').setup({
  search_presets = {
    { name = 'Unread', query = 'not flag Seen' },
    { name = 'Flagged', query = 'flag Flagged' },
    { name = 'This week', query = 'after ' .. os.date('%Y-%m-%d', os.time() - 7 * 86400) },
  },
})
```

## Contributing

See [CONTRIBUTING.md](./CONTRIBUTING.md) for development setup, testing, the
full events reference, and a guide to writing plugins that extend himalaya-nvim.
