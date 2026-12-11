#!/bin/bash
# Import one movie file into LocalMovies. Runs ON THE NAS (piped over ssh).
# Usage: import_movie.sh <source path relative to /export/deluge/downloads> <dest filename> [--replace] [--dry-run]
#   dest filename: "Title (Year).ext" or "Title.ext" - ext must match the source file's extension.
# Exit codes: 0 ok, 2 bad input, 3 already exists (rerun with --replace), 4 not enough space.
set -euo pipefail

SRC_ROOT="/export/deluge/downloads"
DISKS=(2 3 4 5)   # LocalMedia1 is on the NAS OS disk - excluded on purpose

rel="${1:?source path required}"; name="${2:?dest filename required}"; shift 2
replace=0; dry=0
for a in "$@"; do case "$a" in --replace) replace=1;; --dry-run) dry=1;; *) echo "unknown flag $a"; exit 2;; esac; done

src="$SRC_ROOT/$rel"
case "/$rel/" in */../*) echo "ERROR: '..' not allowed in source path"; exit 2;; esac
[ -f "$src" ] || { echo "ERROR: source is not a file: $src"; exit 2; }
src_ext="${src##*.}"; dst_ext="${name##*.}"
[[ "${src_ext,,}" =~ ^(mkv|mp4|avi)$ ]] || { echo "ERROR: LocalMovies only picks up .mkv/.mp4/.avi (got .$src_ext)"; exit 2; }
[ "${src_ext,,}" = "${dst_ext,,}" ] || { echo "ERROR: dest extension .$dst_ext must match source .$src_ext"; exit 2; }
[[ "$name" != */* ]] || { echo "ERROR: dest filename must not contain /"; exit 2; }

norm() { echo "$1" | sed -E 's/\.(mkv|mp4|avi|m4v)$//I; s/ *\((19|20)[0-9]{2}\) *//' | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/ /g; s/^ +| +$//g'; }
want="$(norm "$name")"

# Duplicate check across every LocalMedia disk, ignoring year and extension (conversion swaps .mp4/.mkv).
existing=()
for d in /export/LocalMedia*/Movies; do
  for f in "$d"/*; do
    [ -e "$f" ] || continue
    [ "$(norm "$(basename "$f")")" = "$want" ] && existing+=("$f")
  done
done
if [ ${#existing[@]} -gt 0 ]; then
  if [ $replace -eq 0 ]; then printf 'EXISTS: %s\n' "${existing[@]}"; exit 3; fi
  for f in "${existing[@]}"; do
    if [ -d "$f" ]; then echo "ERROR: existing match is a folder (old layout), remove manually: $f"; exit 2; fi
  done
fi

size=$(stat -c %s "$src")
best=""; best_free=0
for n in "${DISKS[@]}"; do
  d="/export/LocalMedia$n/Movies"; [ -d "$d" ] || continue
  free=$(df -B1 --output=avail "$d" | tail -1 | tr -d ' ')
  if [ "$free" -ge $((size * 2)) ] && [ "$free" -gt "$best_free" ]; then best="$d"; best_free=$free; fi
done
[ -n "$best" ] || { echo "ERROR: no LocalMedia disk (2-5) has 2x $(numfmt --to=iec "$size") free for conversion"; exit 4; }

dest="$best/$name"
echo "PLAN: $src -> $dest ($(numfmt --to=iec "$size"), disk free $(numfmt --to=iec "$best_free"))"
[ ${#existing[@]} -gt 0 ] && printf 'REPLACES: %s\n' "${existing[@]}"
[ $dry -eq 1 ] && { echo "DRY RUN - nothing changed"; exit 0; }

for f in "${existing[@]}"; do rm -f -- "$f"; done
# Copy under a name LocalMovies ignores (*.partial~), then rename: the app polls over NFS and must never
# see a half-written file (it would transcode the partial file and then delete it as the "input").
cp -- "$src" "$dest.partial~"
mv -- "$dest.partial~" "$dest"
echo "OK: imported $dest"
