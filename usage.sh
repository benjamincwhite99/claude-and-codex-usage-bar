#!/usr/bin/env bash
# Status line: context % · Claude plan usage · GPT (Codex) plan usage
# Second line: tokens used today and all time, for each
now=$(date +%s)
today=$(date +%F)
cache="${XDG_CACHE_HOME:-$HOME/.cache}/claude-usage-statusline"

# format an epoch time, on macOS or Linux
fmt() { date -r "$1" "$2" 2>/dev/null || date -d "@$1" "$2"; }

# add rows (time, id, tokens) from logs changed since the last run to a ledger,
# keeping one row per id. Rows stay after the logs themselves are deleted.
collect() { # name, text to match, jq filter, log folders...
  local ledger="$cache/$1.tsv" stamp="$cache/$1.stamp" match="$2" filter="$3" f
  shift 3
  touch "$ledger"
  local newer=(); [ -f "$stamp" ] && newer=(-newer "$stamp")
  touch -t "$(fmt $((now - 5)) +%Y%m%d%H%M.%S)" "$stamp.new"
  {
    cat "$ledger"
    find "$@" -name '*.jsonl' ${newer[@]+"${newer[@]}"} 2>/dev/null | while IFS= read -r f; do
      grep "$match" "$f" | jq -rR --arg f "${f##*/}" "fromjson? | $filter | @tsv" 2>/dev/null
    done
  } | awk -F'\t' -v OFS='\t' '!($2 in n) || $3 > n[$2] { n[$2] = $3; t[$2] = $1 }
      END { for (i in n) print t[i], i, n[i] }' > "$ledger.new" &&
    mv "$ledger.new" "$ledger" && mv "$stamp.new" "$stamp"
}
# total tokens in a ledger from a UTC time onwards
since() { awk -F'\t' -v from="$2" '$1 >= from { s += $3 } END { printf "%.0f", s }' "$cache/$1.tsv"; }

# recount tokens; runs in the background because the first pass can take a while
if [ "${1:-}" = "--refresh" ]; then
  mkdir -p "$cache"
  # clear a lock left by a run that was killed
  find "$cache/lock" -maxdepth 0 -mmin +5 -exec rmdir {} \; 2>/dev/null
  mkdir "$cache/lock" 2>/dev/null || exit 0
  trap 'rmdir "$cache/lock"' EXIT
  trap 'exit 1' HUP INT TERM

  midnight=$(date -d "$today 00:00:00" +%s 2>/dev/null || date -j -f '%Y-%m-%d %H:%M:%S' "$today 00:00:00" +%s)
  midnight=$(TZ=UTC0 fmt "$midnight" +%Y-%m-%dT%H:%M:%S)

  collect claude '"usage"' 'select(.type == "assistant" and .message.usage) | [.timestamp, .message.id,
    (.message.usage | (.input_tokens // 0) + (.output_tokens // 0)
      + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0))]' "$HOME/.claude/projects"
  collect codex '"token_count"' 'select(.payload.info) | .timestamp as $t | .payload.info |
    [$t, "\($f):\(.total_token_usage.total_tokens)", .last_token_usage.total_tokens]' \
    "$HOME/.codex/sessions" "$HOME/.codex/archived_sessions"

  # Claude all time: Claude Code's own saved totals, plus everything after them
  read -r saved from < <(jq -r '[([.modelUsage[]? | .inputTokens + .outputTokens
      + .cacheReadInputTokens + .cacheCreationInputTokens] | add // 0),
    .countedBefore // ((.lastComputedDate // "0") + "T99")] | @tsv' "$HOME/.claude/stats-cache.json" 2>/dev/null)
  [ -z "$from" ] && saved=0 from=0
  ca=$(( saved + $(since claude "$from") ))

  # GPT all time: Codex's own per-session totals, or the logs if those aren't readable
  ga=$(since codex 0)
  db=$(ls -t "$HOME"/.codex/state_*.sqlite 2>/dev/null | head -1)
  if [ -n "$db" ]; then
    n=$(sqlite3 -readonly "$db" 'select sum(tokens_used) from threads' 2>/dev/null)
    [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -gt "$ga" ] && ga=$n
  fi

  printf '%s %s %s %s %s\n' "$today" "$(since claude "$midnight")" "$ca" "$(since codex "$midnight")" "$ga" \
    > "$cache/totals.new" && mv "$cache/totals.new" "$cache/totals"
  exit
fi

in=$(cat)

dim=$'\033[38;5;248m'; rst=$'\033[0m'
# colour a percentage: plain under 60, amber 60-84, red 85+
pct() {
  local v=${1:-}; [ -z "$v" ] && { printf '%s–%s' "$dim" "$rst"; return; }
  v=${v%.*}
  if   [ "$v" -ge 85 ]; then printf '\033[38;5;167m%s%%%s' "$v" "$rst"
  elif [ "$v" -ge 60 ]; then printf '\033[38;5;179m%s%%%s' "$v" "$rst"
  else printf '\033[38;5;183m%s%%%s' "$v" "$rst"; fi
}
# shorten a token count: 950k, 4.2M, 5.4B
tok() {
  [ -z "${1:-}" ] && { printf '%s–%s' "$dim" "$rst"; return; }
  printf '\033[38;5;183m%s%s' "$(awk -v n="$1" 'BEGIN {
    split("k M B T", u, " "); i = 0
    while (n >= 999.5 && i < 4) { n /= 1000; i++ }
    printf (i && n < 9.95 ? "%.1f%s" : "%.0f%s"), n, (i ? u[i] : "") }')" "$rst"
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

# tokens: show the last count, and start a new one if it's over 30 seconds old
day= ct= ca= gt= ga=
[ -f "$cache/totals" ] && read -r day ct ca gt ga < "$cache/totals"
[ -n "$day" ] && [ "$day" != "$today" ] && ct=0 gt=0
if [ -z "$(find "$cache/totals" -newermt "$(fmt $((now - 30)) '+%Y-%m-%d %H:%M:%S')" 2>/dev/null)" ]; then
  nohup bash "$0" --refresh </dev/null >/dev/null 2>&1 &
fi
out+=$'\n'"${dim}tokens${rst}"
out+="$sep${dim}Claude${rst} $(tok "$ct") ${dim}today${rst} $(tok "$ca") ${dim}all time${rst}"
out+="$sep${dim}GPT${rst} $(tok "$gt") ${dim}today${rst} $(tok "$ga") ${dim}all time${rst}"

printf '%s' "$out"
