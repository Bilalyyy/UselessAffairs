#!/bin/sh
set -eu

# Exercise the production launcher without starting the ministry or contacting a Sprite.
root=$(cd "$(dirname "$0")/../.." && pwd)
sandbox=$(mktemp -d)
trap 'rm -rf "$sandbox"' EXIT
export PATH="$sandbox:$PATH" MUA_EXECUTABLE="$sandbox/ministry" trace="$sandbox/trace"

cat > "$sandbox/sprite-env" <<'EOF'
#!/bin/sh
echo "find $3" >> "$trace"
if [ "$3" = api.buffer.com ] && [ "${offline:-}" = yes ]; then exit 1; fi
echo "$3"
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
    dispatch-communications)
        echo "$* $MUA_BUFFER_DISCOVERY ${MUA_SPRITE_DISCOVERY:-unset} ${MUA_TAVILY_DISCOVERY:-unset}" >> "$trace"
        exit 1 ;;
    *) exit 99 ;;
esac
EOF
chmod +x "$sandbox/sprite-env" "$MUA_EXECUTABLE"

run() {
    : > "$trace"
    "$root/Scripts/daily-cycle" model
}
core="find openrouter
find tavily
daily-cycle --openrouter model openrouter tavily"
unset MUA_BUFFER_CHANNEL_ID core_status offline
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
