#!/bin/zsh
# Renders the README images (English and Spanish) with sample data and builds the demo GIF.
# Usage: ./scripts/docs-images.sh   (needs xcodegen and ffmpeg)
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate >/dev/null
xcodebuild -project Isla.xcodeproj -scheme Isla -configuration Debug -derivedDataPath build/dd-docs build | grep -E "error:|BUILD" || true
app=build/dd-docs/Build/Products/Debug/Isla.app/Contents/MacOS/Isla
out=build/snapshots

gif() { # frames folder, output
  ffmpeg -loglevel error -y -framerate 12 -i "$1/%04d.png" \
    -vf "crop=1720:470:0:0,scale=1032:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" \
    -loop 0 "$2"
}

for lang in en es; do
  rm -rf "$out/$lang"
  "$app" --snapshot "$out/$lang" -AppleLanguages "($lang)"
  dest=docs/images; [[ $lang == es ]] && dest=docs/images/es
  mkdir -p "$dest"
  cp "$out/$lang/5-abierto.png" "$dest/open.png"
  cp "$out/$lang/4b-aviso-permiso.png" "$dest/needs-you.png"
  cp "$out/$lang/4-aviso.png" "$dest/finished.png"
  cp "$out/$lang/11-musica-grande.png" "$dest/lyrics.png"
  cp "$out/$lang/crew.png" "$dest/mascots.png"
  cp "$out/$lang/13b-aprobacion-comando.png" "$dest/approve.png"
  cp "$out/$lang/13d-aprobacion-pregunta.png" "$dest/question.png"
  gif "$out/$lang/demo-frames" "$dest/demo.gif"
done
sips -s format jpeg -s formatOptions 85 "$out/en/social.png" --out docs/images/social.jpg >/dev/null
ls -la docs/images docs/images/es
