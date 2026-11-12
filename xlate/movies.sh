#!/bin/sh
# Re-encodes the movies of a built bundle whose video codec AVFoundation no
# longer decodes, with the same frame times, so the Movie Toolbox shims can
# play and seek them: Sorenson Video, Cinepak, Apple Video and Graphics as
# all-intra H.264, PNG (sprites with alpha) as ProRes 4444. Needs ffmpeg. A converted movie is kept in build/movies (by checksum).
# usage: xlate/movies.sh <bundle>
set -e
cd "$(dirname "$0")/.."
command -v ffprobe > /dev/null || { echo "movies.sh: ffmpeg is not installed; old movies stay as they are" >&2; exit 0; }
mkdir -p build/movies
find "$1" -name '*.mov' | while read f; do
	codec=$(ffprobe -v error -select_streams v:0 -show_entries stream=codec_name -of csv=p=0 "$f" 2>/dev/null)
	case "$codec" in
	svq1|svq3|cinepak|rpza|smc|8bps) enc="-c:v libx264 -preset slow -crf 16 -g 1 -pix_fmt yuv420p"; to=h264 ;;
	png) enc="-c:v prores_ks -profile:v 4444 -pix_fmt yuva444p10le -alpha_bits 16"; to=prores4444 ;;
	*) continue ;;
	esac
	sum=$(shasum "$f" | cut -c1-16)
	out=build/movies/$sum.mov
	if [ ! -f "$out" ]; then
		ffmpeg -v error -y -i "$f" -map 0 $enc \
			-c:a copy -fps_mode passthrough -movflags +faststart "$out.tmp.mov"
		mv "$out.tmp.mov" "$out"
	fi
	cp "$out" "$f"
	echo "movie $(basename "$f"): $codec -> $to"
done
