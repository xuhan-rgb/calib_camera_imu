# IMU自动标定工具

基于imu_utils的全自动IMU标定脚本，支持ROS1/ROS2格式数据，本地和Docker两种运行模式。

https://spatial-ai.net/msf/kalibr-camera-imu.html

## 使用方法

### 基本用法
```bash
# 使用bag文件进行标定
./auto_imu_calibration.sh --bag-file your_data.bag

# 使用Docker环境（推荐）
./auto_imu_calibration.sh --bag-file data.bag --use-docker

# 支持相对路径和绝对路径
./auto_imu_calibration.sh --bag-file ../data/imu_static.bag
./auto_imu_calibration.sh --bag-file /home/user/data/imu.bag

# 支持ROS2 bag格式（自动转换）
./auto_imu_calibration.sh --bag-file rosbag2_directory/ --use-docker

```

### 快速初始化（ROS + Docker）
```bash
./init_ros_docker_env.sh                     # 自动检测/安装 ROS1、Docker，并默认拉取 Kalibr 镜像
./init_ros_docker_env.sh --use-docker         # 跳过宿主 ROS，仅准备 Docker 环境
./init_ros_docker_env.sh --skip-docker-install # 不自动安装 Docker（需手动处理）
./init_ros_docker_env.sh --kalibr-image kalibr:v1.0                # 指定 Kalibr 镜像名称
./init_ros_docker_env.sh --kalibr-mirror docker.1ms.run/stereolabs/kalibr     # 追加国内镜像源
```
> 镜像列表默认存放在 `kalibr_docker_images.txt`（每行一个镜像名，可供其他脚本读取）。

### 常用选项
```bash
# 指定输出目录
./auto_imu_calibration.sh --bag-file data.bag --output-dir ./results

# 自定义IMU话题名
./auto_imu_calibration.sh --bag-file data.bag --imu-topic /sensor/imu

# 自定义Docker容器
./auto_imu_calibration.sh --bag-file data.bag --use-docker --docker-container my_kalibr
# 标定完成后会在输出目录自动生成 Kalibr 格式的 `imu.yaml`


# 相机-IMU联合标定脚本同样支持ROS2 bag 自动转换
# 需先通过 `camera_only_calibration.sh` 生成 camchain.yaml，再执行以下命令
./camera_imu_calibration.sh --rosbag2 data/imu_camera/rosbag2_2025_09_19-04_53_33/ \
                            --target calibration_board/checkerboard.yaml \
                            --cam camchain/camchain.yaml \
                            --imu d455_dataset/imu.yaml \
                            --timeoffset-padding 0.5 \
                            --max-iter 50 --recover-covariance

# 多目标定时重复指定 `--camera-topic`，脚本会自动拆分空格分隔的列表
# 相机模型默认使用 Kalibr 的 `pinhole-radtan`
# ROS2 bag 转 ROS1 后会自动打印 `rosbag info` 中的 topics 便于确认
# 运行联合标定前需保证 IMU 噪声 (`--imu`) 和相机链 (`--cam`) 均已准备好
# 若提供现成的相机链 `--cam camchain.yaml`，无需再传 `--camera-topic`

# `--rate` 选项会同时写入 kalibr 所需的 `rate_hz` 与 `update_rate`
# auto_imu_calibration.sh 会根据 bag 数据自动估算 IMU 频率并写入 Kalibr `imu.yaml`

# 提供的 `calibration_board/checkerboard.yaml` 已包含 Kalibr 需要的 `targetRows/targetCols/targetSpacing/rowSpacingMeters/colSpacingMeters`
# `--timeoffset-padding` 可调大（如 `0.5`）以避免时间偏置较大时的 spline buffer 错误
# 已默认带上 `--dont-show-report` 并在 Docker 内设置 `MPLBACKEND=Agg`，无需图形界面即可生成报告

# 单/双目标定可直接使用 `camera_only_calibration.sh mono|stereo --bag your.bag`
# 生成的 camchain.yaml 可作为联合标定的 `--cam` 输入
# 脚本内部会将 ROS2 bag 自动转换并通过 Docker 调用 Kalibr，并默认禁用 Kalibr 拓扑图 GUI（`--dont-show-graph`）
# 运行时会列出本地包含 kalibr 的 Docker 镜像，可按提示选择（使用 `--docker-image` 可提前设定默认项）
# `auto_imu_calibration.sh --use-docker` 与 `camera_imu_calibration.sh` 也会在 Docker 模式下列出镜像，并支持 `--docker-image`
# ROS2 bag 转换临时文件将保存在 `/tmp/rosbag_convert_camera.*` 目录下

# rosbags-convert 可通过 pip 安装
pip install --user rosbags

# imu_utils→Kalibr 参数转换
./tools/convert_imu_params.py imu_calibration_results/A3_imu_param.yaml kalibr/A3.yaml --axis avg --rate 200
# `--axis` 可选 avg/x/y/z，默认取平均轴噪声
```

## 主要特性

- ✅ **智能路径支持** - 支持相对路径和绝对路径
- ✅ **ROS2兼容** - 自动转换ROS2 bag到ROS1格式
- ✅ **Docker支持** - 完整的容器化标定环境
- ✅ **智能时间计算** - 根据bag文件时长自动调整处理时间
- ✅ **自动环境配置** - 检测ROS版本并自动编译依赖

## 输出结果

每次运行会在 `calibration_results/<bag>_<时间戳>/` 下生成结果文件，并包含 `A3_imu_param.yaml` 等内容，例如：

```yaml
Gyr:
  avg-axis:
    gyr_n: 2.2588620355637815e-03  # 陀螺仪噪声密度
    gyr_w: 3.5050251679132638e-05  # 陀螺仪随机游走
Acc:
  avg-axis:
    acc_n: 1.8140930436463063e-02  # 加速度计噪声密度
    acc_w: 3.6690944182802892e-04  # 加速度计随机游走
```

## 数据要求

- **静态数据**: IMU必须保持完全静止
- **时长**: 建议2小时以上
- **格式**: 标准ROS sensor_msgs/Imu格式
- **话题**: 默认 `/imu/data_raw`

## 故障排除

```bash
# 检查IMU话题
rosbag info your_data.bag | grep imu

# 未检测到ROS环境
source /opt/ros/noetic/setup.bash   # 或使用 --use-docker

# 自动安装ROS1失败
sudo apt-get install ros-noetic-desktop-full

# Ubuntu 22.04 (jammy) 未安装ROS1
./init_ros_docker_env.sh --use-docker   # 或手动安装 ros-noetic-desktop-full（脚本默认使用 focal 仓库）

# apt仓库问题
./auto_imu_calibration.sh --bag-file data.bag --skip-deps

# Docker权限问题
sudo usermod -aG docker $USER && newgrp docker

# 查看完整帮助
./auto_imu_calibration.sh --help
```

## 系统要求

- Ubuntu 16.04+
- Docker（推荐）或 ROS Melodic/Noetic
- 磁盘空间 5GB+
