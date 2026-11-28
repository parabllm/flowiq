#!/bin/bash
# Preflight for scripts/bundle.sh (28.11.): says in one line what is missing on this Mac before anything is built.
# Read-only: git clone present, macOS 26 or newer, a full Xcode selected, Swift 6.2 or newer. An Xcode older than
# the one this state was checked with (27.2) only gets a hint. Usage: scripts/vorpruefung.sh
#        scripts/vorpruefung.sh --vergleich <have> <want>   (exit 0 when version have >= want, for the tests)
set -u
root="$(cd "$(dirname "$0")/.." && pwd)"
die() { echo "vorprüfung: $*" >&2; exit 1; }
at_least() { # have, want: dotted numbers, missing parts count as 0
  awk -v have="$1" -v want="$2" 'BEGIN {
    n = split(have, h, "."); m = split(want, w, ".")
    for (i = 1; i <= (n > m ? n : m); i++) { if (h[i] + 0 > w[i] + 0) exit 0; if (h[i] + 0 < w[i] + 0) exit 1 }
    exit 0 }'
}
if [ "${1:-}" = "--vergleich" ]; then at_least "${2:-}" "${3:-}"; exit $?; fi

[ -e "$root/.git" ] || die "kein Git-Klon (ZIP-Download?). FlowIQ braucht Git für den Bau: \
git clone https://github.com/parabllm/flowiq"
macos=$(sw_vers -productVersion 2>/dev/null || true)
at_least "${macos:-0}" 26 || die "macOS ${macos:-unbekannt}, FlowIQ braucht macOS 26 oder neuer"
developer=$(xcode-select -p 2>/dev/null || true)
case "$developer" in
  *.app/Contents/Developer) ;;
  "") die "kein Xcode gewählt. Xcode aus dem App Store installieren, einmal öffnen, dann: \
sudo xcode-select -s /Applications/Xcode.app" ;;
  *) die "gewählt sind nur die Kommandozeilenwerkzeuge ($developer). Volles Xcode wählen: \
sudo xcode-select -s /Applications/Xcode.app" ;;
esac
swift_line=$(swift --version 2>&1 | head -n 3 || true)
swift_version=$(printf '%s\n' "$swift_line" | sed -nE 's/.*Swift version ([0-9]+(\.[0-9]+)*).*/\1/p' | head -n 1)
[ -n "$swift_version" ] || die "swift --version antwortet nicht mit einer Fassung (Xcode-Lizenz offen?). \
Einmal ausführen: sudo xcodebuild -license accept"
at_least "$swift_version" 6.2 || die "Swift $swift_version, FlowIQ braucht Swift 6.2 oder neuer (Xcode 26 oder neuer)"
xcode=$(xcodebuild -version 2>/dev/null | sed -nE 's/^Xcode ([0-9.]+).*/\1/p' | head -n 1)
at_least "${xcode:-0}" 27.2 || echo "Hinweis: Xcode ${xcode:-unbekannt} ist eine ungeprüfte Fassung \
(geprüft mit 27.2). Bricht der Bau mit Warnungen als Fehlern ab, hilft ein neueres Xcode."
exit 0
