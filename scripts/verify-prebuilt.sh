#!/usr/bin/env bash
# Fetches the prebuilt simulator tarball for this runner and checks it against
# checksums/prebuilt.sha256, which is part of this action's own commit. The
# verified tarball and a matching .sha256 are staged in a directory that the
# simulator's action then reads (PANTHEONSIM_PREBUILT_URL), so it can only ever
# unpack bytes that matched the manifest.
#
#   - a tarball that does not match the manifest: the step fails, nothing runs
#   - no manifest entry for this runner and toolkit, or no such file on the
#     release: the simulator is built from source at the pinned commit instead
#
# Env: GPU, TOOLKIT (cuda-toolkit input), ROCM unused; MANIFEST, STAGE, optional
# NVCC_VERSION (test). Outputs to $GITHUB_OUTPUT: prebuilt=true|false, url=...
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
manifest=${MANIFEST:-$here/checksums/prebuilt.sha256}
stage=${STAGE:?STAGE is required}
out=${GITHUB_OUTPUT:-/dev/stdout}
none() { echo "::notice::No verified prebuilt simulator: $1. Building it from source at the pinned commit instead."
         { echo "prebuilt=false"; echo "url="; } >> "$out"; exit 0; }

repo=pantheongpu/pantheonsim
tag=$(sed -n 's/^# release: //p' "$manifest")
[[ "$tag" == none ]] && none "the pinned simulator has no prebuilt release"
[[ "$tag" =~ ^v[0-9.]+$ ]] || { echo "::error::$manifest has no release line"; exit 1; }

# The toolkit the simulator action will use, worked out as it does.
. /etc/os-release
os="${ID}${VERSION_ID}"
toolkit=${TOOLKIT:-}
if [[ -z "$toolkit" ]]; then
  case "${GPU:-}" in amd/*) toolkit=none ;; *) [[ "$ID" == ubuntu && "${VERSION_ID%%.*}" -lt 24 ]] && toolkit=12.6 || toolkit=apt ;; esac
fi
case "$toolkit" in
  apt)  nvcc=12.0 ;;
  none) nvcc=${NVCC_VERSION-$( { nvcc --version 2>/dev/null || true; } | sed -n 's/.*release \([0-9.]*\).*/\1/p' | head -1)}
        nvcc=${nvcc:-none} ;;
  *)    nvcc=$toolkit ;;
esac
[[ "$RUNNER_OS" == Linux && "${RUNNER_ARCH:-X64}" == X64 ]] || none "none is published for ${RUNNER_OS:-?} on ${RUNNER_ARCH:-?}"

# Exactly one manifest line may match; the source hash is whatever the manifest says.
mapfile -t lines < <(grep -E "^[0-9a-f]{64}  pantheonsim-[0-9.]+-linux-x86_64-${os//./\\.}-cuda${nvcc//./\\.}-[0-9a-f]{20}\.tar\.gz$" "$manifest" || true)
[[ ${#lines[@]} -ge 1 ]] || none "the manifest has no build for $os with CUDA $nvcc"
[[ ${#lines[@]} -eq 1 ]] || { echo "::error::$manifest lists several builds for $os with CUDA $nvcc"; exit 1; }
sum=${lines[0]%% *}; asset=${lines[0]##* }

rm -rf "$stage"; mkdir -p "$stage"
url="https://github.com/$repo/releases/download/$tag/$asset"
if command -v curl > /dev/null; then
  curl -fsSL --retry 3 --connect-timeout 20 --max-time 900 -o "$stage/$asset" "$url" || none "the download of $asset failed"
else
  wget -q --tries=3 --timeout=20 -O "$stage/$asset" "$url" || none "the download of $asset failed"
fi
got=$(sha256sum "$stage/$asset" | cut -d' ' -f1)
if [[ "$got" != "$sum" ]]; then
  rm -rf "$stage"
  echo "::error::$asset on the $tag release does not match the sha256 recorded in this action's checksums/prebuilt.sha256 (expected $sum, got $got). The release asset was replaced or corrupted; refusing to use it."
  exit 1
fi
echo "$sum  $asset" > "$stage/$asset.sha256"
echo "Verified $asset against checksums/prebuilt.sha256 ($sum)."
{ echo "prebuilt=true"; echo "url=file://$stage"; } >> "$out"
