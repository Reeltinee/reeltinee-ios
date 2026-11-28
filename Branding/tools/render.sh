#!/bin/sh
# Render every SVG under assets/ and mockups/ to PNG next to it (needs rsvg-convert).
cd "$(dirname "$0")/.." || exit 1
find assets mockups -name '*.svg' | while read -r f; do
  rsvg-convert "$f" -o "${f%.svg}.png"
done
# tvOS exports per layer
for t in mid-century sunset; do
  for l in back middle front; do
    for s in 400x240 800x480 1280x768; do
      rsvg-convert -w "${s%x*}" -h "${s#*x}" "assets/tvos/$t/$l.svg" -o "assets/tvos/$t/$l-$s.png"
    done
  done
done
