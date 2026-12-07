#!/usr/bin/env bash
# Regenerates checksums/prebuilt.sha256: the sha256 of every prebuilt simulator tarball
# published on the release of the simulator commit that action.yml pins.
#
# The hashes are computed here, from the bytes downloaded from the release. The .sha256
# files the release also carries, and the digests GitHub shows for its assets, are only
# compared against them and reported; they are never the source of a hash.
#
# Run it after changing the simulator pin in action.yml, review the diff, and commit it
# with the pin. Needs: gh (authenticated), curl, tar, sha256sum.
# Usage: scripts/update-manifest.sh [release-tag]   (default: v<version at the pinned commit>)
set -euo pipefail
cd "$(dirname "$0")/.."
sim=pantheongpu/pantheonsim
pin=$(sed -n "s|^ *uses: $sim@\([0-9a-f]\{40\}\).*|\1|p" action.yml | head -1)
[[ -n "$pin" ]] || { echo "no full-SHA pin of $sim in action.yml" >&2; exit 1; }

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir "$work/src" "$work/dl"
curl -fsSL "https://codeload.github.com/$sim/tar.gz/$pin" | tar -xz -C "$work/src" --strip-components=1
src_dir=$work/src
version=$(sed -n 's/^project(pantheonsim VERSION \([0-9][0-9.]*\).*/\1/p' "$src_dir/CMakeLists.txt" | head -1)
tag=${1:-v$version}
# The same source hash scripts/action-build-id.sh in the simulator puts in an asset name.
srchash=$(cd "$src_dir" && find CMakeLists.txt src include nvidia amd tools scripts -type f -print0 \
          | sort -z | xargs -0 sha256sum | sha256sum | cut -c1-20)
echo "pin $pin, version $version, release $tag, source hash $srchash" >&2

gh release view "$tag" -R "$sim" --json assets --jq '.assets[] | [.name, .digest] | @tsv' > "$work/assets.tsv"
out=checksums/prebuilt.sha256.new
{
  echo "# sha256 of the prebuilt simulator tarballs on the $sim $tag release,"
  echo "# computed from the downloaded files by scripts/update-manifest.sh. Do not edit by hand."
  echo "# pin: $pin"
  echo "# release: $tag"
  echo "# source: $srchash"
} > "$out"
n=0
while IFS=$'\t' read -r name digest; do
  [[ "$name" == pantheonsim-"$version"-linux-x86_64-*-"$srchash".tar.gz ]] || continue
  curl -fsSL --retry 3 -o "$work/dl/$name" "https://github.com/$sim/releases/download/$tag/$name"
  sum=$(sha256sum "$work/dl/$name" | cut -d' ' -f1)
  # Informational: say so when the release's own checksums disagree with the bytes.
  [[ -z "$digest" || "$digest" == "sha256:$sum" ]] || echo "WARNING: GitHub's digest for $name differs from the downloaded file" >&2
  side=$(curl -fsSL "https://github.com/$sim/releases/download/$tag/$name.sha256" | cut -d' ' -f1 || true)
  [[ "$side" == "$sum" ]] || echo "WARNING: $name.sha256 on the release differs from the downloaded file" >&2
  echo "$sum  $name" >> "$out"
  n=$((n + 1))
  rm -f "$work/dl/$name"
done < "$work/assets.tsv"
[[ $n -gt 0 ]] || { echo "no tarball for source $srchash on $tag; is the pin the release's source?" >&2; rm -f "$out"; exit 1; }
sort -o "$out.sorted" <(grep -v '^#' "$out"); { grep '^#' "$out"; cat "$out.sorted"; } > checksums/prebuilt.sha256
rm -f "$out" "$out.sorted"
echo "wrote checksums/prebuilt.sha256 with $n assets" >&2
