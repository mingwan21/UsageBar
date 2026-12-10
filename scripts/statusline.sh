#!/bin/sh
# Claude Code status line for UsageBar.
# Claude Code pipes session JSON in on stdin. This saves only `.rate_limits`
# (plan usage percentages and reset times) for UsageBar to read, then prints
# a short status line. Install as ~/.claude/usagebar/statusline.sh.

dir="$HOME/.claude/usagebar"
input=$(cat)

# Find jq. Recent macOS ships /usr/bin/jq; Homebrew installs it elsewhere, and
# PATH can be minimal when Claude Code is started outside a terminal.
JQ=""
for candidate in /usr/bin/jq /opt/homebrew/bin/jq /usr/local/bin/jq "$(command -v jq 2>/dev/null)"; do
    if [ -n "$candidate" ] && [ -x "$candidate" ]; then
        JQ=$candidate
        break
    fi
done
if [ -z "$JQ" ]; then
    echo "UsageBar: jq가 없어 사용량을 저장하지 못합니다"
    exit 0
fi

limits=$(printf '%s' "$input" | "$JQ" -c '.rate_limits // empty' 2>/dev/null)
if [ -n "$limits" ] && [ "$limits" != "null" ] && [ "$limits" != "{}" ]; then
    mkdir -p "$dir"
    tmp="$dir/.rate_limits.$$"
    # Write then rename, so UsageBar never reads a half-written file.
    if printf '{"captured_at":%s,"rate_limits":%s}\n' "$(date +%s)" "$limits" > "$tmp"; then
        mv -f "$tmp" "$dir/rate_limits.json"
    else
        rm -f "$tmp"
    fi
fi

printf '%s' "$input" | "$JQ" -r '
  [ ([.model.display_name, .effort.level] | map(select(. != null and . != "")) | join(" ") | select(. != "")),
    (.rate_limits.five_hour.used_percentage // empty | "5h \(round)%"),
    (.rate_limits.seven_day.used_percentage // empty | "7d \(round)%")
  ] | join(" | ")' 2>/dev/null
exit 0
