# LeiShen lidar source

This distribution contains the modified ROS Melodic packages for the serial
lidar, including the messages, driver, launch files and device rules.
The package manifest identifies the license. File-specific notices apply.

Extract `source.tar.gz` below a new Catkin workspace's `src` directory.
Install the dependencies declared in the three `package.xml` files plus
`libpcap-dev`, CMake, Boost and a C++14 compiler. In the workspace root run

```sh
source /opt/ros/melodic/setup.bash
catkin_make install -DCMAKE_BUILD_TYPE=Release
```

Use a fresh workspace for each architecture. The source can be built without
the WheelTec chassis packages. No hardware access is needed for compilation.

## Serial access

The 2026-12-29 update changes the optional adapter rule to mode 0660
and limits the setup script to matching tty devices. The service uses
the dialout group. Confirm the vendor, product and serial identity
before applying the rule. Existing local settings are not overwritten
by package installation. Reconnect the adapter if needed.
