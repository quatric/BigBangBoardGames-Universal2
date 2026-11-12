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
CC="clang -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -O2 -w"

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
	(cd $G && CC="$CC" CFLAGS="-O2 -w" ./configure --quiet --without-readline > /dev/null && make -s > /dev/null)
	cp $G/src/gnuchess $OUT/gnuchess
	echo "engine: $OUT/gnuchess"
fi
