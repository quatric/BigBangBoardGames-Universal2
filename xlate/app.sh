#!/bin/sh
# Translate one Big Bang game into "build/<name>.app": its executable and the
# private frameworks it links (GameSmith, Inspire, OpenPlay, FreeRegLibMachO),
# all i386, lifted to C and compiled for arm64 and x86_64.
# Usage: xlate/app.sh <chess|checkers|backgammon|reversi|mancala|fourinarow|tictactoe> [lift]
#   lift: thin the i386 slices and run the lifter again
# LIFT_ONLY=1 stops after lifting. The runtime objects are shared by every
# game (build/rt/<arch>).
set -e
cd "$(dirname "$0")/.."
PY=${PY:-$([ -x .venv/bin/python ] && echo .venv/bin/python || echo python3)}   # needs capstone (requirements.txt)
ARCHS=${ARCHS:-"arm64 x86_64"}
. xlate/arch.sh
ID=$1
case "$ID" in
chess) NAME="Big Bang Chess" ;;
checkers) NAME="Big Bang Checkers" ;;
backgammon) NAME="Big Bang Backgammon" ;;
reversi) NAME="Big Bang Reversi" ;;
mancala) NAME="Big Bang Mancala" ;;
fourinarow) NAME="Big Bang 4-In-A-Row" ;;
tictactoe) NAME="Big Bang Tic-Tac-Toe" ;;
*) echo "usage: $0 chess|checkers|backgammon|reversi|mancala|fourinarow|tictactoe [lift]" >&2; exit 1 ;;
esac
SRC="game/Big Bang Board Games/$NAME.app"
EXE=$(plutil -extract CFBundleExecutable raw "$SRC/Contents/Info.plist")
AN=analysis/$ID
OUT=build/$ID

# the images: the executable (id "exe") and every private framework (id: its
# name, lower case)
images() {
	echo "exe|$SRC/Contents/MacOS/$EXE|"
	for f in "$SRC"/Contents/Frameworks/*.framework; do
		[ -d "$f" ] || continue
		n=$(basename "$f" .framework)
		echo "$(echo $n | tr A-Z a-z)|$f/Versions/A/$n|"
	done
	# bundles the frameworks load with CFBundle (OpenPlay's network modules):
	# their path in the app is their install name (xlate/rt/cfbundle.m)
	for f in "$SRC"/Contents/Frameworks/*.framework/Versions/A/Resources/modules/*.bundle; do
		[ -d "$f" ] || continue
		n=$(plutil -extract CFBundleExecutable raw "$f/Contents/Info.plist")
		echo "$(echo $n | tr A-Z a-z | tr -cd a-z0-9)|$f/Contents/MacOS/$n|@executable_path/../${f#$SRC/Contents/}/Contents/MacOS/$n"
	done
}

if [ "$2" = lift ] || [ ! -d $OUT/x ]; then
	rm -rf $AN $OUT/x
	mkdir -p $AN $OUT/x
	images | while IFS='|' read id bin inst; do
		lipo -thin i386 "$bin" -output $AN/$id-i386 2>/dev/null || cp "$bin" $AN/$id-i386
	done
	images | while IFS='|' read id bin inst; do
		echo "lift $id"
		XL_INSTALL_NAME="$inst" $PY -I xlate/lift32.py $AN/$id-i386 $id $OUT/x/$id $AN/*-i386
	done
fi
[ -n "$LIFT_ONLY" ] && exit 0

for ARCH in $ARCHS; do
	CC="clang -arch $ARCH -mmacosx-version-min=11.0"
	compile_lifted $OUT/x xlate/rt xlate/rt/xlcode.h xlate/rt/xl.h
	for d in $OUT/x/*; do
		[ -f $d/blob.S.$ARCH.o ] && [ $d/blob.S.$ARCH.o -nt $d/image.bin ] || $CC -c $d/blob.S -o $d/blob.S.$ARCH.o
	done
	compile_rt xlate/rt build/rt/$ARCH
	XL_ARC_FILES="ae.m nav.m movie.m" compile_rt xlate/mac build/mac/$ARCH -Ixlate/rt
	$CC -o "$OUT/$EXE.$ARCH" build/rt/$ARCH/*.o build/mac/$ARCH/*.o $OUT/x/*/*.$ARCH.o -lffi $XL_LIBS -Wl,-w
done
merge "$OUT/$EXE"

# the bundle: the original's resources around the translated executable
APP="build/$NAME.app"
mkdir -p "$APP"
rsync -a --exclude "/Contents/MacOS/$EXE" "$SRC/" "$APP/"
plutil -replace NSRequiresAquaSystemAppearance -bool YES "$APP/Contents/Info.plist"
plutil -remove LSArchitecturePriority "$APP/Contents/Info.plist" 2>/dev/null || true
plutil -remove LSRequiresNativeExecution "$APP/Contents/Info.plist" 2>/dev/null || true
rm -f "$APP/Contents/MacOS/$EXE"
cp "$OUT/$EXE" "$APP/Contents/MacOS/$EXE"
sh xlate/movies.sh "$APP"
# Chess's PowerPC engines, replaced by native builds (xlate/engines.sh)
for e in dreamer gnuchess; do
	if [ -f "$APP/Contents/Resources/$e" ]; then
		if [ -x build/engines/$e ]; then
			cp build/engines/$e "$APP/Contents/Resources/$e"
		else
			echo "warning: build/engines/$e is missing (run xlate/engines.sh): the game has no chess engine" >&2
		fi
	fi
done
# the original 32-bit frameworks, translated above, become empty Universal 2 stubs
sh xlate/stub_i386.sh "$APP" > /dev/null
echo "$APP"
