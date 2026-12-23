#!/bin/sh
# Build the daemon and an image with nothing else in it but the licenses of all the code.
# Usage: tools/container/build.sh [IMAGE]
# BAZEL names the bazel of the pinned toolchain if it is not in its usual place.
set -eu

root=$(cd "$(dirname "$0")/../.." && pwd)
bazel=${BAZEL:-"$root/.toolchain/bin/bazel"}
rattle=$root/.toolchain/rattle
image=${1:-fluxd-rattle}

cd "$root"
"$bazel" build //:fluxd_rattle

context=$(mktemp -d)
trap 'rm -rf "$context"' EXIT
cp -L bazel-bin/daemon/fluxd_rattle "$context/"

# The daemon has parts of Rattle's library in it, and some of those come from other projects.
licenses=$context/licenses
mkdir -p "$licenses/rattle/library"
cp LICENSE "$licenses/"
cp "$rattle/LICENSE" "$rattle/NOTICE" "$licenses/rattle/"
cp "$rattle/rattle/NOTICE" "$licenses/rattle/library/"
cd "$rattle/rattle/library"
find . -path '*third_party*' -type f \( -name 'LICENSE*' -o -name 'COPYING*' -o -name 'NOTICE*' -o -name 'AUTHORS*' \) \
  -exec cp --parents {} "$licenses/rattle/library/" \;

# The image names the commit that it was made from.
revision=$(git -C "$root" describe --always --abbrev=40 --dirty 2>/dev/null || echo unknown)
# Without attestations it is one plain manifest, which every registry and every host understands.
BUILDX_NO_DEFAULT_ATTESTATIONS=1 docker build -t "$image" --build-arg REVISION="$revision" \
  -f "$root/tools/container/Dockerfile" "$context"
