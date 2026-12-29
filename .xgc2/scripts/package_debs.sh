#!/usr/bin/env bash
set -euo pipefail

INSTALL_ROOT=""
OUTPUT_DIR=""
ROS_DISTRO="${ROS_DISTRO:-melodic}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

product_version() {
  local version
  version="$(sed -nE 's/^version:[[:space:]]*([^[:space:]#]+).*$/\1/p' "$REPO_ROOT/.xgc2/product.yml" | head -n 1)"
  if [[ -z "$version" ]]; then
    echo "unable to read product version from $REPO_ROOT/.xgc2/product.yml" >&2
    return 1
  fi
  printf '%s\n' "$version"
}

VERSION="$(product_version)"
if [[ "${PACKAGE_VERSION:-$VERSION}" != "$VERSION" ]] ||
   ! grep -Fqx "    bionic: $VERSION" "$REPO_ROOT/.xgc2/product.yml"; then
  echo "Debian version must match the Bionic release in product.yml" >&2
  exit 1
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --install-root)
      INSTALL_ROOT="$2"
      shift 2
      ;;
    --output-dir)
      OUTPUT_DIR="$2"
      shift 2
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

if [[ -z "$INSTALL_ROOT" || -z "$OUTPUT_DIR" ]]; then
  echo "--install-root and --output-dir are required" >&2
  exit 1
fi
if [[ -z "$VERSION" ]]; then
  echo "package version is missing" >&2
  exit 1
fi

ARCH="$(dpkg --print-architecture)"
PREFIX="/opt/ros/$ROS_DISTRO"
PREFIX_ROOT="$INSTALL_ROOT$PREFIX"
BUILD_DIR="$(mktemp -d)"

cleanup() {
  rm -rf "$BUILD_DIR"
}
trap cleanup EXIT

mkdir -p "$OUTPUT_DIR"

copy_path() {
  local source_path="$1"
  local package_root="$2"
  local relative
  local target_path

  if [[ ! -e "$source_path" ]]; then
    return
  fi

  relative="$(realpath --relative-to="$INSTALL_ROOT" "$source_path")"
  target_path="$package_root/$relative"
  mkdir -p "$(dirname "$target_path")"
  cp -a "$source_path" "$target_path"
}

copy_ros_package_paths() {
  local ros_package="$1"
  local package_root="$2"

  copy_path "$PREFIX_ROOT/share/$ros_package" "$package_root"
  copy_path "$PREFIX_ROOT/lib/$ros_package" "$package_root"
  if [[ "$ros_package" = lslidar_driver ]]; then
    # catkin places the executable in lib/<package> and the shared libraries in lib/.
    local library
    for library in liblslidar_driver.so liblslidar_input.so liblslidar_serial.so; do
      if [[ ! -f "$PREFIX_ROOT/lib/$library" ]]; then
        echo "missing staged lidar runtime $library" >&2
        return 1
      fi
      copy_path "$PREFIX_ROOT/lib/$library" "$package_root"
    done
  fi
  # Generated bindings and package metadata belong to the optional lidar
  # packages. Test staged outputs explicitly so missing files fail packaging.
  if [[ "$ros_package" == lslidar_msgs || "$ros_package" == lslidar_driver ]]; then
    test -f "$PREFIX_ROOT/lib/pkgconfig/$ros_package.pc"
    copy_path "$PREFIX_ROOT/lib/pkgconfig/$ros_package.pc" "$package_root"
    if [[ "$ros_package" == lslidar_msgs ]]; then
      local messages="lib/python2.7/dist-packages/lslidar_msgs"
      test -f "$PREFIX_ROOT/$messages/msg/__init__.py"
      test -f "$PREFIX_ROOT/include/lslidar_msgs/LslidarPacket.h"
      copy_path "$PREFIX_ROOT/$messages" "$package_root"
      find "$package_root$PREFIX/$messages" -type f \( -name '*.pyc' -o -name '*.pyo' \) -delete
    else
      test -f "$PREFIX_ROOT/include/lslidar_driver/lslidar_driver.h"
    fi
  fi
  copy_path "$PREFIX_ROOT/include/$ros_package" "$package_root"
  copy_path "$PREFIX_ROOT/share/common-lisp/ros/$ros_package" "$package_root"
  copy_path "$PREFIX_ROOT/share/gennodejs/ros/$ros_package" "$package_root"
  copy_path "$PREFIX_ROOT/share/roseus/ros/$ros_package" "$package_root"
}

write_control() {
  local package_root="$1"
  local deb_package="$2"
  local depends="$3"
  local description="$4"

  mkdir -p "$package_root/DEBIAN"
  cat > "$package_root/DEBIAN/control" <<EOF
Package: $deb_package
Version: $VERSION
Section: misc
Priority: optional
Architecture: $ARCH
Maintainer: XGroundControl Maintainers <apt@xgroundcontrol.com>
Depends: $depends
Description: $description
 WheelTec ROS $ROS_DISTRO package generated from the directly hosted
 vehicle source and split by the supported ROS package boundary.
EOF
}

write_readme() {
  local package_root="$1"
  local deb_package="$2"
  local ros_package="$3"

  mkdir -p "$package_root/usr/share/doc/$deb_package"
  cat > "$package_root/usr/share/doc/$deb_package/README" <<EOF
$deb_package

ROS package:
  $ros_package

Version:
  $VERSION

Install prefix:
  $PREFIX
EOF
}

build_deb() {
  local deb_package="$1"
  local ros_package="$2"
  local depends="$3"
  local description="$4"
  local package_root="$BUILD_DIR/$deb_package"
  local deb_path="${OUTPUT_DIR}/${deb_package}_${VERSION}_${ARCH}.deb"

  mkdir -p "$package_root"
  copy_ros_package_paths "$ros_package" "$package_root"

  if [[ ! -f "$package_root$PREFIX/share/$ros_package/package.xml" ]]; then
    echo "missing installed package.xml for $ros_package" >&2
    exit 1
  fi

  write_control "$package_root" "$deb_package" "$depends" "$description"
  write_readme "$package_root" "$deb_package" "$ros_package"

  find "$package_root" -type d -exec chmod 0755 {} +
  find "$package_root" -type f -exec chmod 0644 {} +
  chmod 0755 "$package_root/DEBIAN"
  chmod 0644 "$package_root/DEBIAN/control"

  if [[ -d "$package_root$PREFIX/lib/$ros_package" ]]; then
    find "$package_root$PREFIX/lib/$ros_package" -type f -exec chmod 0755 {} +
  fi
  if [[ -d "$package_root$PREFIX/share/$ros_package/scripts" ]]; then
    find "$package_root$PREFIX/share/$ros_package/scripts" -type f -exec chmod 0755 {} +
  fi

  bash "$SCRIPT_DIR/build_guarded_deb.sh" "$package_root" "$deb_path" >/dev/null
}

driver_deb="ros-$ROS_DISTRO-xgc-wheeltec-driver"
autostart_deb="ros-$ROS_DISTRO-xgc-wheeltec-onboard-autostart"
onboard_deb="ros-$ROS_DISTRO-xgc-wheeltec-onboard"
lidar_msgs_deb="ros-$ROS_DISTRO-xgc-wheeltec-lslidar-msgs"
lidar_driver_deb="ros-$ROS_DISTRO-xgc-wheeltec-lslidar-driver"
lidar_meta_deb="ros-$ROS_DISTRO-xgc-wheeltec-lslidar"

build_driver_deb() {
  local deb_package="$1"
  local ros_package="turn_on_wheeltec_robot"
  local package_root="$BUILD_DIR/$deb_package"
  local deb_path="${OUTPUT_DIR}/${deb_package}_${VERSION}_${ARCH}.deb"

  mkdir -p "$package_root"
  copy_ros_package_paths "$ros_package" "$package_root"
  if [[ ! -f "$package_root$PREFIX/share/$ros_package/package.xml" ]]; then
    echo "missing installed package.xml for $ros_package" >&2
    exit 1
  fi

  write_control "$package_root" "$deb_package" \
    "libxgc-chassis-hold2 (>= 0.2.0), udev, ros-$ROS_DISTRO-geometry-msgs, ros-$ROS_DISTRO-nav-msgs, ros-$ROS_DISTRO-roscpp, ros-$ROS_DISTRO-roslaunch, ros-$ROS_DISTRO-serial, ros-$ROS_DISTRO-sensor-msgs, ros-$ROS_DISTRO-std-msgs, ros-$ROS_DISTRO-tf" \
    "WheelTec serial chassis driver"
  write_readme "$package_root" "$deb_package" "$ros_package"

  cat > "$package_root/DEBIAN/postinst" <<EOF
#!/bin/sh
set -e
if [ "\$1" = "configure" ]; then
  SRC=$PREFIX/share/$ros_package/udev
  if [ -d "\$SRC" ]; then
    mkdir -p /etc/udev/rules.d
    changed=no
    for f in "\$SRC"/*.rules; do
      [ -f "\$f" ] || continue
      dest="/etc/udev/rules.d/\$(basename "\$f")"
      if [ ! -e "\$dest" ]; then
        cp "\$f" "\$dest"
        changed=yes
      fi
    done
    if [ "\$changed" = yes ] && command -v udevadm >/dev/null 2>&1; then
      udevadm control --reload-rules >/dev/null 2>&1 || true
      if [ -z "\${2:-}" ]; then
        udevadm trigger --action=change --subsystem-match=tty --sysname-match='ttyUSB*' --sysname-match='ttyACM*' --property-match=ID_SERIAL_SHORT=0002 >/dev/null 2>&1 || true
      fi
    fi
  fi
  if id wheeltec >/dev/null 2>&1 && ! id -nG wheeltec | tr ' ' '\n' | grep -qx dialout; then
    usermod -aG dialout wheeltec
  fi
fi
exit 0
EOF

  find "$package_root" -type d -exec chmod 0755 {} +
  find "$package_root" -type f -exec chmod 0644 {} +
  chmod 0755 "$package_root/DEBIAN"
  chmod 0644 "$package_root/DEBIAN/control"
  chmod 0755 "$package_root/DEBIAN/postinst"
  if [[ -d "$package_root$PREFIX/lib/$ros_package" ]]; then
    find "$package_root$PREFIX/lib/$ros_package" -type f -exec chmod 0755 {} +
  fi
  if [[ -d "$package_root$PREFIX/share/$ros_package/scripts" ]]; then
    find "$package_root$PREFIX/share/$ros_package/scripts" -type f -exec chmod 0755 {} +
  fi
  bash "$SCRIPT_DIR/build_guarded_deb.sh" "$package_root" "$deb_path" >/dev/null
}

build_autostart_deb() {
  local deb_package="$1"
  local ros_package="wheeltec_onboard_autostart"
  local package_root="$BUILD_DIR/$deb_package"
  local deb_path="${OUTPUT_DIR}/${deb_package}_${VERSION}_${ARCH}.deb"

  mkdir -p "$package_root"
  copy_ros_package_paths "$ros_package" "$package_root"
  if [[ ! -f "$package_root$PREFIX/share/$ros_package/package.xml" ]]; then
    echo "missing installed package.xml for $ros_package" >&2
    exit 1
  fi

  mkdir -p \
    "$package_root/etc/xgc2/wheeltec" \
    "$package_root/lib/systemd/system"
  cp -a "$PREFIX_ROOT/share/$ros_package/config/onboard.env" \
    "$package_root/etc/xgc2/wheeltec/onboard.env"
  cp -a "$PREFIX_ROOT/share/$ros_package/systemd/"* \
    "$package_root/lib/systemd/system/"

  write_control "$package_root" "$deb_package" \
    "udev, ros-$ROS_DISTRO-roslaunch, ros-$ROS_DISTRO-rosbash, ros-$ROS_DISTRO-swarm-ros-bridge (>= 1.1.0-12), $driver_deb (>= $VERSION)" \
    "WheelTec standalone ROS master, autostart compose, and install-only units"
  write_readme "$package_root" "$deb_package" "$ros_package"

  cat > "$package_root/DEBIAN/conffiles" <<EOF
/etc/xgc2/wheeltec/onboard.env
EOF

  cat > "$package_root/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = "configure" ]; then
  if command -v systemctl >/dev/null 2>&1; then
    systemctl daemon-reload >/dev/null 2>&1 || true
  fi
fi
exit 0
EOF

  cat > "$package_root/DEBIAN/prerm" <<'EOF'
#!/bin/sh
set -e
# Never stop or disable operator-owned core units (roscore/chassis/bridge)
# during remove/deconfigure: a package rename (ros-melodic-xgc2-wheeltec-* ->
# ros-melodic-xgc-wheeltec-*) runs old-prerm remove while the renamed package
# assumes ownership of the same systemd units.
if [ "$1" = "remove" ] && [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
  systemctl stop xgc2-wheeltec-lidar.service >/dev/null 2>&1 || true
fi
exit 0
EOF

  cat > "$package_root/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if command -v systemctl >/dev/null 2>&1; then
  systemctl daemon-reload >/dev/null 2>&1 || true
  if [ "$1" = "purge" ]; then
    for unit in \
      xgc2-wheeltec-roscore.service \
      xgc2-wheeltec-chassis.service \
      xgc2-wheeltec-swarm-ros-bridge.service \
      xgc2-wheeltec-lidar.service; do
      # Preserve local overrides, masks and usr-merged installations.
      for dir in /etc/systemd/system /run/systemd/system /usr/local/lib/systemd/system /usr/lib/systemd/system /lib/systemd/system; do
        if [ -e "$dir/$unit" ] || [ -L "$dir/$unit" ]; then
          continue 2
        fi
      done
      # Clean only a confirmed orphan. dpkg-query returns 1 for no match.
      if dpkg-query -S "/lib/systemd/system/$unit" "/usr/lib/systemd/system/$unit" >/dev/null 2>&1; then
        continue
      elif [ "$?" -ne 1 ]; then
        continue
      fi
      if [ -d /run/systemd/system ]; then
        systemctl stop "$unit" >/dev/null 2>&1 || true
      fi
      systemctl disable "$unit" >/dev/null 2>&1 || true
      # Some systemd versions refuse to disable an already uninstalled unit.
      # Only drop dangling enable links that still target this vendor unit.
      for link in /etc/systemd/system/*.wants/"$unit" /etc/systemd/system/*.requires/"$unit"; do
        [ -L "$link" ] && [ ! -e "$link" ] || continue
        case "$(readlink "$link")" in
          /lib/systemd/system/"$unit"|/usr/lib/systemd/system/"$unit") rm -f -- "$link" ;;
        esac
      done
    done
  fi
fi
exit 0
EOF

  find "$package_root" -type d -exec chmod 0755 {} +
  find "$package_root" -type f -exec chmod 0644 {} +
  chmod 0755 "$package_root/DEBIAN"
  chmod 0644 "$package_root/DEBIAN/control" "$package_root/DEBIAN/conffiles"
  chmod 0755 "$package_root/DEBIAN/postinst" "$package_root/DEBIAN/prerm" "$package_root/DEBIAN/postrm"
  if [[ -d "$package_root$PREFIX/lib/$ros_package" ]]; then
    find "$package_root$PREFIX/lib/$ros_package" -type f -exec chmod 0755 {} +
  fi
  find "$package_root/lib/systemd/system" -type f -exec chmod 0644 {} +
  chmod 0644 "$package_root/etc/xgc2/wheeltec/onboard.env"
  bash "$SCRIPT_DIR/build_guarded_deb.sh" "$package_root" "$deb_path" >/dev/null
}

build_driver_deb "$driver_deb"
build_autostart_deb "$autostart_deb"
build_deb "$onboard_deb" "wheeltec_onboard" "$driver_deb (>= $VERSION), $autostart_deb (>= $VERSION)" "WheelTec install-set metapackage"
if [[ -f "$PREFIX_ROOT/share/lslidar_msgs/package.xml" ]]; then
  build_deb "$lidar_msgs_deb" "lslidar_msgs" "ros-$ROS_DISTRO-std-msgs, ros-$ROS_DISTRO-message-runtime" "WheelTec LeiShen lidar messages"
  build_deb "$lidar_driver_deb" "lslidar_driver" "libpcap0.8, ros-$ROS_DISTRO-diagnostic-updater, ros-$ROS_DISTRO-nodelet, ros-$ROS_DISTRO-roscpp, ros-$ROS_DISTRO-sensor-msgs, ros-$ROS_DISTRO-pcl-ros, ros-$ROS_DISTRO-pcl-conversions, $lidar_msgs_deb (>= $VERSION)" "WheelTec LeiShen serial lidar driver"
  build_deb "$lidar_meta_deb" "lslidar" "$lidar_msgs_deb (>= $VERSION), $lidar_driver_deb (>= $VERSION)" "WheelTec LeiShen lidar metapackage"
fi

find "$OUTPUT_DIR" -maxdepth 1 -type f -name "*.deb" -print | sort
