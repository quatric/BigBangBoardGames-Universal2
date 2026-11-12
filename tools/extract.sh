#!/bin/sh
# Copies the seven games from the Big Bang Board Games 2.5.8 disk image
# (BigBangBoardGames_2.5.8.dmg) into game/. Nothing of the original is committed.
# usage: tools/extract.sh <BigBangBoardGames_2.5.8.dmg>
set -e
cd "$(dirname "$0")/.."
[ -n "$1" ] || { echo "usage: $0 <disk image>" >&2; exit 1; }
MNT=$(mktemp -d build.mnt.XXXXXX)
hdiutil attach -readonly -nobrowse -noverify -noautofsck -mountpoint "$MNT" "$1" >/dev/null
rm -rf game && mkdir -p game
ditto "$MNT/Big Bang Board Games" "game/Big Bang Board Games"
hdiutil detach "$MNT" >/dev/null
rmdir "$MNT"
ls game/"Big Bang Board Games"
