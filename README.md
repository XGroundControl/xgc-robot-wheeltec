# WheelTec ROS driver

Serial chassis and startup services for ROS Melodic on Ubuntu 18.04,
for amd64 and arm64. The network bridge is installed as a package.

## Install

Configure the signed package source and run

```sh
sudo apt update
sudo apt install ros-melodic-xgc-wheeltec-onboard
```

Configure the vehicle identity and [HOLD service](docs/chassis-hold-contract.md)
before starting the chassis. Configure network peers in
/etc/xgc2/wheeltec/ros_topics.yaml before starting the bridge.
The installation leaves service activation to the operator.

## Optional serial lidar

```sh
sudo apt install ros-melodic-xgc-wheeltec-lslidar
```

Each lidar package includes the complete source and build instructions
under /usr/share/ followed by the package name. See [NOTICE](NOTICE)
and the [lidar build guide](.xgc2/packaging/BUILDING.md).

## Build and test

Run .xgc2/scripts/build_debs_in_docker.sh on a supported native host.
The package checks verify the chassis install first and exercise the
optional lidar in a fresh ROS environment. The isolated HOLD tests use
a pseudo-terminal and the installed Focal SDK. They need no serial device.
