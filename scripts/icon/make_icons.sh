#!/bin/zsh
# Renders AppIcon.svg into the Mac, iPhone/iPad and Watch app icon sets.
set -euo pipefail
cd "$(dirname "$0")"
ROOT=../..
TMP=$(mktemp -d)
qlmanage -t -s 1024 -o "$TMP" AppIcon.svg >/dev/null 2>&1
SRC="$TMP/AppIcon.svg.png"

# iPhone/iPad and Watch: full-bleed square, no transparency (the system applies the mask).
magick "$SRC" -background "#0B1B48" -alpha remove -alpha off "$ROOT/SpaceBridgeMobile/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
magick "$SRC" -background "#0B1B48" -alpha remove -alpha off "$ROOT/SpaceBridgeWatch/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"

# Mac: 824x824 rounded square on a 1024 transparent canvas, with a soft shadow (macOS icon grid).
magick -size 824x824 xc:none -fill white -draw "roundrectangle 0,0 823,823 185,185" "$TMP/mask.png"
magick "$SRC" -resize 824x824 "$TMP/mask.png" -compose DstIn -composite "$TMP/tile.png"
magick "$TMP/tile.png" \( +clone -background black -shadow 40x14+0+12 \) +swap -background none -layers merge +repage \
  -gravity center -background none -extent 1024x1024 "$TMP/mac1024.png"
MAC="$ROOT/SpaceBridge/Resources/Assets.xcassets/AppIcon.appiconset"
for s in 16 32 128 256 512; do
  magick "$TMP/mac1024.png" -resize ${s}x${s} "$MAC/icon_${s}x${s}.png"
  magick "$TMP/mac1024.png" -resize $((s*2))x$((s*2)) "$MAC/icon_${s}x${s}@2x.png"
done
rm -rf "$TMP"
echo "Icons written."
