#!/bin/bash
# make-theme.sh: makes the pointer theme of winlike.
#
# In Breeze, the pointer of a drag has a green plus or is a closed hand. In this
# theme it is the usual arrow. All other pointers come from Breeze, also the sign
# for a drop that is not possible.
#
# The theme has no pictures. Each name is a link to a pointer of Breeze (Debian
# package breeze-cursor-theme).
#
# Where: setup.sh and the package build start it. A second run changes nothing.
# Usage: bash make-theme.sh DIR
set -euo pipefail
OUT="${1:?usage: make-theme.sh DIR}"
BREEZE=/usr/share/icons/breeze_cursors
CHANGES=0

# KWin and Wayland programs use copy, move and alias. X11 programs use the
# others. A long number is the X11 name of a picture for the same drag.
ARROW=(
    copy dnd-copy 1081e37283d90000800003c07f3ef6bf 6407b0e94181790501fd1e167b474872 b66166c04f8c3109214a4fbd64a50fc8
    move dnd-move 4498f0e0c1937ffe01fd06f973665830 9081237383d90e509aa00f00170e968f
    alias link dnd-link 3085a0e285430894940527032f8b26df 640fb0e74195791501fd1ed57b41487f a2a266d0498c3104214a47bd64ab0fc8
    dnd-none
)
# The hand that moves a page or a map in a program. In Breeze it is a link to
# dnd-move, and KWin would follow that name to our arrow.
HAND=(grabbing closedhand fcf21c00b30f7e3f83fe0dfd12e71cff)

# link TARGET NAME...: X11 programs read cursors/, and KWin reads cursors_scalable/.
link() {
    local target="$1" kind name
    shift
    for kind in cursors cursors_scalable; do
        mkdir -p "$OUT/$kind"
        for name in "$@"; do
            [ "$(readlink "$OUT/$kind/$name")" != "$BREEZE/$kind/$target" ] || continue
            ln -sfn "$BREEZE/$kind/$target" "$OUT/$kind/$name"
            CHANGES=$((CHANGES + 1))
        done
    done
}
link default "${ARROW[@]}"
link dnd-move "${HAND[@]}"

index='[Icon Theme]
Name=winlike
Comment=Breeze, with the usual arrow for a drag
Inherits=breeze_cursors'
if [ "$(cat "$OUT/index.theme" 2> /dev/null)" != "$index" ]; then
    echo "$index" > "$OUT/index.theme"
    CHANGES=$((CHANGES + 1))
fi
[ "$CHANGES" -eq 0 ] || echo "pointer theme: $CHANGES files changed in $OUT"
