#!/bin/sh
# Claude Code status line for UsageBar.
# Claude Code pipes session JSON in on stdin. This saves only `.rate_limits`
# (plan usage percentages and reset times) for UsageBar to read, then prints
# a short status line. Install as ~/.claude/usagebar/statusline.sh.

dir="$HOME/.claude/usagebar"
input=$(cat)

limits=$(printf '%s' "$input" | /usr/bin/jq -c '.rate_limits // empty' 2>/dev/null)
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

printf '%s' "$input" | /usr/bin/jq -r '
  [ (.model.display_name // empty),
    (.rate_limits.five_hour.used_percentage // empty | "5h \(round)%"),
    (.rate_limits.seven_day.used_percentage // empty | "7d \(round)%")
  ] | join(" | ")' 2>/dev/null
exit 0
