#!/bin/sh
set -eu

# Exercise the production launcher without starting the ministry or contacting a Sprite.
root=$(cd "$(dirname "$0")/../.." && pwd)
sandbox=$(mktemp -d)
trap 'rm -rf "$sandbox"' EXIT
mkdir -p "$sandbox/Scripts" "$sandbox/runtime"
cp "$root/Scripts/daily-cycle" "$sandbox/Scripts/"
real_timeout=$(command -v timeout)
export real_timeout
export PATH="$sandbox:$PATH" MUA_EXECUTABLE="$sandbox/ministry" trace="$sandbox/trace"

cat > "$sandbox/sprite-env" <<'EOF'
#!/bin/sh
echo "find $3" >> "$trace"
if [ "$3" = openrouter ] && [ "${no_model:-}" = yes ]; then exit 1; fi
if [ "$3" = api.buffer.com ] && [ "${offline:-}" = yes ]; then exit 1; fi
echo "$3"
EOF
# Keep the production deadline visible in the trace, but expire a deliberately
# stalled test worker after one second so that the real signal path is exercised.
cat > "$sandbox/timeout" <<'EOF'
#!/bin/sh
if [ "$1" = -k ]; then
    echo "limit $1 $2 $3" >> "$trace"
    if [ "${stall:-}" = yes ]; then
        shift 3
        exec "$real_timeout" -k 1 1 "$@"
    fi
fi
exec "$real_timeout" "$@"
EOF
cat > "$MUA_EXECUTABLE" <<'EOF'
#!/bin/sh
set -eu
case "$1" in
    select-topic)
        echo "$* $MUA_SPRITE_DISCOVERY" >> "$trace" ;;
    daily-cycle)
        echo "$* $MUA_SPRITE_DISCOVERY $MUA_TAVILY_DISCOVERY" >> "$trace"
        exit "${core_status:-0}" ;;
    parliament)
        echo "$* $MUA_SPRITE_DISCOVERY ${MUA_TAVILY_DISCOVERY:-unset} ${MUA_BUFFER_DISCOVERY:-unset}" >> "$trace"
        if [ "${stall:-}" = yes ]; then exec sleep 8; fi
        exit "${parliament_status:-0}" ;;
    dispatch-communications)
        echo "$* $MUA_BUFFER_DISCOVERY ${MUA_SPRITE_DISCOVERY:-unset} ${MUA_TAVILY_DISCOVERY:-unset}" >> "$trace"
        exit 1 ;;
    *) exit 99 ;;
esac
EOF
chmod +x "$sandbox/timeout" "$sandbox/sprite-env" "$MUA_EXECUTABLE"

run() {
    : > "$trace"
    "$sandbox/Scripts/daily-cycle" model
}
core="find openrouter
find tavily
daily-cycle --openrouter model openrouter tavily"
unset PUBLIC_CONSULTATION_SCHEDULE MUA_BUFFER_CHANNEL_ID MUA_BUFFER_DISCOVERY
unset core_status parliament_status offline no_model stall
"$root/Scripts/select-topic" model --one-step
[ "$(cat "$trace")" = "find openrouter
select-topic --openrouter model --one-step openrouter" ]
run
[ "$(cat "$trace")" = "$core" ]

export MUA_BUFFER_CHANNEL_ID=test
run
[ "$(cat "$trace")" = "$core
find api.buffer.com
dispatch-communications --openrouter model api.buffer.com openrouter unset" ]
offline=yes run
[ "$(cat "$trace")" = "$core
find api.buffer.com" ]

unset offline
status=0
core_status=17 run || status=$?
[ "$status" -eq 17 ]
[ "$(tail -n 1 "$trace")" = "dispatch-communications --openrouter model api.buffer.com openrouter unset" ]

# The same launch works with a persistent schedule and without a Buffer channel.
parliament="$core
limit -k 5 240
parliament --openrouter model openrouter unset unset"
communications="find api.buffer.com
dispatch-communications --openrouter model api.buffer.com openrouter unset"
unset MUA_BUFFER_CHANNEL_ID core_status
printf 'sessions\nparis\n' > "$sandbox/runtime/consultation-schedule"
run
[ "$(cat "$trace")" = "$core" ]
printf '\n sessions \r\n' > "$sandbox/runtime/consultation-schedule"
run
[ "$(cat "$trace")" = "$parliament" ]
PUBLIC_CONSULTATION_SCHEDULE=paris run
[ "$(cat "$trace")" = "$core" ]

# An explicit session schedule takes precedence. Failures in either optional
# worker must leave the core exit status and subsequent dispatch intact.
echo paris > "$sandbox/runtime/consultation-schedule"
export PUBLIC_CONSULTATION_SCHEDULE=sessions MUA_BUFFER_CHANNEL_ID=test
parliament_status=1 run
[ "$(cat "$trace")" = "$parliament
$communications" ]
status=0
core_status=17 stall=yes run 2>"$sandbox/errors" || status=$?
grep -Fq 'Parliament did not complete (exit 124)' "$sandbox/errors"
[ "$status" -eq 17 ]
[ "$(cat "$trace")" = "$parliament
$communications" ]

unset core_status parliament_status stall
offline=yes run
[ "$(cat "$trace")" = "$parliament
find api.buffer.com" ]
unset offline
no_model=yes run
[ "$(cat "$trace")" = "find openrouter
find tavily
daily-cycle --openrouter model  tavily
find api.buffer.com
dispatch-communications --openrouter model api.buffer.com unset unset" ]
