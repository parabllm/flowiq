#!/bin/bash
# Fetches the speaker model for the separation on the Mac (v1.3) once, at build time, never from the app:
# pyannote community-1 as CoreML (Fluid Inference, CC-BY-4.0), 23 files, about 21 MB, from Hugging Face at a fixed
# revision. Every file is checked against scripts/sprechermodell.sha256 (the list is also the file list); a wrong
# file is deleted and the script fails. Files already there with the right hash are not fetched again.
# Usage: scripts/sprechermodell.sh [folder]   (default: ~/Library/Caches/FlowIQ-Bau/sprecher)
# The model folder ends with `.fluidaudio-revision`, written last; FlowIQ only uses a folder with that marker.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
repo="FluidInference/speaker-diarization-coreml"
revision="df2625ac79a7ac6b65ad868fee6d80f320da4232"
list="$root/scripts/sprechermodell.sha256"
dest="${1:-$HOME/Library/Caches/FlowIQ-Bau/sprecher}"
marker="$dest/.fluidaudio-revision"
sha() { shasum -a 256 "$1" | awk '{ print $1 }'; }
entries() { grep -vE '^(#|$)' "$list"; }
complete() {
  while read -r want rel; do [ -f "$dest/$rel" ] && [ "$(sha "$dest/$rel")" = "$want" ] || return 1; done < <(entries)
}
mkdir -p "$dest"
if [ -f "$marker" ] && [ "$(tr -d '[:space:]' < "$marker")" = "$revision" ] && complete; then
  echo "Sprechermodell vorhanden und geprüft: $dest"
  exit 0
fi
rm -f "$marker"
echo "Lade das Sprechermodell (etwa 21 MB, einmalig) von huggingface.co/$repo …"
while read -r want rel; do
  case "$rel" in /* | *..*) echo "Unsicherer Pfad in der Liste: $rel" >&2; exit 1 ;; esac
  file="$dest/$rel"
  [ -f "$file" ] && [ "$(sha "$file")" = "$want" ] && continue
  mkdir -p "$(dirname "$file")"
  curl --fail --location --silent --show-error --retry 3 --connect-timeout 20 --max-time 300 \
    --proto '=https' --tlsv1.2 \
    -o "$file.teil" "https://huggingface.co/$repo/resolve/$revision/$rel"
  if [ "$(sha "$file.teil")" != "$want" ]; then
    rm -f "$file.teil"
    echo "Prüfsumme falsch für $rel, Sprechermodell nicht übernommen" >&2
    exit 1
  fi
  mv -f "$file.teil" "$file"
done < <(entries)
complete || { echo "Sprechermodell unvollständig" >&2; exit 1; }
echo "$revision" > "$marker"
echo "Sprechermodell geladen und geprüft: $dest"
