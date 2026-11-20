#!/bin/sh
# Builds Big Bang Chess's two chess engines for arm64 and x86_64 from their
# source: the game ships them as PowerPC programs (Resources/dreamer and
# Resources/gnuchess, run through pipes with the xboard protocol), which no
# Mac runs anymore.
#   dreamer:  the engine of DreamChess 0.1.0 (GPL), the game's default
#   gnuchess: GNU Chess 5.07 (GPL), "Use GNUChess" in the preferences
# The sources are fetched into build/src the first time. Output: build/engines.
set -e
cd "$(dirname "$0")/.."
SRC=build/src
OUT=build/engines
mkdir -p $SRC $OUT
CC="clang -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -O2 -w -std=gnu89 -Wno-implicit-function-declaration -Wno-int-conversion -Wno-incompatible-pointer-types"

# ---- Dreamer (DreamChess 0.1.0)
if [ ! -x $OUT/dreamer ]; then
	[ -d $SRC/dreamchess ] || git clone -q https://github.com/dreamchess/dreamchess.git $SRC/dreamchess
	git -C $SRC/dreamchess checkout -q 0.1.0
	D=$SRC/dreamchess/src
	B=build/dreamer
	mkdir -p $B
	: > $B/config.h
	# its move tables come from a generator run on the build machine
	clang -w -o $B/genchessmoves $D/dreamer/gen_chess_moves.c
	(cd $B && ./genchessmoves)
	$CC -DHAVE_CONFIG_H -DCOMM_PIPE_UNIX -I$B -I$D/include -I$D/dreamer -I$D/libs -o $OUT/dreamer \
		$D/dreamer/main.c $D/dreamer/dreamer.c $D/dreamer/e_comm_unix.c $D/dreamer/commands.c $D/dreamer/board.c \
		$D/dreamer/hashing.c $D/dreamer/move.c $D/dreamer/search.c $D/dreamer/repetition.c \
		$D/dreamer/transposition.c $D/dreamer/eval.c $D/dreamer/history.c $D/dreamer/e_comm.c \
		$B/move_data.c $D/libs/pipe_unix.c $D/libs/msgbuf.c
	echo "engine: $OUT/dreamer"
fi

# ---- GNU Chess 5.07
if [ ! -x $OUT/gnuchess ]; then
	[ -f $SRC/gnuchess-5.07.tar.gz ] || curl -sfL -o $SRC/gnuchess-5.07.tar.gz https://ftp.gnu.org/gnu/chess/gnuchess-5.07.tar.gz
	rm -rf build/gnuchess-5.07
	tar -xzf $SRC/gnuchess-5.07.tar.gz -C build
	G=build/gnuchess-5.07
	FL="-O2 -w -fcommon -std=gnu89 -Wno-implicit-function-declaration -Wno-int-conversion -Wno-incompatible-pointer-types"
	# config.sub of 2003 does not know this macOS and configure's preprocessor
	# check rejects a two-architecture CC: build each architecture, then lipo
	for A in arm64 x86_64; do
		rm -rf build/gnuchess-5.07; tar -xzf $SRC/gnuchess-5.07.tar.gz -C build
		# its input routine pointer "getline" clashes with the C library's
		sed -i '' 's/[[:<:]]getline[[:>:]]/gc_getline/g' $G/src/*.c $G/src/*.h
		# and a static redeclaration of the extern input_thread
		sed -i '' 's/^static pthread_t input_thread;/pthread_t input_thread;/' $G/src/input.c
		(cd $G && CC="clang -arch $A -mmacosx-version-min=11.0" CFLAGS="$FL" ./configure --quiet --build=x86_64-apple-darwin --without-readline > /dev/null && make -s > /dev/null)
		cp $G/src/gnuchess $OUT/gnuchess.$A
	done
	lipo -create $OUT/gnuchess.arm64 $OUT/gnuchess.x86_64 -output $OUT/gnuchess; rm $OUT/gnuchess.arm64 $OUT/gnuchess.x86_64
	echo "engine: $OUT/gnuchess"
fi
