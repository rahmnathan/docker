#!/bin/bash
# Import one audiobook into Audiobookshelf. Runs ON THE NAS (piped over ssh).
# Usage: import_audiobook.sh <source path relative to /export/deluge/downloads (file or folder)> <clean title> [--replace] [--dry-run]
# Creates <library>/<clean title>/ containing ONLY the audio files, flattened (no subfolders), original file names.
# Exit codes: 0 ok, 2 bad input, 3 already exists (rerun with --replace).
set -euo pipefail

SRC_ROOT="/export/deluge/downloads"
ABS_ROOT="/export/PersistentVolumes1/audiobookshelf-audiobookshelf-audiobooks-pvc-ad5bb197-dbee-4cc4-b5fb-cfc0de0f2ae1"
ABS_NESTED="$ABS_ROOT/audiobookshelf-audiobookshelf-audiobooks-pvc-9d0f5a35-54a8-433e-8cb2-89d848c1ea60"
AUDIO_RE='.*\.(m4b|m4a|mp3|flac|ogg|opus|aac|wma)$'

rel="${1:?source path required}"; title="${2:?clean title required}"; shift 2
replace=0; dry=0
for a in "$@"; do case "$a" in --replace) replace=1;; --dry-run) dry=1;; *) echo "unknown flag $a"; exit 2;; esac; done
[[ "$title" != */* && "$title" != .* ]] || { echo "ERROR: title must not contain / or start with ."; exit 2; }

src="$SRC_ROOT/$rel"
case "/$rel/" in */../*) echo "ERROR: '..' not allowed in source path"; exit 2;; esac
[ -e "$src" ] || { echo "ERROR: source not found: $src"; exit 2; }
mapfile -d '' files < <(find "$src" -regextype posix-extended -type f -iregex "$AUDIO_RE" -print0 | sort -z)
[ ${#files[@]} -gt 0 ] || { echo "ERROR: no audio files in $src"; exit 2; }

# Flattening must not collide (e.g. CD1/01.mp3 and CD2/01.mp3): prefix with the parent folder name if so.
dupes=$(for f in "${files[@]}"; do basename "$f"; done | sort | uniq -d | wc -l)

existing=""
for base in "$ABS_ROOT" "$ABS_NESTED"; do
  [ -d "$base/$title" ] && existing="$base/$title"
  # case-insensitive match too
  m=$(find "$base" -mindepth 1 -maxdepth 1 -type d -iname "$title" -print -quit 2>/dev/null || true)
  [ -n "$m" ] && existing="$m"
done
if [ -n "$existing" ] && [ $replace -eq 0 ]; then echo "EXISTS: $existing"; exit 3; fi

total=$(du -cb "${files[@]}" | tail -1 | cut -f1)
echo "PLAN: ${#files[@]} audio file(s), $(numfmt --to=iec "$total") -> $ABS_ROOT/$title/$( [ "$dupes" -gt 0 ] && echo ' (names prefixed with parent folder to avoid collisions)')"
[ -n "$existing" ] && echo "REPLACES: $existing"
[ $dry -eq 1 ] && { echo "DRY RUN - nothing changed"; exit 0; }

# Build in a hidden staging folder with a .ignore marker so Audiobookshelf never scans a half-copied book.
stage="$ABS_ROOT/.import-$$"
rm -rf -- "$stage"; mkdir -p -- "$stage"; touch "$stage/.ignore"
for f in "${files[@]}"; do
  out="$(basename "$f")"
  [ "$dupes" -gt 0 ] && out="$(basename "$(dirname "$f")") - $out"
  cp -- "$f" "$stage/$out"
done
rm -f -- "$stage/.ignore"
[ -n "$existing" ] && rm -rf -- "$existing"
mv -- "$stage" "$ABS_ROOT/$title"
echo "OK: imported $ABS_ROOT/$title (${#files[@]} files)"
