#!/bin/sh
# Renders the pointer theme (board HCursor) from the SVGs in <src> into <out>/cursors, with
# the given fill, outline and accent colours (#RRGGBB) and shadow opacity (0 to 1).
# Needs rsvg-convert and xcursorgen.
#   cursors.sh cursors/ ~/.local/share/icons/poco '#1E1F23' '#F6F5F1' '#AEB9CF' 0.25
set -eu
[ $# -eq 6 ] || { echo "usage: cursors.sh <src> <out> <fill> <outline> <accent> <shadow>" >&2; exit 2; }
src=$1 out=$2 fill=$3 line=$4 accent=$5 shadow=$6
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/cursors"

# name, hotspot x and y on the 32-unit grid (the board's table)
while read -r name hx hy; do
    # The busy ring turns once in 1.1 s: 12 frames, 92 ms each.
    frames=1 delay=
    if grep -q @spin@ "$src/$name.svg"; then frames=12 delay=92; fi
    f=0
    while [ "$f" -lt "$frames" ]; do
        sed -e "s/@fill@/$fill/g" -e "s/@line@/$line/g" -e "s/@accent@/$accent/g" \
            -e "s/@shadow@/$shadow/g" -e "s/@spin@/$((f * 30))/g" "$src/$name.svg" > "$tmp/$name-$f.svg"
        f=$((f + 1))
    done
    for size in 24 32 48 64 96; do
        f=0
        while [ "$f" -lt "$frames" ]; do
            rsvg-convert -w "$size" -h "$size" "$tmp/$name-$f.svg" -o "$tmp/$name-$f-$size.png"
            awk -v s="$size" -v x="$hx" -v y="$hy" -v p="$tmp/$name-$f-$size.png" -v d="$delay" \
                'BEGIN { printf "%d %d %d %s %s\n", s, int(x * s / 32 + 0.5), int(y * s / 32 + 0.5), p, d }' >> "$tmp/$name.cfg"
            f=$((f + 1))
        done
    done
    xcursorgen "$tmp/$name.cfg" "$tmp/cursors/$name"
done <<EOF
default 6 4
pointer 13.4 4
text 16 16
vertical-text 16 16
wait 16 16
progress 6 4
crosshair 16 16
move 16 16
grab 16 14
grabbing 16 14
not-allowed 6 4
help 6 4
context-menu 6 4
alias 6 4
copy 6 4
ew-resize 16 16
ns-resize 16 16
nwse-resize 16 16
nesw-resize 16 16
col-resize 16 16
row-resize 16 16
zoom-in 13.5 13.5
zoom-out 13.5 13.5
cell 16 16
EOF

# X11-era names that older apps still ask for.
while read -r name aliases; do
    for a in $aliases; do ln -s "$name" "$tmp/cursors/$a"; done
done <<EOF
default left_ptr arrow top_left_arrow
pointer hand2 hand1 pointing_hand
text xterm ibeam
wait watch
progress left_ptr_watch half-busy
crosshair cross tcross
move fleur size_all all-scroll dnd-move
grab openhand
grabbing closedhand
not-allowed crossed_circle forbidden no-drop dnd-no-drop circle
help question_arrow whats_this left_ptr_help
alias dnd-link link
copy dnd-copy
ew-resize sb_h_double_arrow h_double_arrow e-resize w-resize left_side right_side size_hor
ns-resize sb_v_double_arrow v_double_arrow n-resize s-resize top_side bottom_side size_ver
nwse-resize nw-resize se-resize top_left_corner bottom_right_corner size_fdiag bd_double_arrow
nesw-resize ne-resize sw-resize top_right_corner bottom_left_corner size_bdiag fd_double_arrow
col-resize split_h
row-resize split_v
zoom-in zoom_in
zoom-out zoom_out
cell plus
EOF

printf '[Icon Theme]\nName=poco\nComment=poco pointer\n' > "$tmp/index.theme"
mkdir -p "$out"
rm -rf "$out/cursors"
mv "$tmp/cursors" "$tmp/index.theme" "$out/"
