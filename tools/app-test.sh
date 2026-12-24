#!/usr/bin/env bash
# The Mac app's parts with logic: app/room.sh against a stub uv (what is left running once the app is gone), and, where
# there is a Swift compiler, the app's own checks.   usage: tools/app-test.sh (pre-push runs it)
set -u
SB=$(mktemp -d) SRC=$(cd "$(dirname "$0")/.." && pwd); trap 'rm -rf "$SB"' EXIT; cd "$SB"; mkdir bin
fails=0; ok() { if eval "$1"; then echo "PASS $2"; else echo "FAIL $2"; fails=1; fi; }
up() { kill -0 "$(cat "$1")" 2>/dev/null; }
soon() { for _ in $(seq 60); do eval "$1" && return 0; sleep 0.1; done; return 1; }  # within 6 s
# the stub room: like the real one it starts a speech process in a session of its own, which outlives a plain kill of the room
cat > bin/uv <<EOF
#!/bin/sh
case "\$*" in *__version__*) sleep 0.3; echo 9.9.9; exit ;; esac
echo "\$*" > $SB/args
[ -f $SB/broken ] && { echo "no figures/ or tables/ here" >&2; exit 3; }
python3 -c 'import subprocess; subprocess.Popen(["sh", "-c", "echo \$\$ > $SB/voice; sleep 60 & echo \$! > $SB/models; wait"], start_new_session=True)'  # an orphan already: not ours to find
python3 - <<'PY' &
import subprocess, os
open("$SB/room", "w").write(str(os.getpid()))
subprocess.Popen(["sh", "-c", "echo \$\$ > $SB/voice2; sleep 60 & echo \$! > $SB/models2; wait"], start_new_session=True).wait()
PY
wait
EOF
chmod +x bin/uv; mkfifo in
run() { HOME=$SB PATH=$SB/bin:$PATH sh "$SRC/app/room.sh" "$SB/engine" "$SB/my project" 8766 "$@"; }
run < in > out 2>&1 & w=$!; exec 9> in
ok 'soon "[ -s models2 ] && [ -s models ]"' "room: it starts"
ok 'grep -q "engine/room/dashboard.py --project $SB/my project --port 8766 --claude" args' "room: the project, the port and the Claude panel"
ok 'grep -q -- "--with claude-agent-sdk python" args && soon "grep -qx 9.9.9 .cache/ceteris/sdk"' "room: the first start takes the newest SDK and notes which one it was"
exec 9>&-  # the app quits, or is killed: its end of the pipe closes
ok 'soon "! up room && ! up voice2 && ! up models2"' "quit: the room, its speech process and that one's child end"
ok 'up models' "quit: a speech process some other room started is left alone"
ok 'soon "! kill -0 $w 2>/dev/null"' "quit: the script itself ends"
kill "$(cat models)" 2>/dev/null
run < <(sleep 1) > out 2>&1
ok 'grep -q -- "--with claude-agent-sdk==9.9.9 python" args' "room: later starts take that one, already here, and never wait for a download"
touch broken; run < <(sleep 3) > out 2>&1; rc=$?
ok '[ $rc -eq 3 ] && grep -q "no figures" out' "a room that does not start: its exit code and its message come through at once"
# app/install.sh with every command that builds, asks or changes something stubbed (rm and ditto too): what it does to an open app
mkdir inst; for c in swift swiftc iconutil security codesign ditto rm defaults open sleep; do printf '#!/bin/sh\necho "%s $*" >> %s/did\n' $c "$SB" > inst/$c; done
printf '#!/bin/sh\n[ -f %s/open ]\n' "$SB" > inst/pgrep
printf '#!/bin/sh\necho "osascript $*" >> %s/did\n[ -f %s/busy ] && exit 1\nrm=/bin/rm; $rm -f %s/open\n' "$SB" "$SB" "$SB" > inst/osascript; chmod +x inst/*
inst() { : > did; TMPDIR=$SB PATH=$SB/inst:$PATH sh "$SRC/app/install.sh" > said 2>&1; }
touch open; inst; rc=$?
ok '[ $rc -eq 0 ] && [ "$(grep -oE "^(osascript|rm -rf /App|ditto|open -g)" did | tr "\n" ,)" = "osascript,rm -rf /App,ditto,open -g," ]' "install: an open app is asked to quit, replaced, and opened again behind"
inst; rc=$?
ok '[ $rc -eq 0 ] && grep -q "^ditto" did && ! grep -qE "^(osascript|open)" did' "install: a closed app is replaced and stays closed"
touch open busy; inst; rc=$?
ok '[ $rc -ne 0 ] && ! grep -qE "^(rm -rf /App|ditto|open|defaults)" did && grep -q "in use" said' "install: a refused quit changes nothing, and says so"
if command -v node > /dev/null; then ok '(cd "$SRC" && node tools/app-test.mjs)' "page: what the app asks before closing, and the blocked microphone"; fi
if command -v swiftc > /dev/null; then
  ok 'swiftc -swift-version 6 -parse-as-library -o ceteris "$SRC/app/Ceteris.swift" && ./ceteris --selftest' "app: it compiles and its own checks pass"
fi
exit $fails
