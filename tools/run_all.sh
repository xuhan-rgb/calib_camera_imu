#!/bin/bash

# 同时启动IMU和立体相机节点脚本
# 用于并行运行两个数据采集节点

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

# 创建时间戳目录
create_timestamp_dir() {
    if [ -z "$BASE_SAVE_DIR" ]; then
        print_error "基础保存目录未设置"
        return 1
    fi
    
    # 创建基础目录（如果不存在）
    if [ ! -d "$BASE_SAVE_DIR" ]; then
        print_info "创建基础保存目录: $BASE_SAVE_DIR"
        mkdir -p "$BASE_SAVE_DIR"
    fi
    
    # 生成时间戳格式的目录名 (YYYY-MM-DD-HH-MM-SS)
    local timestamp=$(date +"%Y-%m-%d-%H-%M-%S")
    TIMESTAMP_DIR="$BASE_SAVE_DIR/$timestamp"
    
    # 创建时间戳目录
    print_info "创建时间戳目录: $TIMESTAMP_DIR"
    mkdir -p "$TIMESTAMP_DIR"
    
    if [ $? -eq 0 ]; then
        print_success "时间戳目录创建成功: $TIMESTAMP_DIR"
        return 0
    else
        print_error "时间戳目录创建失败"
        return 1
    fi
}

# 全局变量
IMU_PID=""
STERE_PID=""
LOG_DIR="./logs"
BASE_SAVE_DIR=""
TIMESTAMP_DIR=""

# 清理函数
cleanup() {
    print_info "正在停止所有节点..."
    
    if [ ! -z "$IMU_PID" ] && kill -0 $IMU_PID 2>/dev/null; then
        print_info "停止IMU节点 (PID: $IMU_PID)"
        kill $IMU_PID 2>/dev/null || true
    fi
    
    if [ ! -z "$STERE_PID" ] && kill -0 $STERE_PID 2>/dev/null; then
        print_info "停止立体相机节点 (PID: $STERE_PID)"
        kill $STERE_PID 2>/dev/null || true
    fi
    
    # 等待进程完全退出
    sleep 2
    
    # 强制杀死如果还在运行
    if [ ! -z "$IMU_PID" ] && kill -0 $IMU_PID 2>/dev/null; then
        print_warning "强制停止IMU节点"
        kill -9 $IMU_PID 2>/dev/null || true
    fi
    
    if [ ! -z "$STERE_PID" ] && kill -0 $STERE_PID 2>/dev/null; then
        print_warning "强制停止立体相机节点"
        kill -9 $STERE_PID 2>/dev/null || true
    fi
    
    print_success "所有节点已停止"
    exit 0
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
    local imu_built=false
    local stereo_built=false
    
    if [ -f "bmi088_imu/build/bmi088_imu" ]; then
        imu_built=true
    fi
    
    if [ -f "stereo_image_read/build/stereo_image_read" ]; then
        stereo_built=true
    fi
    
    if [ "$imu_built" = false ]; then
        print_error "IMU节点未编译"
        print_info "请先运行 ./build_all.sh 或 ./start.sh 选择选项1进行编译"
        exit 1
    fi
    
    if [ "$stereo_built" = false ]; then
        print_error "立体相机节点未编译"
        print_info "请先运行 ./build_all.sh 或 ./start.sh 选择选项1进行编译"
        exit 1
    fi
    
    print_success "所有节点编译检查通过"
}

# 检查依赖
check_dependencies() {
    # 检查OpenCV
    if ! pkg-config --exists opencv4 && ! pkg-config --exists opencv; then
        print_error "OpenCV 未安装或未正确配置"
        print_info "请安装OpenCV: sudo apt install libopencv-dev"
        exit 1
    fi
    
    # 检查相机设备
    if [ ! -e "/dev/video20" ]; then
        print_warning "默认相机设备 /dev/video20 不存在"
        print_info "可用的视频设备："
        ls -la /dev/video* 2>/dev/null || print_warning "未找到任何视频设备"
    fi
    
    # 检查IIO设备权限
    if [ ! -r "/sys/bus/iio/devices" ] && [ ! -r "/dev/iio:device0" ]; then
        print_warning "可能没有权限访问IIO设备"
        print_info "如果遇到权限问题，请尝试："
        print_info "  sudo chmod 666 /dev/iio:device*"
        print_info "  或者将用户添加到iio组：sudo usermod -a -G iio \$USER"
    fi
    
    print_success "依赖检查通过"
}

# 创建日志目录
create_log_dir() {
    if [ ! -d "$LOG_DIR" ]; then
        mkdir -p "$LOG_DIR"
        print_info "创建日志目录: $LOG_DIR"
    fi
}

# 启动IMU节点
start_imu() {
    print_info "启动IMU节点..."
    
    cd bmi088_imu/build
    
    # 启动IMU节点并记录PID
    ./bmi088_imu > "../../$LOG_DIR/imu.log" 2>&1 &
    IMU_PID=$!
    
    cd ../..
    
    # 等待一下确保节点启动
    sleep 1
    
    if kill -0 $IMU_PID 2>/dev/null; then
        print_success "IMU节点已启动 (PID: $IMU_PID)"
        print_info "IMU日志: $LOG_DIR/imu.log"
    else
        print_error "IMU节点启动失败"
        return 1
    fi
}

# 启动立体相机节点
start_stereo() {
    print_info "启动立体相机节点..."
    
    cd stereo_image_read/build
    
    # 构建启动命令，传递保存路径参数
    local cmd="./stereo_image_read"
    cmd="$cmd --ros-args"
    cmd="$cmd -p save_path:=\"$save_path\""
    cmd="$cmd -p device_path:=\"$device_path\""
    cmd="$cmd -p frame_rate:=$frame_rate"
    cmd="$cmd -p image_width:=$img_width"
    cmd="$cmd -p image_height:=$img_height"
    
    # 启动立体相机节点并记录PID
    eval $cmd > "../../$LOG_DIR/stereo.log" 2>&1 &
    STERE_PID=$!
    
    cd ../..
    
    # 等待一下确保节点启动
    sleep 1
    
    if kill -0 $STERE_PID 2>/dev/null; then
        print_success "立体相机节点已启动 (PID: $STERE_PID)"
        print_info "立体相机日志: $LOG_DIR/stereo.log"
        print_info "图像保存路径: $save_path"
    else
        print_error "立体相机节点启动失败"
        return 1
    fi
}

# 监控节点状态
monitor_nodes() {
    print_info "开始监控节点状态..."
    print_info "数据输出："
    print_info "  - IMU数据: imu_data.csv"
    print_info "  - 图像数据: $save_path 目录"
    print_info "  - 日志文件: $LOG_DIR/ 目录"
    print_warning "按 Ctrl+C 停止所有节点"
    echo ""
    
    # 定期检查节点状态
    while true; do
        local imu_running=false
        local stereo_running=false
        
        if [ ! -z "$IMU_PID" ] && kill -0 $IMU_PID 2>/dev/null; then
            imu_running=true
        fi
        
        if [ ! -z "$STERE_PID" ] && kill -0 $STERE_PID 2>/dev/null; then
            stereo_running=true
        fi
        
        # 如果任一节点停止，则停止所有节点
        if [ "$imu_running" = false ] || [ "$stereo_running" = false ]; then
            print_error "检测到节点异常退出"
            if [ "$imu_running" = false ]; then
                print_error "IMU节点已停止"
            fi
            if [ "$stereo_running" = false ]; then
                print_error "立体相机节点已停止"
            fi
            cleanup
        fi
        
        sleep 5
    done
}

# 显示使用说明
show_usage() {
    echo "同时启动IMU和立体相机节点脚本"
    echo ""
    echo "用法: $0 [选项]"
    echo ""
    echo "选项:"
    echo "  -h, --help             显示此帮助信息"
    echo "  -d, --device PATH      指定相机设备路径 (默认: /dev/video20)"
    echo "  -f, --fps RATE         指定帧率 (默认: 20.0)"
    echo "  -w, --width WIDTH      指定图像宽度 (默认: 2560)"
    echo "  -H, --height HEIGHT    指定图像高度 (默认: 720)"
    echo "  -s, --save-path PATH   指定图像保存路径 (默认: ./image_data)"
    echo "  -b, --base-dir PATH    指定基础保存目录，将在此目录下创建时间戳子目录"
    echo "  -l, --log-dir PATH     指定日志目录 (默认: ./logs)"
    echo "  -v, --verbose          显示详细输出"
    echo ""
    echo "功能:"
    echo "  - 同时启动IMU和立体相机数据采集节点"
    echo "  - 自动监控节点状态"
    echo "  - 统一管理日志输出"
    echo ""
    echo "输出文件:"
    echo "  - IMU数据: imu_data.csv"
    echo "  - 图像数据: 基础目录/YYYY-MM-DD-HH-MM-SS/ (如果指定了-b参数)"
    echo "  - 图像数据: ./image_data/YYYY-MM-DD-HH-MM-SS/ (默认)"
    echo "  - 日志文件: ./logs/imu.log, ./logs/stereo.log"
    echo ""
    echo "停止节点: 按 Ctrl+C"
}

# 主函数
main() {
    local device_path="/dev/video20"
    local frame_rate="20.0"
    local img_width="2560"
    local img_height="720"
    local save_path="./image_data"
    local verbose=false
    
    # 解析命令行参数
    while [[ $# -gt 0 ]]; do
        case $1 in
            -h|--help)
                show_usage
                exit 0
                ;;
            -d|--device)
                device_path="$2"
                shift 2
                ;;
            -f|--fps)
                frame_rate="$2"
                shift 2
                ;;
            -w|--width)
                img_width="$2"
                shift 2
                ;;
            -H|--height)
                img_height="$2"
                shift 2
                ;;
            -s|--save-path)
                save_path="$2"
                shift 2
                ;;
            -b|--base-dir)
                BASE_SAVE_DIR="$2"
                shift 2
                ;;
            -l|--log-dir)
                LOG_DIR="$2"
                shift 2
                ;;
            -v|--verbose)
                verbose=true
                shift
                ;;
            *)
                print_error "未知参数: $1"
                show_usage
                exit 1
                ;;
        esac
    done
    
    print_info "同时启动IMU和立体相机节点脚本"
    
    # 设置信号处理
    trap cleanup INT TERM
    
    # 检查环境
    check_ros2
    check_build
    check_dependencies
    
    # 创建日志目录
    create_log_dir
    
    # 处理保存路径
    if [ ! -z "$BASE_SAVE_DIR" ]; then
        # 如果指定了基础目录，创建时间戳子目录
        create_timestamp_dir
        if [ $? -ne 0 ]; then
            print_error "无法创建时间戳目录"
            exit 1
        fi
        save_path="$TIMESTAMP_DIR"
        print_info "使用时间戳目录作为保存路径: $save_path"
    fi
    
    # 显示配置信息
    print_info "配置信息："
    print_info "  相机设备: $device_path"
    print_info "  图像分辨率: ${img_width}x${img_height}"
    print_info "  帧率: $frame_rate fps"
    print_info "  图像保存路径: $save_path"
    if [ ! -z "$BASE_SAVE_DIR" ]; then
        print_info "  基础保存目录: $BASE_SAVE_DIR"
        print_info "  时间戳子目录: $TIMESTAMP_DIR"
    fi
    print_info "  日志目录: $LOG_DIR"
    
    if [ "$verbose" = true ]; then
        print_info "详细模式已启用"
    fi
    
    # 启动节点
    start_imu
    start_stereo
    
    # 监控节点状态
    monitor_nodes
}

# 运行主函数
main "$@"



