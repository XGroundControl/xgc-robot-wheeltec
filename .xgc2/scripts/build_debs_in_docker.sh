#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

DOCKER_IMAGE="${DOCKER_IMAGE:-ghcr.io/xgc-team/xgc2-images/xgc2-build-bionic-full-melodic:1.0.3@sha256:eb4e25b8ed38d0122e0c3a3201deeb277f5e9feb5ded01fe534eecdc4a337d25}"
WORK_DIR="${WORK_DIR:-$REPO_ROOT/.work/docker}"
OUTPUT_DIR="${OUTPUT_DIR:-$REPO_ROOT/debs}"
INSTALL_CHECK="${INSTALL_CHECK:-true}"
XGC2_APT_DISTRIBUTION="${XGC2_APT_DISTRIBUTION:-bionic}"

if [[ "$XGC2_APT_DISTRIBUTION" != bionic ]]; then
  echo "Wheeltec Melodic builds require the bionic APT suite" >&2
  exit 2
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --image)
      DOCKER_IMAGE="$2"
      shift 2
      ;;
    --work-dir)
      WORK_DIR="$2"
      shift 2
      ;;
    --output-dir)
      OUTPUT_DIR="$2"
      shift 2
      ;;
    --skip-install-check)
      INSTALL_CHECK=false
      shift
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 1
      ;;
  esac
done

mkdir -p "$WORK_DIR" "$OUTPUT_DIR"

SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(git -C "$REPO_ROOT" log -1 --format=%ct)}"
[[ "$SOURCE_DATE_EPOCH" =~ ^[0-9]+$ ]] || { echo "invalid SOURCE_DATE_EPOCH" >&2; exit 2; }
docker pull "$DOCKER_IMAGE"
docker_args=(--rm -e "SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH" -e "DEBIAN_FRONTEND=noninteractive" -e "INSTALL_CHECK=$INSTALL_CHECK" -e XGC2_APT_SOURCE_URL -e XGC2_APT_BASE_URL -e "XGC2_APT_DISTRIBUTION=$XGC2_APT_DISTRIBUTION" -e "XGC2_APT_OVERLAY_URL=${XGC2_APT_OVERLAY_URL:-}" -v "$REPO_ROOT:/workspace/repo:ro" -v "$WORK_DIR:/workspace/work" -v "$OUTPUT_DIR:/workspace/out")
docker run ${XGC_APT_READ_FILE:+"--mount=type=bind,src=$XGC_APT_READ_FILE,dst=/etc/apt/auth.conf.d/xgc-reader.conf,readonly"} "${docker_args[@]}" "$DOCKER_IMAGE" bash -lc '
    set -euo pipefail

    export DEBIAN_FRONTEND=noninteractive
    bash /workspace/repo/.xgc2/scripts/product-apt.sh "$XGC2_APT_DISTRIBUTION"
    apt-get update
    pin=/workspace/repo/.xgc2/scripts/sdk-version.sh
    hold="$(bash "$pin" libxgc-chassis-hold-dev bionic)"
    bridge="$(bash "$pin" ros-melodic-swarm-ros-bridge bionic)"
    apt-get install -y --no-install-recommends --no-remove "ros-melodic-swarm-ros-bridge=$bridge" "libxgc-chassis-hold-dev=$hold"
    test "$(dpkg-query -W -f="\${Version}" libxgc-chassis-hold-dev)" = "$hold"
    test "$(dpkg-query -W -f="\${Version}" ros-melodic-swarm-ros-bridge)" = "$bridge"

    # Each build runs in a disposable container. Reuse the same internal
    # path for Catkin-generated metadata and never clear an external volume.
    BUILD_ROOT=/workspace/wheeltec-build
    mkdir -m 0700 -- "$BUILD_ROOT"
    WORKSPACE="$BUILD_ROOT/workspace"
    mkdir -p "$WORKSPACE/src"

    rsync -a /workspace/repo/onboard/ros1/chassis/src/turn_on_wheeltec_robot/ "$WORKSPACE/src/turn_on_wheeltec_robot/"
    rsync -a /workspace/repo/onboard/ros1/autostart/src/wheeltec_onboard_autostart/ "$WORKSPACE/src/wheeltec_onboard_autostart/"
    rsync -a /workspace/repo/onboard/ros1/autostart/src/wheeltec_onboard/ "$WORKSPACE/src/wheeltec_onboard/"
    rsync -a /workspace/repo/onboard/ros1/sensors/src/lidar/lslidar_msgs/ "$WORKSPACE/src/lslidar_msgs/"
    rsync -a /workspace/repo/onboard/ros1/sensors/src/lidar/lslidar_driver/ "$WORKSPACE/src/lslidar_driver/"
    rsync -a /workspace/repo/onboard/ros1/sensors/src/lidar/lslidar/ "$WORKSPACE/src/lslidar/"

    cd "$WORKSPACE"
    set +u
    source /opt/ros/melodic/setup.bash
    set -u
    DESTDIR="$WORKSPACE/install-root" catkin_make install -j2 -DCMAKE_INSTALL_PREFIX=/opt/ros/melodic -DCATKIN_ENABLE_TESTING=OFF -DCMAKE_BUILD_TYPE=Release

    set +u
    source devel/setup.bash
    set -u
    test "$(rospack find turn_on_wheeltec_robot)" = "$WORKSPACE/src/turn_on_wheeltec_robot"
    test "$(rospack find wheeltec_onboard_autostart)" = "$WORKSPACE/src/wheeltec_onboard_autostart"
    bridge_stub="$(mktemp)"
    cat >"${bridge_stub}" <<'"'"'YAML'"'"'
send_topics: []
recv_topics: []
YAML
    roslaunch --files turn_on_wheeltec_robot wheeltec_robot.launch robot_id:=launch-validation >/dev/null
    roslaunch --files wheeltec_onboard_autostart swarm.launch "config_file:=${bridge_stub}" >/dev/null
    roslaunch --files wheeltec_onboard_autostart wheeltec.launch "bridge_config_file:=${bridge_stub}" robot_id:=launch-validation >/dev/null
    rm -f -- "${bridge_stub}"

    /workspace/repo/.xgc2/scripts/package_debs.sh --install-root "$WORKSPACE/install-root" --output-dir /workspace/out

    if [[ "$INSTALL_CHECK" == "true" ]]; then
      printf "#!/bin/sh\nexit 101\n" > /usr/sbin/policy-rc.d
      chmod 0755 /usr/sbin/policy-rc.d
      revision="$(sed -n "s/^version: //p" /workspace/repo/.xgc2/product.yml)"
      dpkg --validate-version "$revision"
      arch="$(dpkg --print-architecture)"
      # A local output directory may contain another build or CPU architecture.
      apt-get install -y --no-install-recommends --no-remove "/workspace/out/ros-melodic-xgc-wheeltec-driver_${revision}_${arch}.deb" "/workspace/out/ros-melodic-xgc-wheeltec-onboard-autostart_${revision}_${arch}.deb" "/workspace/out/ros-melodic-xgc-wheeltec-onboard_${revision}_${arch}.deb"
      /workspace/repo/.xgc2/scripts/check_installed_packages.sh
      # Test as a fresh consumer, with no devel tree on any search path.
      if dpkg-query -W ros-melodic-xgc-wheeltec-lslidar >/dev/null 2>&1; then
        echo "The default chassis install unexpectedly includes the optional lidar" >&2
        exit 1
      fi
      apt-get install -y --no-install-recommends --no-remove "/workspace/out/ros-melodic-xgc-wheeltec-lslidar-msgs_${revision}_${arch}.deb" "/workspace/out/ros-melodic-xgc-wheeltec-lslidar-driver_${revision}_${arch}.deb" "/workspace/out/ros-melodic-xgc-wheeltec-lslidar_${revision}_${arch}.deb"
      cd /tmp
      env -i PATH=/usr/bin:/bin HOME=/tmp ROS_DISTRO=melodic ROS_CACHE_TIMEOUT=0 bash /workspace/repo/.xgc2/scripts/check_installed_lidar.sh
    fi
  '

echo "Debian package output:"
find "$OUTPUT_DIR" -maxdepth 1 -type f -name "*.deb" -print | sort
