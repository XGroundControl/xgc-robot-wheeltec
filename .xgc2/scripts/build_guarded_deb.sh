#!/usr/bin/env bash
# Attach the same legacy-state check to every package, including optional ones.
set -euo pipefail

write_copyright() {
  local package_root="$1" repo_root package doc gpl cpp_notice header_notice lidar
  repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
  package="$(sed -n 's/^Package: //p' "$package_root/DEBIAN/control")"
  if [[ ! "$package" =~ ^ros-[a-z0-9]+-xgc-wheeltec-[a-z0-9-]+$ ]]; then
    echo "No copyright mapping for package: $package" >&2
    return 1
  fi
  doc="$package_root/usr/share/doc/$package/copyright"
  case "${package#*-xgc-wheeltec-}" in
    driver|onboard|onboard-autostart)
      test -s "$repo_root/LICENSE"
      install -D -m 0644 "$repo_root/LICENSE" "$doc"
      ;;
    lslidar|lslidar-driver|lslidar-msgs)
      # Keep the complete text where dpkg's minimal-image doc filter retains it.
      gpl=/usr/share/common-licenses/GPL-3
      test -s "$gpl"
      mkdir -p "$(dirname "$doc")"
      {
        printf 'Package: %s\n\nThe upstream ROS manifest declares GNU GPL v3.0.\n' "$package"
        if [[ "$package" == *-lslidar-driver ]]; then
          lidar="$repo_root/onboard/ros1/sensors/src/lidar/lslidar_driver"
          cpp_notice="$(sed -n 's/^@company: \(Copyright [^[:cntrl:]]*\)\r*$/\1/p' "$lidar/src/lsiosr.cpp")"
          header_notice="$(sed -n 's/^@company: \(Copyright [^[:cntrl:]]*\)\r*$/\1/p' "$lidar/include/lslidar_driver/lsiosr.h")"
          if [[ -z "$cpp_notice" || -z "$header_notice" ]]; then
            echo "$package: missing LeiShen file copyright notice" >&2
            return 1
          fi
          printf '\nsrc/lsiosr.cpp: %s\ninclude/lslidar_driver/lsiosr.h: %s\n' "$cpp_notice" "$header_notice"
          printf '\nThe GPL version 3 or later notices in input.h and lslidar_driver.h remain unchanged.\n'
        fi
        printf '\n'
        printf 'XGroundControl, 2026-12-29: serial access and device refresh changes in the lidar rule and setup script.\n\n'
        cat -- "$gpl"
      } > "$doc"
      local source_dir="$package_root/usr/share/$package"
      local src="$repo_root/onboard/ros1/sensors/src/lidar"
      local manifest="$repo_root/.xgc2/packaging/lidar-sources.list"
      # Enumerate the exact source inputs. Reject links, unreviewed additions and missing files.
      (
        cd "$src"
        test -z "$(find lslidar lslidar_msgs lslidar_driver ! -type d ! -type f -print -quit)"
        find lslidar lslidar_msgs lslidar_driver -type f -print | LC_ALL=C sort | cmp - "$manifest"
      )
      install -Dm644 "$repo_root/.xgc2/packaging/BUILDING.md" "$source_dir/BUILDING.md"
      tar --format=gnu --mtime="@0" --owner=0 --group=0 --numeric-owner --mode='a=rX,u+w' \
        -C "$src" --no-recursion --verbatim-files-from -T "$manifest" -cf - |
        gzip -n > "$source_dir/source.tar.gz"
      printf '\nCorresponding source and build instructions: /usr/share/%s/\n' "$package" >> "$doc"
      chmod 0644 "$doc" "$source_dir/source.tar.gz"
      ;;
    *)
      echo "No copyright mapping for package: $package" >&2
      return 1
      ;;
  esac
}

write_copyright "$1"

control="$1/DEBIAN"
cat > "$control/preinst.new" <<'GUARD'
#!/bin/sh
set -e
case "$1" in
  install|upgrade)
    inventory="$(dpkg-query -W -f='${Package} ${db:Status-Status}\n')" || {
      echo "Cannot verify prior robot package state" >&2
      exit 1
    }
    printf '%s\n' "$inventory" | awk '
      $1 ~ /^(ros-melodic-xgc2-wheeltec($|-))/ && $2 != "not-installed" {
        print "Separate robot migration required for " $1 " (" $2 ")" > "/dev/stderr"
        exit 1
      }'
    ;;
esac
GUARD
if [[ -f "$control/preinst" ]]; then
  # Retain the existing model-specific preinstall step after the state check.
  tail -n +2 "$control/preinst" >> "$control/preinst.new"
fi
chmod 0755 "$control/preinst.new"
mv "$control/preinst.new" "$control/preinst"
dpkg-deb --root-owner-group --build "$1" "$2"
