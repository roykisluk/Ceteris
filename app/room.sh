#!/bin/sh
# One project's room for the Mac app:   room.sh ENGINE PROJECT PORT
# Runs until the room ends or stdin closes. The app holds the other end of stdin, so quitting it, or its crash, ends the
# room and all it started: Claude, and the speech process, which has a session of its own and outlives a plain kill.
# The Claude SDK has a new release most days, a 145 MB download: a start takes the last one that worked, and the newest is
# fetched meanwhile for the next start (that download may end a little after the app does).
sdk=$HOME/.cache/ceteris/sdk
had=$(cat "$sdk" 2> /dev/null)
exec 3<&0
uv run --quiet --with "claude-agent-sdk${had:+==$had}" python "$1/room/dashboard.py" --project "$2" --port "$3" --claude < /dev/null 3<&- &
room=$!
{
  mkdir -p -m 700 "${sdk%/*}"
  new=$(uv run --quiet --with claude-agent-sdk python -c 'import claude_agent_sdk as c; print(c.__version__)') && [ -n "$new" ] && echo "$new" > "$sdk"
} < /dev/null > /dev/null 2>&1 3<&- &
tree() { for c in $(pgrep -P "$1"); do tree "$c"; done; echo "$1"; }
{
  cat <&3 > /dev/null
  all=$(tree $room)
  kill $all
  sleep 3
  kill -9 $all  # what did not listen
} > /dev/null 2>&1 &
watch=$!
exec 3<&-
wait $room
code=$?
[ $code -lt 128 ] && kill $watch  # it ended by itself: nothing left to watch
exit $code
