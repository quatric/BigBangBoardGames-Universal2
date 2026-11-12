#!/bin/sh
# Runs a translated app under lldb with the test driver doing the steps given
# (as xlate/drive.sh does), until it stops; prints the backtrace. The app's
# output goes to build/lldb-out.log.
# usage: [APP=build/X.app] tools/lldb.sh <seconds> 'wait 8; shot build/a.png'
cd "$(dirname "$0")/.."
APP=${APP:-"build/Big Bang Chess.app"}
EXE="$APP/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$APP/Contents/Info.plist")"
timeout ${1:-60} lldb -b -o "settings set target.env-vars XL_VERBOSE=${XL_VERBOSE:-0} WB_DRIVE='${2:-wait 30}' DYLD_INSERT_LIBRARIES=$PWD/build/driver.dylib" \
	${BREAK:+-o "breakpoint set ${BREAKLIB:+-s $BREAKLIB} -n $BREAK"} -o "process launch -o build/lldb-out.log -e build/lldb-out.log -- -ApplePersistenceIgnoreState YES" \
	-o "bt 30" -o "po $arg1" -k "bt 30" -k "kill" "$EXE" 2>&1 | grep -E "frame #|stop reason|exited with" | cut -c1-200 | head -40
for p in $(pgrep -x "$(basename "$EXE")"); do kill -9 $p; done
