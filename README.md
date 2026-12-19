# claude-usage-statusline

A small status line for [Claude Code](https://claude.com/claude-code) that sits at the bottom of the terminal and looks like it shipped with it:

```
context 13% · Claude 23% 5h 74% wk · GPT 10% 5h 2% wk
```

- **context**: how full the current context window is
- **Claude**: your Claude plan usage for the 5-hour and weekly windows
- **GPT**: your ChatGPT / Codex plan usage for the 5-hour and weekly windows

Labels are soft grey and numbers are lavender. A number turns amber at 60% and red at 85%.

## Install

Needs `jq` and `bash`.

```sh
mkdir -p ~/.claude/statusline
curl -fsSL https://raw.githubusercontent.com/benjamincwhite99/claude-usage-statusline/main/usage.sh -o ~/.claude/statusline/usage.sh
chmod +x ~/.claude/statusline/usage.sh
```

Then add this to `~/.claude/settings.json`:

```json
"statusLine": {
  "type": "command",
  "command": "bash ~/.claude/statusline/usage.sh",
  "padding": 0
}
```

## Where the numbers come from

- **Context and Claude usage** come straight from the JSON Claude Code passes to the status line (`context_window.used_percentage` and `rate_limits`).
- **GPT usage** is read from the newest [Codex CLI](https://github.com/openai/codex) session log in `~/.codex/sessions`. It updates whenever you use Codex. If a window has reset since your last Codex session, it shows 0%. Without Codex you'll see `–`.

## Customise

Colours are 256-colour codes near the top of `usage.sh`:

- labels: `38;5;248` (higher is brighter, up to 255)
- numbers: `38;5;183` (try `111` for blue or `114` for green)

## License

MIT
