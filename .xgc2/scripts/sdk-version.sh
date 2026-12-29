#!/usr/bin/env bash
# Distributed by .github/ci/product-apt/sync.py. Select the exact SDK candidate
# from product-apt.sh's signed indexes. Ignore other repos and installed versions.
set -euo pipefail
package=${1:?package}
suite=${2:?suite}
case "$package:$suite" in
  libxgc-chassis-hold-dev:bionic) target=0.2.0-6~bionic bootstrap=0.2.0-6~bionic ;;
  libxgc-chassis-hold-dev:focal) target=0.2.0-6~focal bootstrap=0.2.0-6~focal ;;
  ros-melodic-swarm-ros-bridge:bionic) target=1.1.0-16 bootstrap=1.1.0-16 ;;
  libxgc-chassis-hold2:focal) target=0.2.0-6~focal bootstrap=0.2.0-6~focal ;;
  libxgc-xrpc-dev:focal) target=0.2.1-9~focal bootstrap=0.2.1-9~focal ;;
  libxgc-xrpc-udp-dev:focal) target=0.2.1-9~focal bootstrap=0.2.1-9~focal ;;
  libxgc-xrpc-udp2:focal) target=0.2.1-9~focal bootstrap=0.2.1-9~focal ;;
  libxgc-xrpc3:focal) target=0.2.1-9~focal bootstrap=0.2.1-9~focal ;;
  *) exit 2 ;;
esac
source_list=${XGC2_APT_LIST_FILE:-/etc/apt/sources.list.d/xgc2.list}
candidate=$(LC_ALL=C apt-cache -o Dir::Etc::sourcelist="$source_list" -o Dir::Etc::sourceparts=- \
    -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= -o Dir::State::status=/dev/null \
    policy "$package" | awk '$1 == "Candidate:" { print $2 }')
if [[ "$candidate" == "$target" ]]; then
  printf '%s\n' "$candidate"
  exit 0
fi
# A staged build cannot satisfy a new dependency with the production SDK.
if [[ -z "${XGC2_APT_OVERLAY_URL:-}" && -z "${XGC2_DEPENDENCY_SET_DIGEST:-}" &&
      "$candidate" == "$bootstrap" ]]; then
  printf '%s\n' "$candidate"
  exit 0
fi
echo "Expected $package=$target from signed indexes, found $candidate" >&2
exit 1
