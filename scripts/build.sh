#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
qsb=${QSB:-$(command -v qsb6 || command -v qsb || echo /usr/lib/qt6/bin/qsb)}
if ! command -v "$qsb" >/dev/null; then
    echo "Install qt6-shadertools or set QSB to the Qt 6 qsb executable." >&2
    exit 1
fi
for atlas in contents/assets/{classic,dense,blocks,directional}.png; do
    if [[ ! -s "$atlas" ]]; then
        python3 tools/generate_atlas.py
        break
    fi
done
[[ -s contents/assets/dusk.png ]] || python3 tools/generate_landscape.py
for shader in contents/ui/shaders/*.frag; do
    "$qsb" --qt6 -o "$shader.qsb" "$shader"
    echo "Compiled $shader.qsb"
done
