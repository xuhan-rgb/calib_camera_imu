#!/bin/bash

# 设置错误时退出
set -e

echo "开始编译所有项目..."

# 设置ROS2环境
echo "设置ROS2环境..."
source /opt/ros/humble/setup.bash

# 编译stereo_image_read项目
echo "编译stereo_image_read项目..."
cd stereo_image_read

# 创建build目录（如果不存在）
if [ ! -d "build" ]; then
    echo "创建build目录..."
    mkdir build
fi

# 进入build目录并编译
cd build

# 安全地清空build目录内容
if [ "$(ls -A . 2>/dev/null)" ]; then
    echo "清空build目录..."
    rm -rf * .* 2>/dev/null || true
fi

cmake ..
make -j$(nproc)
echo "stereo_image_read编译完成"
cd ../../

# 编译bmi088_imu项目
echo "编译bmi088_imu项目..."
cd bmi088_imu

echo $PWD
# 创建build目录（如果不存在）
if [ ! -d "build" ]; then
    echo "创建build目录..."
    mkdir build
fi

# 进入build目录并编译
cd build

# 安全地清空build目录内容
if [ "$(ls -A . 2>/dev/null)" ]; then
    echo "清空build目录..."
    rm -rf * .* 2>/dev/null || true
fi

cmake ..
make -j$(nproc)
echo "bmi088_imu编译完成"
cd ../../

echo "所有项目编译完成！"

echo $PWD
# 显示编译结果
echo ""
echo "编译结果："
echo "stereo_image_read: $(ls -la stereo_image_read/build/ | grep -E 'stereo_image_read|executable')"
echo "bmi088_imu: $(ls -la bmi088_imu/build/ | grep -E 'bmi088_imu|executable')"
