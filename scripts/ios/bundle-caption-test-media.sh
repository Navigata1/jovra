#!/bin/sh
# Two tiny synthetic originals for the actual iOS test bundle. The application ships neither.
set -eu
PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
export PATH
dest="${TARGET_BUILD_DIR:?}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:?}"
mkdir -p "$dest"
for kind in cfr vfr; do
    filter=null
    if [ "$kind" = vfr ]; then
        # Drop alternating source frames only in the second half, preserving their timestamps.
        filter="select='lt(n,30)+not(mod(n,2))'"
    fi
    printf '1\n00:00:00,000 --> 00:00:02,000\nSynthetic caption\n' |
        ffmpeg -hide_banner -loglevel error -y -f lavfi -i 'color=c=blue:size=640x360:rate=30:duration=2' \
            -f srt -i pipe:0 -map 0:v -map 1:s -vf "$filter" -fps_mode passthrough \
            -c:v libx264 -threads 1 -pix_fmt yuv420p -c:s mov_text -metadata:s:s:0 language=eng \
            -disposition:s:0 default -movflags +faststart "$dest/replay-caption-$kind.mp4"
done
