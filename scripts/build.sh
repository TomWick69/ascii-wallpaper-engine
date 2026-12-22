#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
force=false
if [[ ${1:-} == --force ]]; then
    force=true
elif (( $# > 0 )); then
    echo "Usage: $0 [--force]" >&2
    exit 2
fi
qsb=${QSB:-$(command -v qsb6 || command -v qsb || echo /usr/lib/qt6/bin/qsb)}
if ! command -v "$qsb" >/dev/null; then
    echo "Install qt6-shadertools or set QSB to the Qt 6 qsb executable." >&2
    exit 1
fi
qsb_flags=(--qt6)
if command -v spirv-opt >/dev/null; then
    qsb_flags+=(-O)
fi
for atlas in contents/assets/{classic,dense,blocks,directional}.png; do
    if [[ ! -s "$atlas" ]]; then
        python3 tools/generate_atlas.py
        break
    fi
done
[[ -s contents/assets/dusk.png ]] || python3 tools/generate_landscape.py
for shader in contents/ui/shaders/*.frag; do
    out="$shader.qsb"
    # transition_*.frag share transition.glsl
    common="${shader%%_*}.glsl"
    if [[ $force == false && -s "$out" && "$out" -nt "$shader" && ! "$common" -nt "$out" ]]; then
        continue
    fi
    "$qsb" "${qsb_flags[@]}" -o "$out" "$shader"
    echo "Compiled $out"
done
