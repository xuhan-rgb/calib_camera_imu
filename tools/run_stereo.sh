#!/bin/bash

# 立体相机节点启动脚本
# 用于单独启动立体相机数据采集节点

# 设置错误时退出
set -e

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# 打印带颜色的消息（输出到stderr）
print_info() {
    echo -e "${BLUE}[INFO]${NC} $1" >&2
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1" >&2
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1" >&2
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1" >&2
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
    if [ ! -f "stereo_image_read/build/stereo_image_read" ]; then
        print_error "立体相机节点未编译"
        print_info "请先运行 ./build_all.sh 或 ./start.sh 选择选项1进行编译"
        exit 1
    fi
    print_success "立体相机节点编译检查通过"
}

image_width=2560
image_height=720

# 检查相机设备
check_camera() {
    local device_path="/dev/video_nan"
    
    # 检查默认设备
    if [ ! -e "$device_path" ]; then
        print_warning "默认相机设备 $device_path 不存在"
        
        # 尝试查找所有可能的视频设备
        print_info "正在扫描可用的视频设备..."
        
        # 查找所有video设备
        local video_devices=$(find /dev -name "video*" 2>/dev/null | sort)
        
        if [ -n "$video_devices" ]; then
            print_info "找到以下视频设备："
            local found_supported_device=false
            
            for dev in $video_devices; do
                # 检查设备是否支持2560x720分辨率
                if v4l2-ctl -d "$dev" --list-formats-ext 2>/dev/null | grep -q "2560x720"; then
                    print_success "$dev  ✓ 支持2560x720分辨率"
                    if [ "$found_supported_device" = false ]; then
                        device_path="$dev"
                        found_supported_device=true
                        print_info "选择支持2560x720分辨率的设备: $device_path"
                    fi
                else
                    print_warning "$dev  ✗ 不支持2560x720分辨率"
                fi
            done
            
            # 如果没有找到支持2560x720的设备，使用第一个设备
            if [ "$found_supported_device" = false ]; then
                local first_device=$(echo "$video_devices" | head -1)
                if [ -n "$first_device" ]; then
                    print_warning "未找到支持2560x720分辨率的设备，使用第一个可用设备: $first_device"
                    device_path="$first_device"
                fi
            fi
        else
            print_error "未找到任何视频设备"
            print_info "请检查："
            print_info "1. 摄像头是否已正确连接到USB端口"
            print_info "2. 摄像头驱动程序是否已加载 (lsmod | grep uvc)"
            print_info "3. 摄像头权限是否正确 (ls -la /dev/video*)"
            print_info "4. 尝试重新插拔摄像头"
            
            # 检查v4l2内核模块状态
            print_info "视频相关内核模块状态："
            lsmod | grep -E "(uvc|video|v4l)" | head -5
            
            exit 1
        fi
    else
        print_success "相机设备 $device_path 存在"
        
        # 检查该设备是否支持2560x720分辨率
        if v4l2-ctl -d "$device_path" --list-formats-ext 2>/dev/null | grep -q "2560x720"; then
            print_success "设备支持2560x720分辨率"
        else
            print_warning "设备不支持2560x720分辨率"
            print_info "支持的格式："
            v4l2-ctl -d "$device_path" --list-formats-ext 2>/dev/null | head -10
        fi
    fi
    
    # 返回设备路径
    echo "$device_path"
}

# 检查OpenCV
check_opencv() {
    if ! pkg-config --exists opencv4; then
        print_warning "OpenCV4 未找到，尝试检查opencv..."
        if ! pkg-config --exists opencv; then
            print_error "OpenCV 未安装或未正确配置"
            print_info "请安装OpenCV: sudo apt install libopencv-dev"
            exit 1
        fi
    fi
    print_success "OpenCV检查通过"
}

# 显示使用说明
show_usage() {
    echo "立体相机节点启动脚本"
    echo ""
    echo "用法: $0 [选项]"
    echo ""
    echo "选项:"
    echo "  -h, --help             显示此帮助信息"
    echo "  -d, --device PATH      指定相机设备路径 (默认: /dev/video20)"
    echo "  -f, --fps RATE         指定帧率 (默认: 20.0)"
    echo "  -w, --width WIDTH      指定图像宽度 (默认: 2560)"
    echo "  -H, --height HEIGHT    指定图像高度 (默认: 720)"
    echo "  -s, --save-path PATH   指定保存路径 (默认: ./image_data)"
    echo "  -n, --no-auto-save     禁用自动保存"
    echo "  -v, --verbose          显示详细输出"
    echo ""
    echo "功能:"
    echo "  - 启动立体相机数据采集节点"
    echo "  - 自动分割左右图像并保存"
    echo "  - 支持多种相机参数配置"
    echo ""
    echo "输出格式:"
    echo "  - 左图像: ./image_data/YYYY-MM-DD-HH-MM-SS/cam0/data/"
    echo "  - 右图像: ./image_data/YYYY-MM-DD-HH-MM-SS/cam1/data/"
    echo "  - 文件格式: PNG (灰度图像)"
    echo "  - 命名格式: 纳秒时间戳.png"
    echo ""
    echo "停止节点: 按 Ctrl+C"
}

# 监控和重启函数
monitor_and_restart() {
    local cmd="$1"
    local max_restarts=10
    local restart_count=0
    
    while [ $restart_count -lt $max_restarts ]; do
        print_info "启动立体相机节点 (尝试 $((restart_count + 1))/$max_restarts)..."
        
        # 在后台运行命令并捕获输出
        local log_file="/tmp/stereo_camera_$(date +%s).log"
        eval "$cmd" > "$log_file" 2>&1 &
        local pid=$!
        
        print_info "节点PID: $pid, 日志文件: $log_file"
        
        # 监控输出
        while kill -0 "$pid" 2>/dev/null; do
            # 检查日志文件中是否有捕获帧失败的警告
            if grep -q "\[WARN\] \[.*\] \[stereo_image_capture_node\]: Failed to capture frame" "$log_file"; then
                print_warning "检测到捕获帧失败，准备重启节点..."
                kill "$pid" 2>/dev/null
                sleep 2
                break
            fi
            sleep 1
        done
        
        # 等待进程结束
        wait "$pid" 2>/dev/null
        local exit_code=$?
        
        # 检查是否是正常退出（被监控检测到错误）
        if [ $exit_code -eq 0 ] || [ $exit_code -eq 143 ]; then
            print_info "节点正常退出，退出码: $exit_code"
            break
        else
            print_warning "节点异常退出，退出码: $exit_code"
            restart_count=$((restart_count + 1))
            
            if [ $restart_count -ge $max_restarts ]; then
                print_error "达到最大重启次数 ($max_restarts)，停止尝试"
                break
            fi
            
            print_info "等待 3 秒后重启..."
            sleep 3
        fi
    done
    
    # 清理日志文件
    rm -f "$log_file"
}

# 主函数
main() {
    local device_path="/dev/video20"
    local frame_rate="20.0"
    local img_width="2560"
    local img_height="720"
    local save_path="./tmp"
    local auto_save="true"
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
            -n|--no-auto-save)
                auto_save="false"
                shift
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
    
    print_info "立体相机节点启动脚本"
    
    # 检查环境
    check_ros2
    check_build
    device_path=$(check_camera)
    check_opencv

    # 判断 tmp 是否为绝对路径
    echo "====================${save_path}==========="
    if [[ "$save_path" = /* ]]; then
        # 已经是绝对路径
        save_path="$save_path"
    else
        # 相对路径，拼接上当前工作目录
        save_path="$(pwd)/$save_path"
    fi

    
    # 显示配置信息
    print_info "相机配置："
    print_info "  设备路径: $device_path"
    print_info "  分辨率: ${img_width}x${img_height}"
    print_info "  帧率: $frame_rate fps"
    print_info "  保存路径: $save_path"
    print_info "  自动保存: $auto_save"
    
    if [ "$verbose" = true ]; then
        print_info "详细模式已启用"
    fi
    
    print_warning "按 Ctrl+C 停止节点"
    echo ""
    
    # 切换到立体相机节点目录并启动
    cd stereo_image_read/build
    
    # 构建启动命令
    local cmd="./stereo_image_read"
    cmd="$cmd --ros-args"
    cmd="$cmd -p device_path:=$device_path"
    cmd="$cmd -p frame_rate:=$frame_rate"
    cmd="$cmd -p image_width:=$img_width"
    cmd="$cmd -p image_height:=$img_height"
    cmd="$cmd -p save_path:=$save_path"
    cmd="$cmd -p auto_save:=$auto_save"
    
    if [ "$verbose" = true ]; then
        # 详细模式：显示更多调试信息
        RCLCPP_LOG_LEVEL=DEBUG $cmd
    else
        # 普通模式
        echo $cmd
        $cmd
    fi
}

# 捕获中断信号
trap 'print_info "正在停止立体相机节点..."; exit 0' INT

# 运行主函数
main "$@"
