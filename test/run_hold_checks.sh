#!/usr/bin/env bash
set -euo pipefail

case "${VARIANT:?}" in plain|sanitized) ;; *) exit 2 ;; esac
work="/scratch/chassis-$VARIANT"
sdk="$work/sdk"
mkdir -m 0700 -- "$work"
bash /repo/test/hold-inputs.sh verify /sdk-debs
mkdir -- "$sdk"
for deb in /sdk-debs/*.deb; do dpkg-deb --extract "$deb" "$sdk"; done
lib="$sdk/usr/lib/$(dpkg-architecture -qDEB_HOST_MULTIARCH)"
hold_cmake="$lib/cmake/xgc_chassis_hold"
test -s "$hold_cmake/xgc_chassis_holdConfig.cmake"

set +u
# shellcheck disable=SC1091
source /opt/ros/noetic/setup.bash
set -u
export CMAKE_PREFIX_PATH="$sdk/usr:$CMAKE_PREFIX_PATH"
export LD_LIBRARY_PATH="$lib:${LD_LIBRARY_PATH:-}"
export PATH="$sdk/usr/bin:$PATH"

flags=()
link_flags=()
if [[ "$VARIANT" == sanitized ]]; then
  link_flags=("-DCMAKE_SHARED_LINKER_FLAGS=-fsanitize=address,undefined"
              "-DCMAKE_EXE_LINKER_FLAGS=-fsanitize=address,undefined")
  flags=("-DCMAKE_CXX_FLAGS=-fsanitize=address,undefined -fno-omit-frame-pointer" "${link_flags[@]}")
fi
mkdir -p "$work/catkin/src"
ln -s /repo/onboard/ros1/chassis/src/turn_on_wheeltec_robot "$work/catkin/src/turn_on_wheeltec_robot"
# Retain the vendor driver's linker-only coverage; the fixture is instrumented.
catkin_make -C "$work/catkin" -j"${HOLD_TEST_JOBS:-2}" -DCATKIN_ENABLE_TESTING=OFF \
  -Dxgc_chassis_hold_DIR="$hold_cmake" -DCMAKE_BUILD_TYPE=Debug "${link_flags[@]}"
cmake -S /repo/test -B "$work/consumer" -DWHEELTEC_DEVEL_PREFIX="$work/catkin/devel" \
  -DCMAKE_BUILD_TYPE=Debug "${flags[@]}"
cmake --build "$work/consumer" --parallel "${HOLD_TEST_JOBS:-2}"
test "$(command -v xgc-hold)" = "$sdk/usr/bin/xgc-hold"
linked=$(ldd "$work/catkin/devel/lib/turn_on_wheeltec_robot/wheeltec_robot_node")
for needed in libxgc_chassis_hold.so.2 libxgc_chassis_hold_udp.so.2; do
  if ! grep -F "=> $lib/$needed " <<< "$linked"; then
    printf '%s\n' "$linked" >&2
    exit 1
  fi
done
cd "$work/consumer"
ASAN_OPTIONS=detect_leaks=1:halt_on_error=1 UBSAN_OPTIONS=halt_on_error=1 ctest --output-on-failure
