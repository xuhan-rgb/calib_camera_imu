#!/bin/bash
source /opt/ros/humble/setup.bash
# 生成时间戳目录
time_path="./tmp/$(date +%Y%m%d_%H%M%S)"

# 创建目录
mkdir -p "$time_path"
mkdir -p "$time_path/imu0"

# 捕获 Ctrl+C 信号并杀掉子进程
trap 'echo "捕获到 Ctrl+C，正在终止子进程..."; kill 0' SIGINT

# 启动 IMU 和双目脚本
./run_imu.sh -f "$time_path/imu0/data.csv" &
echo "\033[32m启动 IMU 脚本成功\033[0m"

./run_stereo.sh -s "$time_path" &
echo "\033[32m启动双目脚本成功\033[0m"

# 等待子进程结束
echo "启动双目脚本成功"

# 等待子进程结束
wait
