#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
id=com.ritvik.asciiwallpaper
target="$HOME/.local/share/plasma/wallpapers/$id"
if (( $# > 1 )) || [[ $# == 1 && ${1:-} != --reload ]]; then
    echo "Usage: $0 [--reload]" >&2
    exit 2
fi
./scripts/build.sh
if [[ -L "$target" ]]; then
    echo "Existing symlink at $target. Remove the link before a copy install." >&2
    exit 1
fi
# System Settings can load new controls while the running wallpaper still
# only accepts the settings that were present when Plasma started.
upgrading=false
if [[ -f "$target/metadata.json" ]]; then
    upgrading=true
fi
mkdir -p "$target"
cp -R metadata.json contents "$target/"
printf 'Installed %s\n' "$target"
if [[ ${1:-} == --reload ]]; then
    systemctl --user restart plasma-plasmashell.service
    echo "Plasma reloaded. Reopen the wallpaper settings."
elif [[ $upgrading == true ]]; then
    echo "Close System Settings and reload Plasma before editing the updated wallpaper."
    echo "Otherwise new settings can reset on Apply."
    echo "  systemctl --user restart plasma-plasmashell.service"
fi
cat <<'HELP'
Right-click the desktop → Desktop and Wallpaper → Wallpaper type → ASCII Wallpaper → Apply.
Select it on screen 0 from a running Plasma session:
  gdbus call --session --dest org.kde.plasmashell --object-path /PlasmaShell --method org.kde.PlasmaShell.setWallpaper com.ritvik.asciiwallpaper '{}' 0
Test without changing your wallpaper:
  ./scripts/preview.sh
HELP
