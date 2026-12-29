#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-XGC-NonCommercial-1.0
# Resolve the test bundle from an isolated signed Focal index.
set -euo pipefail
umask 077
mode=${1:?fetch or verify}
output=${2:?absolute SDK bundle path}
[[ $# == 2 && "$output" == /* && ! -L "$output" ]] || exit 2
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
arch=$(dpkg --print-architecture)
case "$arch" in amd64|arm64) ;; *) exit 2 ;; esac
packages=(libxgc-chassis-hold-dev libxgc-chassis-hold2 libxgc-xrpc-dev
          libxgc-xrpc-udp-dev libxgc-xrpc-udp2 libxgc-xrpc3)
verify() {
  local folder=$1 expected=$2 path name
  shopt -s nullglob dotglob
  local members=("$folder"/*)
  [[ "$expected" =~ ^[0-9a-f]{64}$ && -d "$folder" &&
     ${#members[@]} == $((${#packages[@]} + 1)) && ! -L "$folder/SHA256SUMS" &&
     -f "$folder/SHA256SUMS" ]] || return 1
  (cd "$folder" && printf '%s  SHA256SUMS\n' "$expected" | sha256sum --check --status)
  for name in "${packages[@]}"; do
    path="$folder/$name.deb"
    [[ -f "$path" && ! -L "$path" ]] || return 1
    [[ $(dpkg-deb -f "$path" Package) == "$name" && $(dpkg-deb -f "$path" Architecture) == "$arch" ]] || return 1
  done
  (cd "$folder" && sha256sum --strict --check --status SHA256SUMS)
}
case "$mode" in
  verify) verify "$output" "${HOLD_BUNDLE_SHA256:?missing bundle digest}"; exit ;;
  fetch) [[ ! -e "$output" ]] || exit 2 ;;
  *) exit 2 ;;
esac
state=$(mktemp -d "$(dirname -- "$output")/.hold-apt.XXXXXXXX")
trap 'rm -r -- "$state"' EXIT
mkdir -p -- "$state"/{empty,lists/partial,cache/archives/partial,log,bundle,downloads}
touch "$state/status" "$state/empty.conf"
export XGC2_APT_LIST_FILE="$state/sources.list" XGC2_APT_KEYRING="$state/archive.gpg"
bash "$here/../.xgc2/scripts/product-apt.sh" focal main "$arch"
cat > "$state/apt.conf" <<CONFIG
Dir::Etc::sourcelist "$state/sources.list";
Dir::Etc::sourceparts "$state/empty";
Dir::Etc::parts "$state/empty";
Dir::Etc::main "$state/empty.conf";
Dir::Etc::netrc "$state/empty.conf";
Dir::Etc::netrcparts "$state/empty";
Dir::State "$state";
Dir::State::lists "$state/lists";
Dir::State::status "$state/status";
Dir::Cache "$state/cache";
Dir::Log "$state/log";
APT::Architecture "$arch";
APT::Architectures { "$arch"; };
APT::Sandbox::User "$(id -un)";
Acquire::Languages "none";
CONFIG
export APT_CONFIG="$state/apt.conf"
apt-get -o APT::Update::Error-Mode=any update
for name in "${packages[@]}"; do
  version=$(bash "$here/../.xgc2/scripts/sdk-version.sh" "$name" focal)
  spec="$name:$arch=$version"
  hash=$(apt-cache show "$spec" | awk '$1 == "SHA256:" {print $2}')
  [[ "$hash" =~ ^[a-f0-9]{64}$ ]]
  mkdir -- "$state/downloads/$name"
  (cd -- "$state/downloads/$name" && apt-get download "$spec")
  debs=("$state/downloads/$name/"*.deb)
  [[ ${#debs[@]} == 1 && ! -L "${debs[0]}" ]]
  [[ $(dpkg-deb -f "${debs[0]}" Version) == "$version" ]]
  mv -- "${debs[0]}" "$state/bundle/$name.deb"
  printf '%s  %s.deb\n' "$hash" "$name" >> "$state/bundle/SHA256SUMS"
done
digest=$(sha256sum "$state/bundle/SHA256SUMS" | cut -d' ' -f1)
verify "$state/bundle" "$digest"
mv -T -- "$state/bundle" "$output"
[[ -z "${GITHUB_ENV:-}" ]] || printf 'HOLD_BUNDLE_SHA256=%s\n' "$digest" >> "$GITHUB_ENV"
printf 'HOLD_BUNDLE_SHA256=%s\n' "$digest"
