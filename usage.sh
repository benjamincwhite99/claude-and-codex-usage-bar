#!/usr/bin/env bash
# Status line: context % · Claude plan usage · GPT (Codex) plan usage
in=$(cat)
now=$(date +%s)

dim=$'\033[38;5;248m'; rst=$'\033[0m'
# colour a percentage: plain under 60, amber 60-84, red 85+
pct() {
  local v=${1:-}; [ -z "$v" ] && { printf '%s–%s' "$dim" "$rst"; return; }
  v=${v%.*}
  if   [ "$v" -ge 85 ]; then printf '\033[38;5;167m%s%%%s' "$v" "$rst"
  elif [ "$v" -ge 60 ]; then printf '\033[38;5;179m%s%%%s' "$v" "$rst"
  else printf '\033[38;5;183m%s%%%s' "$v" "$rst"; fi
}
# drop a value whose window has already reset
live() { [[ "${2%.*}" =~ ^[0-9]+$ ]] && [ "${2%.*}" -lt "$now" ] && echo 0 || echo "$1"; }

read -r ctx c5 c5r c7 c7r < <(jq -r '[
  .context_window.used_percentage // "",
  .rate_limits.five_hour.used_percentage // "", .rate_limits.five_hour.resets_at // "",
  .rate_limits.seven_day.used_percentage // "", .rate_limits.seven_day.resets_at // ""
] | map(tostring | if . == "" then "-" else . end) | @tsv' <<<"$in")
for v in ctx c5 c5r c7 c7r; do [ "${!v}" = "-" ] && printf -v "$v" ''; done
c5=$(live "$c5" "$c5r"); c7=$(live "$c7" "$c7r")

# GPT: latest rate_limits from the newest Codex session log
g5= g7=
f=$(find "$HOME/.codex/sessions" -name '*.jsonl' -mtime -8 2>/dev/null | xargs ls -t 2>/dev/null | head -1)
if [ -n "$f" ]; then
  line=$(tail -n 400 "$f" | grep '"rate_limits"' | tail -1)
  if [ -n "$line" ]; then
    read -r g5 g5r g7 g7r < <(jq -r '.. | objects | select(has("primary") and has("secondary")) |
      [.primary.used_percent, .primary.resets_at, .secondary.used_percent, .secondary.resets_at] | map(tostring) | @tsv' <<<"$line" 2>/dev/null | head -1)
    g5=$(live "$g5" "$g5r"); g7=$(live "$g7" "$g7r")
  fi
fi

sep="${dim} · ${rst}"
out="${dim}context${rst} $(pct "$ctx")"
out+="$sep${dim}Claude${rst} $(pct "$c5") ${dim}5h${rst} $(pct "$c7") ${dim}wk${rst}"
out+="$sep${dim}GPT${rst} $(pct "$g5") ${dim}5h${rst} $(pct "$g7") ${dim}wk${rst}"

# keep the ponytail tag when it's active
pt=$(ls -d "$HOME"/.claude/plugins/cache/ponytail/ponytail/*/hooks/ponytail-statusline.sh 2>/dev/null | tail -1)
[ -n "$pt" ] && tag=$(bash "$pt" </dev/null 2>/dev/null) && [ -n "$tag" ] && out+="$sep$tag"

printf '%s' "$out"
