#!/usr/bin/env bash
# Reproduce production assets from the owner-approved pixels; no image synthesis.
set -euo pipefail
nearpane_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$nearpane_root"
nearpane_assets="design/assets/brand-20261205"
nearpane_production="$nearpane_assets/production"
nearpane_reference="$nearpane_assets/brand-reference-approved.png"
mkdir -p "$nearpane_production" website/assets/brand

# Both crops preserve the approved curve, gradients and exact wordmark lettering.
# Remove only the near-white presentation background for placement on light surfaces.
convert "$nearpane_reference" -crop 414x327+147+252 +repage -alpha on -fuzz 1% -transparent '#FEFEFE' "$nearpane_production/nearpane-symbol.png"
convert "$nearpane_reference" -crop 736x112+720+348 +repage -alpha on -fuzz 1% -transparent '#FEFEFE' "$nearpane_production/nearpane-logo.png"
nearpane_symbol_data="$(base64 < "$nearpane_production/nearpane-symbol.png" | tr -d '\n')"
cat > "$nearpane_production/nearpane-app-icon.svg" <<SVG
<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="1024" height="1024" viewBox="0 0 1024 1024">
  <title>Nearpane approved blue app icon</title>
  <desc>Production container with an embedded crop of the approved raster symbol. This is not a newly drawn or recolored symbol.</desc>
  <defs><filter id="shadow" x="-25%" y="-25%" width="150%" height="160%" color-interpolation-filters="sRGB"><feGaussianBlur stdDeviation="18"/><feOffset dx="0" dy="17"/></filter></defs>
  <rect x="84" y="72" width="856" height="880" rx="215" fill="#233451" opacity=".17" filter="url(#shadow)"/>
  <rect x="84" y="72" width="856" height="880" rx="215" fill="#FFFFFF"/>
  <image x="180.8" y="250.4" width="662.4" height="523.2" xlink:href="data:image/png;base64,$nearpane_symbol_data"/>
</svg>
SVG

for nearpane_size in 16 32 64 128 256 512 1024; do
  inkscape "$nearpane_production/nearpane-app-icon.svg" --export-area-page --export-width="$nearpane_size" --export-background-opacity=0 --export-filename="$nearpane_production/nearpane-app-icon-$nearpane_size.png" --export-overwrite >/dev/null 2>&1
done

cp "$nearpane_production/nearpane-symbol.png" website/assets/brand/nearpane-symbol.png
cp "$nearpane_production/nearpane-logo.png" website/assets/brand/nearpane-logo.png
cp "$nearpane_production/nearpane-app-icon-512.png" website/assets/brand/nearpane-app-icon-512.png
cat > website/assets/favicon.svg <<SVG
<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="64" height="64" viewBox="0 0 414 414"><title>Nearpane</title><image x="0" y="43.5" width="414" height="327" xlink:href="data:image/png;base64,$nearpane_symbol_data"/></svg>
SVG
inkscape website/assets/favicon.svg --export-area-page --export-width=64 --export-background-opacity=0 --export-filename=website/assets/favicon.png --export-overwrite >/dev/null 2>&1
inkscape website/assets/favicon.svg --export-area-page --export-width=180 --export-background='#FFFFFF' --export-background-opacity=1 --export-filename=website/assets/apple-touch-icon.png --export-overwrite >/dev/null 2>&1
convert "$nearpane_reference" -resize 1200x630 -background '#FEFEFE' -gravity center -extent 1200x630 website/assets/brand/nearpane-social.png
python3 scripts/package-brand-icon.py
