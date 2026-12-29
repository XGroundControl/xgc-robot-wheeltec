#!/usr/bin/env bash
# Run after installing the optional trio in a clean Melodic shell, without hardware.
set -eo pipefail
prefix=/opt/ros/melodic
# shellcheck disable=SC1091
source /opt/ros/melodic/setup.bash
set -u
version="$(awk '/^version:/ {print $2; exit}' "$(dirname "$0")/../product.yml")"
for suffix in lslidar lslidar-msgs lslidar-driver; do
  test "$(dpkg-query -W -f='${db:Status-Status} ${Version}' "ros-melodic-xgc-wheeltec-$suffix")" = "installed $version"
done
test "$(rosstack find lslidar)" = "$prefix/share/lslidar"
for name in lslidar_driver lslidar_msgs; do
  test "$(rospack find "$name")" = "$prefix/share/$name"
  test -r "$prefix/lib/pkgconfig/$name.pc"
  test "$(pkg-config --variable=prefix "$name")" = "$prefix"
done
test -r "$prefix/include/lslidar_driver/lslidar_driver.h"
python2 -B - <<'PYTHON'
from io import BytesIO
import lslidar_msgs
from lslidar_msgs.msg import LslidarPacket, LslidarSweep
if not lslidar_msgs.__file__.startswith("/opt/ros/melodic/lib/python2.7/dist-packages/lslidar_msgs/"):
    raise RuntimeError("Expected installed Melodic messages")
for cls in (LslidarPacket, LslidarSweep):
    stream = BytesIO()
    cls().serialize(stream)
    if cls().deserialize(stream.getvalue()) != cls():
        raise RuntimeError("Installed message round trip failed")
PYTHON
node="$prefix/lib/lslidar_driver/lslidar_driver_node"
test -x "$node"
links="$(ldd "$node")"
[[ "$links" != *"not found"* ]]
for library in liblslidar_driver.so liblslidar_input.so liblslidar_serial.so; do
  grep -Fq "$library => $prefix/lib/$library " <<<"$links"
done
echo "Installed Melodic lidar libraries, messages and descriptors passed"

for suffix in lslidar lslidar-driver lslidar-msgs; do
  package="ros-melodic-xgc-wheeltec-$suffix"
  test -s "/usr/share/doc/$package/copyright"
  test -s "/usr/share/$package/BUILDING.md"
  tar -tzf "/usr/share/$package/source.tar.gz" | grep -Fx 'lslidar_driver/src/lslidar_driver.cc' >/dev/null
done
