#!/bin/bash
# usage: make-bottle.sh SOURCE_SHA256 OUT: writes the Homebrew bottle and the finished formula to the OUT folder.
# One bottle for every Mac: the scripts are plain text and the menu-bar icon runs on both kinds of chip.
set -euo pipefail

[[ "${1:-}" =~ ^[0-9a-f]{64}$ && -n "${2:-}" ]] || { echo "usage: $0 SOURCE_SHA256 OUT" >&2; exit 2; }
source_sha="$1"
mkdir -p "$2"
out="$(cd "$2" && pwd -P)"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
formula="$root/packaging/homebrew/wakeupjeff.rb"
version="$(sed -nE 's|^  url ".*/v([0-9.]+)\.tar\.gz"$|\1|p' "$formula")"
[ -n "$version" ] || { echo "make-bottle: no version in $formula" >&2; exit 1; }

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT

# The formula's own install steps lay out the files, so a bottle can't drift from them.
/usr/bin/ruby "$root/tests/formula-stub.rb" "$formula" "$root" "$stage" "$version" install >/dev/null
keg="$stage/Cellar/wakeupjeff/$version"
cp "$root/LICENSE" "$root/README.md" "$keg/"
# Homebrew keeps a copy of the formula in here, without the bottle's own checksum.
mkdir "$keg/.brew"
sed -E -e '/^  bottle do$/,/^  end$/d' -e "s|^  sha256 \".*\"|  sha256 \"$source_sha\"|" "$formula" >"$keg/.brew/wakeupjeff.rb"

bottle="$out/wakeupjeff-$version.all.bottle.tar.gz"
COPYFILE_DISABLE=1 tar --no-xattrs --uid 0 --gid 0 --uname root --gname wheel -C "$stage/Cellar" -czf "$bottle" wakeupjeff
bottle_sha="$(shasum -a 256 "$bottle" | cut -d ' ' -f 1)"

sed -E -e "s|^  sha256 \".*\"|  sha256 \"$source_sha\"|" -e "s|^(    sha256 .*all: )\".*\"|\1\"$bottle_sha\"|" \
  "$formula" >"$out/wakeupjeff.rb"
for sha in "$source_sha" "$bottle_sha"; do
  grep -qF "\"$sha\"" "$out/wakeupjeff.rb" || { echo "make-bottle: a checksum didn't reach the formula" >&2; exit 1; }
done
echo "$bottle"
