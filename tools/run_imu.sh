#!/bin/bash

# BMI088 IMU节点启动脚本
# 用于单独启动IMU数据采集节点

# 设置错误时退出
set -e

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# 打印带颜色的消息
print_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# 检查ROS2环境
check_ros2() {
    if ! command -v ros2 &> /dev/null; then
        print_error "ROS2 未安装或未在PATH中"
        print_info "请先安装ROS2 Humble并source环境"
        exit 1
    fi
    
    if [ -z "$ROS_DISTRO" ]; then
        print_warning "ROS_DISTRO 环境变量未设置，正在source ROS2环境..."
        source /opt/ros/humble/setup.bash
    fi
    
    print_success "ROS2环境检查通过"
}

# 检查编译状态
check_build() {
    if [ ! -f "bmi088_imu/build/bmi088_imu" ]; then
        print_error "IMU节点未编译"
        print_info "请先运行 ./build_all.sh 或 ./start.sh 选择选项1进行编译"
        exit 1
    fi
    print_success "IMU节点编译检查通过"
}

# 检查权限
check_permissions() {
    # 检查是否有权限访问IIO设备
    if [ ! -r "/sys/bus/iio/devices" ] && [ ! -r "/dev/iio:device0" ]; then
        print_warning "可能没有权限访问IIO设备"
        print_info "如果遇到权限问题，请尝试："
        print_info "  sudo chmod 666 /dev/iio:device*"
        print_info "  或者将用户添加到iio组：sudo usermod -a -G iio \$USER"
    fi
}

# 显示使用说明
show_usage() {
    echo "BMI088 IMU节点启动脚本"
    echo ""
    echo "用法: $0 [选项]"
    echo ""
    echo "选项:"
    echo "  -h, --help     显示此帮助信息"
    echo "  -v, --verbose  显示详细输出"
    echo "  -f, --file FILE_PATH  指定CSV文件保存路径 (默认: imu_data.csv)"
    echo ""
    echo "功能:"
    echo "  - 启动BMI088 IMU数据采集节点"
    echo "  - 数据通过ROS2话题 /imu/data_raw 发布"
    echo "  - 数据同时保存到指定的CSV文件"
    echo ""
    echo "数据格式:"
    echo "  CSV文件包含以下列："
    echo "  timestamp [ns], w_RS_S_x [rad s^-1], w_RS_S_y [rad s^-1], w_RS_S_z [rad s^-1],"
    echo "  a_RS_S_x [m s^-2], a_RS_S_y [m s^-2], a_RS_S_z [m s^-2]"
    echo ""
    echo "停止节点: 按 Ctrl+C"
}

# 主函数
main() {
    local verbose=false
    local csv_file_path="imu_data.csv"
    
    # 解析命令行参数
    while [[ $# -gt 0 ]]; do
        case $1 in
            -h|--help)
                show_usage
                exit 0
                ;;
            -v|--verbose)
                verbose=true
                shift
                ;;
            -f|--file)
                if [ -n "$2" ] && [ "${2:0:1}" != "-" ]; then
                    csv_file_path="$2"
                    shift 2
                else
                    print_error "选项 -f|--file 需要一个文件路径参数"
                    exit 1
                fi
                ;;
            *)
                print_error "未知参数: $1"
                show_usage
                exit 1
                ;;
        esac
    done
    
    print_info "BMI088 IMU节点启动脚本"
    
    # 检查环境
    check_ros2
    check_build
    check_permissions

    if [[ "$csv_file_path" = /* ]]; then
        # 已经是绝对路径
        csv_file_path="$csv_file_path"
    else
        # 相对路径，拼接上当前工作目录
        csv_file_path="$(pwd)/$csv_file_path"
    fi
    
    # 显示启动信息
    print_info "准备启动IMU节点..."
    print_info "数据输出："
    print_info "  - ROS2话题: /imu/data_raw"
    print_info "  - CSV文件: $csv_file_path"
    print_info "  - 发布频率: 200Hz (5ms间隔)"
    
    if [ "$verbose" = true ]; then
        print_info "详细模式已启用"
    fi
    
    print_warning "按 Ctrl+C 停止节点"
    echo ""
    
    # 切换到IMU节点目录并启动
    cd bmi088_imu/build
    
    if [ "$verbose" = true ]; then
        # 详细模式：显示更多调试信息
        RCLCPP_LOG_LEVEL=DEBUG ./bmi088_imu --ros-args -p csv_file_path:="$csv_file_path"
    else
        # 普通模式
        ./bmi088_imu --ros-args -p csv_file_path:="$csv_file_path"
    fi
}

# 捕获中断信号
trap 'print_info "正在停止IMU节点..."; exit 0' INT

# 运行主函数
main "$@"
