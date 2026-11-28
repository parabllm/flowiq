#!/bin/bash
# Copies the bundle built by scripts/bundle.sh into ~/Applications.
# Usage: scripts/install.sh dev|prod
# Starts nothing, quits nothing, registers nothing. Aborts while the app runs (quit it from its menu first)
# and when no bundle has been built. FLOWIQ_BUILD_DIR=<folder> reads the bundle from there instead of build/,
# FLOWIQ_INSTALL_DIR=<folder> writes there instead of ~/Applications. Further copies of the app are only reported,
# never deleted (FLOWIQ_OTHER_DIRS=<a:b> names the folders looked at, by default /Applications and ~/Applications).
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
case "${1:-}" in
  dev) name="FlowIQ Dev" ;;
  prod) name="FlowIQ" ;;
  *) echo "Aufruf: scripts/install.sh dev|prod" >&2; exit 64 ;;
esac
die() { echo "install: $*" >&2; exit 1; }
source_app="${FLOWIQ_BUILD_DIR:-build}/$name.app"
target_dir="${FLOWIQ_INSTALL_DIR:-$HOME/Applications}"
target="$target_dir/$name.app"

[ -d "$source_app" ] || die "$source_app fehlt: erst scripts/bundle.sh $1"
codesign --verify --strict "$source_app" || die "Signatur von $source_app ist ungültig: neu bauen"
running=$(pgrep -f "/$name.app/Contents/MacOS/FlowIQ" | head -n 1 || true)
# Which copy runs is said with its path: a start from build/ looks the same in the process list otherwise.
[ -z "$running" ] || die "$name läuft noch (PID $running, $(ps -o command= -p "$running" 2>/dev/null \
  || echo "Pfad unbekannt")): erst über das Menü beenden, dann installieren"

# Copy next to the target first, then swap, so a failed copy never leaves half an app behind.
mkdir -p "$target_dir"
fresh="$target_dir/.$name.app.neu"
[ ! -e "$fresh" ] || echo "Rest eines abgebrochenen Installierens entfernt: $fresh"
rm -rf "$fresh"
ditto "$source_app" "$fresh" || { rm -rf "$fresh"; die "Kopieren gescheitert"; }
rm -rf "$target"
mv "$fresh" "$target"
codesign --verify --strict "$target" || die "Signatur der Kopie ist ungültig"

echo "Installiert: $target"
echo "Nichts gestartet. Start per Doppelklick im Finder oder mit: open \"$target\""
echo "Nicht ${FLOWIQ_BUILD_DIR:-build}/$name.app starten, nur die installierte Kopie."
# A second copy gets its own entries in privacy settings and login items: reported, the owner deletes one.
IFS=: read -r -a others <<< "${FLOWIQ_OTHER_DIRS:-/Applications:$HOME/Applications}"
real() { (cd "$1" 2>/dev/null && pwd -P) || echo "$1"; } # the same folder through a link or with a slash at its end
for dir in "${others[@]}"; do
  [ -d "$dir/$name.app" ] && [ "$(real "$dir")" != "$(real "$target_dir")" ] \
    && echo "Achtung: zweite Kopie gefunden, bitte eine löschen: ${dir%/}/$name.app"
done
exit 0
