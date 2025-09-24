#!/bin/bash

# IMU自动标定脚本
# 基于README.md中的标定流程
# Author: Auto-generated
# Date: 2025-09-15

set -e

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# 日志函数
log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

# 确保宿主机缓存所需源码，提供给容器复用
ensure_host_repo() {
    local repo_name=$1
    local repo_url=$2
    local dest_dir=$3

    if [ -d "$dest_dir" ] && ls "$dest_dir" >/dev/null 2>&1; then
        return 0
    fi

    if ! command -v git >/dev/null 2>&1; then
        log_warn "宿主机缺少 git，无法提前获取 $repo_name"
        return 1
    fi

    mkdir -p "$(dirname "$dest_dir")"
    rm -rf "$dest_dir"

    local attempt=1
    while [ $attempt -le $MAX_GIT_RETRIES ]; do
        if git clone "$repo_url" "$dest_dir"; then
            log_info "宿主机已缓存 $repo_name 源码"
            return 0
        fi
        log_warn "宿主机克隆 $repo_name 失败，重试 $attempt/$MAX_GIT_RETRIES..."
        attempt=$((attempt + 1))
        if [ $attempt -le $MAX_GIT_RETRIES ]; then
            sleep 5
        fi
    done

    log_warn "宿主机无法获取 $repo_name，将在容器内尝试git clone"
    return 1
}

# 如果本地已有 code_utils / imu_utils，则尝试复制到容器内复用，成功时返回 0
copy_local_sources_to_container() {
    local container_name=$1
    local code_src=""
    local imu_src=""

    local candidates_code=("$HOME/catkin_ws/src/code_utils" "$HOST_CODE_CACHE")
    local candidates_imu=("$HOME/catkin_ws/src/imu_utils" "$HOST_IMU_CACHE")

    for path in "${candidates_code[@]}"; do
        if [ -d "$path" ] && ls "$path" >/dev/null 2>&1; then
            code_src="$path"
            break
        fi
    done

    for path in "${candidates_imu[@]}"; do
        if [ -d "$path" ] && ls "$path" >/dev/null 2>&1; then
            imu_src="$path"
            break
        fi
    done

    if [ -z "$code_src" ]; then
        ensure_host_repo "code_utils" "$CODE_UTILS_REPO_VALUE" "$HOST_CODE_CACHE" || true
        if [ -d "$HOST_CODE_CACHE" ] && ls "$HOST_CODE_CACHE" >/dev/null 2>&1; then
            code_src="$HOST_CODE_CACHE"
        fi
    fi

    if [ -z "$imu_src" ]; then
        ensure_host_repo "imu_utils" "$IMU_UTILS_REPO_VALUE" "$HOST_IMU_CACHE" || true
        if [ -d "$HOST_IMU_CACHE" ] && ls "$HOST_IMU_CACHE" >/dev/null 2>&1; then
            imu_src="$HOST_IMU_CACHE"
        fi
    fi

    local copied=true

    if [ -n "$code_src" ]; then
        if ! docker cp "$code_src" "${container_name}:/tmp/code_utils_local"; then
            log_warn "复制code_utils失败，将回退到git clone"
            docker exec "$container_name" rm -rf /tmp/code_utils_local >/dev/null 2>&1 || true
            copied=false
        fi
    else
        log_warn "宿主机缺少 code_utils 源码"
        copied=false
    fi

    if [ -n "$imu_src" ]; then
        if ! docker cp "$imu_src" "${container_name}:/tmp/imu_utils_local"; then
            log_warn "复制imu_utils失败，将回退到git clone"
            docker exec "$container_name" rm -rf /tmp/imu_utils_local >/dev/null 2>&1 || true
            copied=false
        fi
    else
        log_warn "宿主机缺少 imu_utils 源码"
        copied=false
    fi

    if [ "$copied" = true ]; then
        export USE_LOCAL_SOURCES=true
        return 0
    fi

    unset USE_LOCAL_SOURCES
    return 1
}

# 项目根目录
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CODE_UTILS_REPO_VALUE="https://github.com/gaowenliang/code_utils.git"
IMU_UTILS_REPO_VALUE="https://github.com/gaowenliang/imu_utils.git"
HOST_CODE_CACHE="/tmp/code_utils_local"
HOST_IMU_CACHE="/tmp/imu_utils_local"

# 根据rosbag info 计算IMU频率
compute_imu_rate_from_bag() {
    local bag_file="$1"
    local topic="$2"
    local python_bin=""
    if command -v python3 >/dev/null 2>&1; then
        python_bin=python3
    elif command -v python >/dev/null 2>&1; then
        python_bin=python
    else
        log_warn "未找到可用的 python 解释器，无法计算 IMU 频率" >&2
        echo ""
        return 1
    fi

    if ! command -v rosbag >/dev/null 2>&1; then
        log_warn "未找到 rosbag 命令，无法计算 IMU 频率" >&2
        echo ""
        return 1
    fi

    log_info "计算IMU频率中… bag: $bag_file, topic: $topic (rosbag info --yaml)" >&2

    local rate
    rate=$($python_bin - "$bag_file" "$topic" <<'PY'
import sys
import subprocess

if len(sys.argv) < 3:
    sys.exit(1)

bag_path = sys.argv[1]
topic = sys.argv[2]

try:
    info_yaml = subprocess.check_output(["rosbag", "info", "--yaml", bag_path], text=True)
except Exception:
    sys.exit(2)

duration = None
current_topic = None
messages = None

for raw_line in info_yaml.splitlines():
    line = raw_line.strip()
    if line.startswith("duration:"):
        try:
            duration = float(line.split(":", 1)[1].strip())
        except Exception:
            duration = None
    elif line.startswith("- topic:"):
        current_topic = line.split(":", 1)[1].strip()
    elif line.startswith("topic:"):
        current_topic = line.split(":", 1)[1].strip()
    elif line.startswith("messages:") and current_topic == topic:
        try:
            messages = int(line.split(":", 1)[1].strip())
        except Exception:
            messages = None

if duration and duration > 0 and messages and messages > 0:
    rate = messages / duration
    print(f"{rate:.6f}")
else:
    print("0")
PY
)

    local status=$?
    if [ $status -ne 0 ] || [ -z "$rate" ]; then
        log_warn "IMU频率计算失败 (status=$status)，结果为空" >&2
        echo ""
        return $status
    fi

    log_info "IMU频率计算完成: ${rate} Hz" >&2
    echo "$rate"
    return 0
}

# 配置变量
WORKSPACE_DIR="$HOME/catkin_ws"
MAX_GIT_RETRIES=3
IMU_TOPIC="/imu/data_raw"
IMU_BAG_RATE=""
IMU_BAG_RATE_INT=""

# 配置Docker参数
DOCKER_CONTAINER_NAME="kalibr"
DOCKER_IMAGE_NAME="kalibr:v1.0"
USER_SPECIFIED_DOCKER_IMAGE=false
KALIBR_IMAGE_SELECTED=false

select_kalibr_docker_image() {
    if [[ $KALIBR_IMAGE_SELECTED == true ]]; then
        return
    fi

    if ! command -v docker >/dev/null 2>&1; then
        log_error "未检测到 docker 命令，请先安装 Docker 或移除 --use-docker 选项"
        exit 1
    fi

    if [[ $USER_SPECIFIED_DOCKER_IMAGE == true ]]; then
        log_info "已通过 --docker-image 指定默认镜像: $DOCKER_IMAGE_NAME"
    fi

    local docker_output=""
    if ! docker_output=$(docker images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null); then
        log_warn "无法列出本地 Docker 镜像，继续使用: $DOCKER_IMAGE_NAME"
        KALIBR_IMAGE_SELECTED=true
        return
    fi

    local -a candidates=()
    local line=""
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        [[ "$line" == "<none>:<none>" ]] && continue
        if [[ "$line" == *kalibr* || "$line" == *Kalibr* ]]; then
            candidates+=("$line")
        fi
    done <<< "$docker_output"

    if [[ ${#candidates[@]} -gt 0 ]]; then
        local -A seen=()
        local -a unique=()
        local image=""
        for image in "${candidates[@]}"; do
            if [[ -z "${seen[$image]:-}" ]]; then
                unique+=("$image")
                seen[$image]=1
            fi
        done
        candidates=("${unique[@]}")
    fi

    local has_default=false
    local image=""
    for image in "${candidates[@]}"; do
        if [[ "$image" == "$DOCKER_IMAGE_NAME" ]]; then
            has_default=true
            break
        fi
    done

    if [[ $has_default == false && -n "$DOCKER_IMAGE_NAME" ]]; then
        candidates=("$DOCKER_IMAGE_NAME" "${candidates[@]}")
    fi

    if [[ ${#candidates[@]} -eq 0 ]]; then
        log_info "未找到包含 kalibr 的本地镜像，使用: $DOCKER_IMAGE_NAME"
        KALIBR_IMAGE_SELECTED=true
        return
    fi

    if [[ ! -t 0 || ! -t 1 ]]; then
        log_info "检测到非交互式环境，使用镜像: $DOCKER_IMAGE_NAME"
        KALIBR_IMAGE_SELECTED=true
        return
    fi

    log_info "检测到以下包含 kalibr 的 Docker 镜像："
    local i=0
    for ((i = 0; i < ${#candidates[@]}; i++)); do
        local idx=$((i + 1))
        local mark=""
        if [[ "${candidates[$i]}" == "$DOCKER_IMAGE_NAME" ]]; then
            mark="(默认)"
        fi
        printf '  [%d] %s %s\n' "$idx" "${candidates[$i]}" "$mark"
    done

    local selection=""
    while true; do
        read -r -p "输入序号选择镜像 (回车保留 ${DOCKER_IMAGE_NAME}): " selection || true
        if [[ -z "$selection" ]]; then
            break
        elif [[ "$selection" =~ ^[0-9]+$ ]] && (( selection >= 1 && selection <= ${#candidates[@]} )); then
            DOCKER_IMAGE_NAME="${candidates[$((selection - 1))]}"
            break
        else
            log_warn "输入无效，请重新输入"
        fi
    done

    log_info "已选择镜像: $DOCKER_IMAGE_NAME"
    KALIBR_IMAGE_SELECTED=true
}

# 检查Docker是否运行
check_docker() {
    log_info "检查Docker环境..."
    if ! docker ps >/dev/null 2>&1; then
        log_error "Docker未运行或权限不足"
        return 1
    fi

    log_info "检查容器: $DOCKER_CONTAINER_NAME"

    # 检查容器是否存在（运行中或已停止）
    if docker ps -a --format "{{.Names}}" | grep -q "^${DOCKER_CONTAINER_NAME}$"; then
        # 容器存在，检查是否在运行
        if docker ps --format "{{.Names}}" | grep -q "^${DOCKER_CONTAINER_NAME}$"; then
            log_success "Docker容器 $DOCKER_CONTAINER_NAME 正在运行"
        else
            log_info "启动已存在的Docker容器: $DOCKER_CONTAINER_NAME"
            if docker start "$DOCKER_CONTAINER_NAME"; then
                log_success "Docker容器启动成功"
            else
                log_error "无法启动Docker容器"
                return 1
            fi
        fi
    else
        # 容器不存在，创建新容器
        log_info "创建新的Docker容器: $DOCKER_CONTAINER_NAME"
        log_info "使用镜像: $DOCKER_IMAGE_NAME"

        # 检查镜像是否存在
        if ! docker images --format "{{.Repository}}:{{.Tag}}" | grep -q "^${DOCKER_IMAGE_NAME}$"; then
            log_warn "Docker镜像 $DOCKER_IMAGE_NAME 不存在，尝试拉取..."
            if ! docker pull "$DOCKER_IMAGE_NAME"; then
                log_error "无法拉取Docker镜像: $DOCKER_IMAGE_NAME"
                log_error "请确保镜像存在或手动构建"
                return 1
            fi
        fi

        # 创建并启动容器（使用完整的配置）
        log_info "使用完整网络和设备配置创建容器..."
        if docker run -it \
            --privileged \
            --network host \
            -e DISPLAY="$DISPLAY" \
            -v /tmp/.X11-unix:/tmp/.X11-unix \
            -v /dev:/dev \
            --name "$DOCKER_CONTAINER_NAME" \
            -d "$DOCKER_IMAGE_NAME" /bin/bash; then
            log_success "Docker容器创建并启动成功"
        else
            log_error "无法创建Docker容器"
            return 1
        fi
    fi

    log_success "Docker环境检查完成"
}

# 检查是否为ROS2 bag格式
is_ros2_bag() {
    local bag_path=$1

    # ROS2 bag是目录格式，包含metadata.yaml文件
    if [ -d "$bag_path" ] && [ -f "$bag_path/metadata.yaml" ]; then
        return 0  # 是ROS2 bag
    fi

    # 检查是否包含ROS2特有的文件
    if [ -d "$bag_path" ] && ([ -f "$bag_path/metadata.yaml" ] || ls "$bag_path"/*.db3 >/dev/null 2>&1); then
        return 0  # 是ROS2 bag
    fi

    return 1  # 不是ROS2 bag
}

# 转换ROS2 bag到ROS1格式
convert_ros2_bag() {
    local ros2_bag_dir=$1
    local output_bag=$2

    if is_ros2_bag "$ros2_bag_dir"; then
        log_info "检测到ROS2 bag格式，转换为ROS1格式..."

        # 检查rosbags工具
        if ! python3 -c "import rosbags" &> /dev/null; then
            log_warn "rosbags工具未找到，尝试安装..."
            if command -v pip3 &> /dev/null; then
                log_info "正在安装rosbags..."
                pip3 install rosbags || {
                    log_error "无法安装rosbags，请手动安装: pip3 install rosbags"
                    return 1
                }
            else
                log_error "pip3未找到，请手动安装rosbags: pip3 install rosbags"
                return 1
            fi
        fi

        # 执行转换
        log_info "正在转换ROS2 bag: $ros2_bag_dir"
        log_info "包含话题: $IMU_TOPIC"

        # 检查默认输出文件是否已存在
        local default_output="${ros2_bag_dir%/}.bag"

        if [ -f "$default_output" ]; then
            log_warn "转换后的bag文件已存在: $default_output"

            # 如果目标文件和默认输出不同，直接复制/移动现有文件
            if [ "$default_output" != "$output_bag" ]; then
                log_info "使用现有的转换文件，复制到目标位置..."
                # 确保目标目录存在
                mkdir -p "$(dirname "$output_bag")"
                if cp "$default_output" "$output_bag"; then
                    log_success "ROS2 bag转换完成 (使用现有文件): $output_bag"
                    return 0
                else
                    log_error "无法复制转换后的bag文件"
                    return 1
                fi
            else
                log_success "ROS2 bag转换完成 (使用现有文件): $output_bag"
                return 0
            fi
        fi

        

        # 执行实际转换
        echo "Debug: Converting ROS2 bag to ROS1 format..."
        echo "Debug: Source bag directory: $ros2_bag_dir"
        echo "Debug: IMU topic: $IMU_TOPIC"
        echo "Debug: Output bag file: $output_bag"

        # 如果目标文件已存在，先删除它
        if [ -f "$output_bag" ]; then
            echo "Debug: Removing existing output file: $output_bag"
            rm -f "$output_bag"
        fi
        
        echo $PWD

        # 检查Python版本是否>=3.10
        echo "Debug: Checking Python version requirement (>=3.10)..."
        python_version=$(python3 -c "import sys; print(f'{sys.version_info.major}.{sys.version_info.minor}')")
        required_version="3.10"

        if python3 -c "import sys; exit(0 if sys.version_info >= (3, 10) else 1)"; then
            echo "Debug: Python version check passed: $python_version >= $required_version"
        else
            log_error "Python版本不满足要求: 当前版本 $python_version < 要求版本 $required_version"
            log_error "请升级Python到3.10或更高版本"
            return 1
        fi

        echo "Debug: Running command: python3 -m rosbags.convert --src \"$ros2_bag_dir\" --dst \"$output_bag\" --include-topic \"$IMU_TOPIC\""

        if python3 -m rosbags.convert --src "$ros2_bag_dir" --dst "$output_bag" --include-topic "$IMU_TOPIC"; then
            echo "Debug: Rosbag conversion completed successfully"
            # 检查输出文件是否存在
            if [ -f "$output_bag" ]; then
                log_success "ROS2 bag转换完成: $output_bag"
                return 0
            else
                log_error "转换后的bag文件未找到: $output_bag"
                return 1
            fi
        else
            log_error "ROS2 bag转换失败"
            return 1
        fi
    else
        log_info "输入不是ROS2 bag格式，无需转换"
        return 1
    fi
}


# 解析标定结果
parse_calibration_results() {
    local output_dir=$1

    log_info "解析标定结果..."

    local result_file="$output_dir/A3_imu_param.yaml"

    if [ ! -f "$result_file" ]; then
        log_error "标定结果文件不存在：$result_file"
        return 1
    fi

    log_success "标定结果："
    echo "================================"
    cat "$result_file"
    echo "================================"

    # 提取关键参数
    log_info "提取关键参数："
    if [ -n "$IMU_BAG_RATE" ]; then
        echo "estimated_rate_hz: $IMU_BAG_RATE"
    fi
    echo "gyroscope_noise_density: $(grep -A1 'gyroscope_noise_density:' $result_file | tail -1 | awk '{print $2}' || echo 'N/A')"
    echo "accelerometer_noise_density: $(grep -A1 'accelerometer_noise_density:' $result_file | tail -1 | awk '{print $2}' || echo 'N/A')"
    echo "gyroscope_random_walk: $(grep -A1 'gyroscope_random_walk:' $result_file | tail -1 | awk '{print $2}' || echo 'N/A')"
    echo "accelerometer_random_walk: $(grep -A1 'accelerometer_random_walk:' $result_file | tail -1 | awk '{print $2}' || echo 'N/A')"
    echo "g_value: 9.80665"
}

generate_kalibr_yaml() {
    local output_dir=$1
    local source_file="$output_dir/A3_imu_param.yaml"
    local kalibr_file="$output_dir/imu.yaml"
    local converter_script="$SCRIPT_DIR/tools/convert_imu_params.py"

    if [ ! -f "$source_file" ]; then
        log_warn "未找到标定结果文件，跳过 Kalibr imu.yaml 生成"
        return 0
    fi

    if [ ! -f "$converter_script" ]; then
        log_warn "缺少转换脚本 $converter_script，跳过 Kalibr imu.yaml 生成"
        return 0
    fi

    if ! command -v python3 >/dev/null 2>&1; then
        log_warn "未检测到 python3，跳过 Kalibr imu.yaml 生成"
        return 0
    fi

    local rate_hz
    if [ -n "$IMU_BAG_RATE_INT" ]; then
        rate_hz="$IMU_BAG_RATE_INT"
    else
        rate_hz=200
    fi

    log_info "生成 Kalibr 格式 IMU 参数 (rate=${IMU_BAG_RATE:-$rate_hz} Hz, topic=${IMU_TOPIC})..."

    if python3 "$converter_script" "$source_file" "$kalibr_file" --rate "$rate_hz" --topic "$IMU_TOPIC" --axis avg >/tmp/imu_convert.log 2>&1; then
        log_success "Kalibr imu.yaml 已生成：$kalibr_file"
        if [ -f "$kalibr_file" ]; then
            log_info "Kalibr 参数预览："
            cat "$kalibr_file"
        fi

        local mirrored_path="$SCRIPT_DIR/imu_calibration_results/imu.yaml"
        if [ "$kalibr_file" != "$mirrored_path" ]; then
            mkdir -p "$(dirname "$mirrored_path")"
            cp "$kalibr_file" "$mirrored_path" 2>/dev/null || true
        fi
    else
        log_warn "Kalibr imu.yaml 生成失败，详情见 /tmp/imu_convert.log"
    fi
}

# 使用Docker执行标定（完整流程）
run_calibration_docker() {
    local bag_file=$1
    local output_dir=$2

    log_info "使用Docker执行完整标定流程..."

    # 检查bag文件是否存在
    if [ ! -f "$bag_file" ]; then
        log_error "Bag文件不存在：$bag_file"
        return 1
    fi

    # 检查容器是否运行
    if ! docker ps --format "{{.Names}}" | grep -q "^${DOCKER_CONTAINER_NAME}$"; then
        log_error "Docker容器 $DOCKER_CONTAINER_NAME 未运行"
        return 1
    fi

    # 复制bag文件到容器
    log_info "复制bag文件到Docker容器..."
    if ! docker cp "$bag_file" "${DOCKER_CONTAINER_NAME}:/tmp/"; then
        log_error "无法复制bag文件到Docker容器"
        return 1
    fi

    # 检查是否需要复制本地的源码到容器（避免网络问题）
    copy_local_sources_to_container "$DOCKER_CONTAINER_NAME" || true

    local bag_name=$(basename "$bag_file")
    log_info "开始Docker容器内完整标定流程，bag文件: $bag_name"

    # 创建完整的Docker内部脚本
    cat > /tmp/docker_calibration_script.sh << DOCKER_SCRIPT
#!/bin/bash
set -e

# 设置环境变量
export DEBIAN_FRONTEND=noninteractive

# 传递宿主机的参数
IMU_TOPIC="$IMU_TOPIC"
BAG_FILE_PARAM="\$1"
USE_LOCAL_SOURCES="$USE_LOCAL_SOURCES"
CODE_UTILS_REPO_VALUE="https://github.com/gaowenliang/code_utils.git"
IMU_UTILS_REPO_VALUE="https://github.com/gaowenliang/imu_utils.git"
MAX_GIT_RETRIES=${MAX_GIT_RETRIES}

# 如果环境变量未传递，但检测到宿主机拷贝的源码，则自动启用本地源码
if [ -z "\$USE_LOCAL_SOURCES" ] && [ -d /tmp/code_utils_local ] && [ -d /tmp/imu_utils_local ]; then
    echo "检测到容器内的本地源码缓存，优先使用它们"
    USE_LOCAL_SOURCES=true
fi

clone_or_prepare_repo() {
    local repo_name="\$1"
    local repo_url="\$2"
    local local_cache="\$3"
    local required="\${4:-false}"

    echo "准备\$repo_name..."
    echo "  远程: \$repo_url"
    echo "  本地缓存: \$local_cache"
    echo "  必需: \$required"

    if [ -d "\$repo_name" ]; then
        echo "\$repo_name 已存在，跳过获取"
        return 0
    fi

    if [ "\$USE_LOCAL_SOURCES" = "true" ] && [ -d "\$local_cache" ]; then
        echo "使用本地\$repo_name源码..."
        cp -r "\$local_cache" "\$repo_name"
        return 0
    fi

    if [[ ! "\$repo_url" =~ ^(https?|git@|ssh://) ]]; then
        echo "警告：\$repo_name 未提供合法的远程仓库地址: \$repo_url"
        if [ "\$required" = "true" ]; then
            echo "错误：\$repo_name 缺少远程仓库，无法继续"
            exit 1
        fi
        return 1
    fi

    echo "从网络克隆\$repo_name..."
    local attempt=1
    while [ \$attempt -le \$MAX_GIT_RETRIES ]; do
        if git clone "\$repo_url" "\$repo_name"; then
            echo "\$repo_name 克隆成功"
            return 0
        fi
        echo "克隆失败，重试 \$attempt/\$MAX_GIT_RETRIES..."
        attempt=\$((attempt + 1))
        if [ \$attempt -le \$MAX_GIT_RETRIES ]; then
            sleep 5
        fi
    done

    if [ "\$required" = "true" ]; then
        echo "错误：\$repo_name 获取失败，无法继续"
        exit 1
    else
        echo "警告：\$repo_name 获取失败，可能影响编译"
        mkdir -p "\$repo_name"
    fi
}

# 自动检测并加载ROS环境（需在安装依赖前确定发行版）
echo "自动检测ROS环境..."
ROS_VERSIONS=("kinetic" "melodic" "noetic" "humble" "galactic" "foxy")
ROS_SETUP_FILE=""
DETECTED_ROS_DISTRO=""

for version in "\${ROS_VERSIONS[@]}"; do
    if [ -f "/opt/ros/\$version/setup.bash" ]; then
        ROS_SETUP_FILE="/opt/ros/\$version/setup.bash"
        DETECTED_ROS_DISTRO="\$version"
        break
    fi
done

if [ -z "\$ROS_SETUP_FILE" ]; then
    echo "错误：未找到任何ROS环境"
    echo "检查可用的ROS版本："
    ls -la /opt/ros/ 2>/dev/null || echo "无ROS安装"
    exit 1
fi

echo "找到ROS环境: \$DETECTED_ROS_DISTRO"
source "\$ROS_SETUP_FILE"
export ROS_DISTRO="\$DETECTED_ROS_DISTRO"
echo "ROS \$ROS_DISTRO 环境已加载"

# 检查网络连接
echo "检查网络连接..."
if ! ping -c 1 8.8.8.8 >/dev/null 2>&1; then
    echo "警告：网络连接测试失败，但继续尝试..."
    echo "使用--network host配置，应该能访问宿主机网络"
fi

# 更新包管理器（如果需要）
if [ ! -f "/tmp/.apt_updated" ]; then
    echo "更新包管理器..."
    # 设置超时，避免长时间卡住
    timeout 300 apt-get update || {
        echo "警告：apt-get update 失败或超时，尝试继续..."
        # 尝试使用镜像源
        echo "尝试使用国内镜像源..."
        sed -i 's/archive.ubuntu.com/mirrors.tuna.tsinghua.edu.cn/g' /etc/apt/sources.list
        sed -i 's/security.ubuntu.com/mirrors.tuna.tsinghua.edu.cn/g' /etc/apt/sources.list
        timeout 300 apt-get update || {
            echo "错误：无法更新包管理器，请检查网络连接"
            exit 1
        }
    }
    touch /tmp/.apt_updated
fi

# 安装基础依赖（如果需要）
if [ ! -f "/tmp/.deps_installed" ]; then
    echo "安装基础依赖..."
    # 先安装核心依赖
    apt-get install -y \
        git \
        cmake \
        build-essential \
        libdw-dev \
        libeigen3-dev \
        libopencv-dev || {
        echo "警告：部分依赖安装失败，尝试继续..."
    }

    # 根据ROS版本安装相应的工具
    if [ "\$DETECTED_ROS_DISTRO" = "kinetic" ] || [ "\$DETECTED_ROS_DISTRO" = "melodic" ]; then
        echo "为ROS1 (\$DETECTED_ROS_DISTRO) 安装python-catkin-tools..."
        apt-get install -y python-catkin-tools python-rosdep || {
            echo "警告：ROS1工具安装失败，使用基础编译方式..."
            export USE_BASIC_BUILD=1
        }
    else
        echo "为ROS2/新版本 (\$DETECTED_ROS_DISTRO) 安装python3-catkin-tools..."
        apt-get install -y python3-catkin-tools python3-rosdep || {
            echo "警告：ROS工具安装失败，使用基础编译方式..."
            export USE_BASIC_BUILD=1
        }
    fi

    touch /tmp/.deps_installed
fi

# 初始化rosdep（如果需要）
if [ ! -f /etc/ros/rosdep/sources.list.d/20-default.list ]; then
    rosdep init || true
    rosdep update || true
fi

# 创建工作空间
WORKSPACE_DIR="/root/catkin_ws"
mkdir -p "$WORKSPACE_DIR/src"
cd "$WORKSPACE_DIR"

# 初始化catkin工作空间（兼容不同ROS版本）
if [ ! -f "\$WORKSPACE_DIR/src/CMakeLists.txt" ]; then
    echo "初始化catkin工作空间..."
    cd "\$WORKSPACE_DIR"
    if command -v catkin_init_workspace >/dev/null 2>&1; then
        catkin_init_workspace src
    else
        echo "catkin_init_workspace不可用，手动创建CMakeLists.txt..."
        cd src
        if [ ! -f "CMakeLists.txt" ]; then
            ln -s /opt/ros/\$ROS_DISTRO/share/catkin/cmake/toplevel.cmake CMakeLists.txt
        fi
        cd ..
    fi
fi

# 获取必要的包（优先使用本地源码）
cd "\$WORKSPACE_DIR/src"

# 配置git以处理网络问题
git config --global http.sslVerify false
git config --global http.postBuffer 1048576000

echo "======================"
echo clone_or_prepare_repo "code_utils" "\$CODE_UTILS_REPO_VALUE" "/tmp/code_utils_local" false

clone_or_prepare_repo "code_utils" "\$CODE_UTILS_REPO_VALUE" "/tmp/code_utils_local" false
clone_or_prepare_repo "imu_utils" "\$IMU_UTILS_REPO_VALUE" "/tmp/imu_utils_local" true

# 安装ROS依赖（如果rosdep可用）
cd "\$WORKSPACE_DIR"
if command -v rosdep >/dev/null 2>&1; then
    echo "使用rosdep安装依赖..."
    rosdep install --from-paths src --ignore-src -r -y || echo "rosdep安装完成（部分可能失败）"
else
    echo "rosdep不可用，跳过依赖安装"
fi

# 编译工作空间（按依赖顺序）
echo "编译catkin工作空间..."
if [ "\$USE_BASIC_BUILD" = "1" ]; then
    echo "使用基础编译方式..."
    # 手动编译每个包（按依赖顺序）
    cd "\$WORKSPACE_DIR/src/code_utils"
    mkdir -p build && cd build
    cmake .. && make -j\$(nproc)

    cd "\$WORKSPACE_DIR/src/imu_utils"
    mkdir -p build && cd build
    cmake .. && make -j\$(nproc)

    # 手动设置环境
    export LD_LIBRARY_PATH="\$WORKSPACE_DIR/src/code_utils/build:\$WORKSPACE_DIR/src/imu_utils/build:\$LD_LIBRARY_PATH"
    export PATH="\$WORKSPACE_DIR/src/imu_utils/build:\$PATH"
else
    cd "\$WORKSPACE_DIR"

    # 先单独编译code_utils（使用CATKIN_WHITELIST_PACKAGES确保只编译指定包）
    echo "第一步：编译code_utils..."
    if catkin_make -DCATKIN_WHITELIST_PACKAGES="code_utils"; then
        echo "code_utils编译成功"
    else
        echo "code_utils编译失败，尝试基础编译..."
        export USE_BASIC_BUILD=1
        cd "\$WORKSPACE_DIR/src/code_utils"
        mkdir -p build && cd build
        if cmake .. && make -j\$(nproc); then
            echo "code_utils基础编译成功"
        else
            echo "错误：code_utils编译失败，无法继续"
            exit 1
        fi
        cd "\$WORKSPACE_DIR"
    fi

    # 然后编译imu_utils
    if [ "\$USE_BASIC_BUILD" != "1" ]; then
        echo "第二步：编译imu_utils..."
        if catkin_make -DCATKIN_WHITELIST_PACKAGES="code_utils;imu_utils"; then
            echo "imu_utils编译成功"
        else
            echo "imu_utils编译失败，尝试基础编译..."
            export USE_BASIC_BUILD=1
            cd "\$WORKSPACE_DIR/src/imu_utils"
            mkdir -p build && cd build
            if cmake .. && make -j\$(nproc); then
                echo "imu_utils基础编译成功"
                export LD_LIBRARY_PATH="\$WORKSPACE_DIR/src/code_utils/build:\$WORKSPACE_DIR/src/imu_utils/build:\$LD_LIBRARY_PATH"
                export PATH="\$WORKSPACE_DIR/src/imu_utils/build:\$PATH"
            else
                echo "错误：imu_utils编译失败，无法继续"
                exit 1
            fi
            cd "\$WORKSPACE_DIR"
        fi
    else
        # 基础编译fallback for imu_utils
        echo "第二步：使用基础编译imu_utils..."
        cd "\$WORKSPACE_DIR/src/imu_utils"
        mkdir -p build && cd build
        if cmake .. && make -j\$(nproc); then
            echo "imu_utils基础编译成功"
            export LD_LIBRARY_PATH="\$WORKSPACE_DIR/src/code_utils/build:\$WORKSPACE_DIR/src/imu_utils/build:\$LD_LIBRARY_PATH"
            export PATH="\$WORKSPACE_DIR/src/imu_utils/build:\$PATH"
        else
            echo "错误：imu_utils编译失败，无法继续"
            exit 1
        fi
        cd "\$WORKSPACE_DIR"
    fi

    # 最后编译整个工作空间确保所有依赖正确
    if [ "\$USE_BASIC_BUILD" != "1" ]; then
        echo "第三步：完整编译工作空间..."
        # 移除whitelist限制，编译整个工作空间
        unset CATKIN_WHITELIST_PACKAGES
        catkin_make || echo "完整编译有警告，但核心包已编译"
    fi
fi

# Source工作空间（如果可用）
if [ "\$USE_BASIC_BUILD" != "1" ]; then
    cd "\$WORKSPACE_DIR"
    if [ -f "devel/setup.bash" ]; then
        source devel/setup.bash || echo "警告：无法source工作空间"
        echo "ROS工作空间已source，当前ROS_PACKAGE_PATH: \$ROS_PACKAGE_PATH"
    else
        echo "警告：devel/setup.bash不存在，使用基础编译模式"
        export USE_BASIC_BUILD=1
    fi
fi

# 验证编译结果
echo "验证编译结果..."
if [ "\$USE_BASIC_BUILD" = "1" ]; then
    # 基础编译模式验证
    if [ ! -f "\$WORKSPACE_DIR/src/code_utils/build/libcode_utils.so" ] && [ ! -f "\$WORKSPACE_DIR/src/code_utils/build/libcode_utils.a" ]; then
        echo "警告：code_utils库文件未找到，但尝试继续..."
    else
        echo "code_utils库验证成功"
    fi

    if [ ! -f "\$WORKSPACE_DIR/src/imu_utils/build/imu_an" ]; then
        echo "错误：imu_an可执行文件未找到"
        ls -la "\$WORKSPACE_DIR/src/imu_utils/build/" 2>/dev/null || echo "构建目录不存在"
        exit 1
    else
        echo "imu_an可执行文件验证成功"
    fi
else
    # catkin编译模式验证
    if [ ! -d "\$WORKSPACE_DIR/devel/lib/imu_utils" ]; then
        echo "警告：imu_utils安装目录未找到"
    else
        echo "imu_utils安装目录验证成功"
    fi
fi

echo "环境配置完成，开始标定..."

# 查找imu_an可执行文件
IMU_AN_EXEC=""
if [ "\$USE_BASIC_BUILD" = "1" ]; then
    IMU_AN_EXEC="\$WORKSPACE_DIR/src/imu_utils/build/imu_an"
else
    IMU_AN_EXEC="\$WORKSPACE_DIR/devel/lib/imu_utils/imu_an"
fi

# 查找可执行文件的备用方案
if [ ! -f "\$IMU_AN_EXEC" ]; then
    echo "在预期位置未找到imu_an，搜索..."
    IMU_AN_EXEC=\$(find "\$WORKSPACE_DIR" -name "imu_an" -type f -executable 2>/dev/null | head -1)
fi

if [ -z "\$IMU_AN_EXEC" ] || [ ! -f "\$IMU_AN_EXEC" ]; then
    echo "错误：找不到imu_an可执行文件"
    find "\$WORKSPACE_DIR" -name "imu_an" -type f 2>/dev/null || echo "未找到imu_an文件"
    exit 1
fi

echo "找到imu_an可执行文件：\$IMU_AN_EXEC"

# 使用roslaunch启动标定程序（兼容各种ROS版本）
echo "启动IMU标定程序..."

# 清理之前的标定结果文件
echo "清理之前的标定结果文件..."
rm -f /tmp/A3_*.* /tmp/data_A3*.txt 2>/dev/null || true
echo "清理完成"

# 获取bag文件信息并计算max_time_min
BAG_FILE="/tmp/\$BAG_FILE_PARAM"
MAX_TIME_MIN=120  # 默认值

if [ -f "\$BAG_FILE" ]; then
    echo "分析bag文件并验证IMU话题..."

    # 获取完整的bag文件信息（确保ROS环境已加载）
    source "\$ROS_SETUP_FILE" || true
    rosbag info "\$BAG_FILE" > /tmp/docker_bag_info.txt 2>&1

    # 首先验证指定的IMU话题是否存在
    echo "验证IMU话题: \$IMU_TOPIC"
    if ! grep -q "topics:.*\$IMU_TOPIC" /tmp/docker_bag_info.txt; then
        echo "错误：指定的IMU话题不存在: \$IMU_TOPIC"
        echo "Bag文件中可用的话题："
        echo "================================"
        grep -E "topics:" /tmp/docker_bag_info.txt
        echo "================================"

        # 显示可能的IMU相关话题建议
        IMU_TOPICS=\$(grep -E "imu|IMU" /tmp/docker_bag_info.txt | grep -E "topics:" | head -5)
        if [ -n "\$IMU_TOPICS" ]; then
            echo "发现可能的IMU相关话题："
            echo "\$IMU_TOPICS"
            echo ""
            echo "请使用 --imu-topic 参数指定正确的话题名称"
        fi

        exit 1
    fi

    echo "IMU话题验证通过: \$IMU_TOPIC"

    # 获取bag文件时长信息
    BAG_INFO=\$(grep "duration" /tmp/docker_bag_info.txt | awk '{for(i=2;i<=NF;i++) printf "%s ", \$i; print ""}' | sed 's/ \$//' || echo "0")
    echo "Bag文件信息: \$BAG_INFO"

    BAG_DURATION_SECONDS=0

    # 优先从括号中提取秒数 (如 4:30s (270s) -> 270)
    if [[ "\$BAG_INFO" =~ \\(([0-9]+)s\\) ]]; then
        BAG_DURATION_SECONDS=\${BASH_REMATCH[1]}
        echo "Bag文件时长: \${BAG_DURATION_SECONDS}秒 (从括号中提取)"
    # 如果没有括号，尝试解析不同的时间格式
    elif [[ "\$BAG_INFO" =~ ^([0-9]+):([0-9]+)s ]]; then
        # MM:SSs 格式 (如 4:30s)
        MINUTES=\${BASH_REMATCH[1]}
        SECONDS=\${BASH_REMATCH[2]}
        BAG_DURATION_SECONDS=\$((MINUTES * 60 + SECONDS))
        echo "Bag文件时长: \${MINUTES}分\${SECONDS}秒 (总计\${BAG_DURATION_SECONDS}秒)"
    elif [[ "\$BAG_INFO" =~ ^([0-9]+):([0-9]+):([0-9]+)s ]]; then
        # HH:MM:SSs 格式 (如 1:04:30s)
        HOURS=\${BASH_REMATCH[1]}
        MINUTES=\${BASH_REMATCH[2]}
        SECONDS=\${BASH_REMATCH[3]}
        BAG_DURATION_SECONDS=\$((HOURS * 3600 + MINUTES * 60 + SECONDS))
        echo "Bag文件时长: \${HOURS}小时\${MINUTES}分\${SECONDS}秒 (总计\${BAG_DURATION_SECONDS}秒)"
    elif [[ "\$BAG_INFO" =~ hr.*:([0-9]+)s.*\\(([0-9]+)s\\) ]]; then
        # 复杂格式 (如 2hr 2:57s (7377s))
        BAG_DURATION_SECONDS=\${BASH_REMATCH[2]}
        echo "Bag文件时长: \${BAG_DURATION_SECONDS}秒 (从括号中提取)"
    elif [[ "\$BAG_INFO" =~ ^[0-9]+\\.?[0-9]*s\$ ]]; then
        # 纯秒格式 (如 270s 或 270.5s)
        BAG_DURATION_SECONDS=\$(echo "\$BAG_INFO" | sed 's/s\$//')
        BAG_DURATION_SECONDS=\${BAG_DURATION_SECONDS%.*}  # 去掉小数部分
        echo "Bag文件时长: \${BAG_DURATION_SECONDS}秒"
    fi

    # 如果成功解析了时长，调整max_time_min
    if [ "\$BAG_DURATION_SECONDS" -gt 0 ] 2>/dev/null; then
        # 将秒转换为分钟，并添加一些缓冲时间（至少需要bag文件时长）
        MAX_TIME_MIN=\$(( (BAG_DURATION_SECONDS - 10) / 60 ))
        echo "根据bag文件时长调整max_time_min为: \${MAX_TIME_MIN}分钟"
    else
        echo "无法解析bag文件时长，使用默认值: \${MAX_TIME_MIN}分钟"
    fi
else
    echo "警告：未找到bag文件，使用默认max_time_min: \${MAX_TIME_MIN}分钟"
fi

# 创建带动态参数的launch文件
mkdir -p "\$WORKSPACE_DIR/launch"
cat > "\$WORKSPACE_DIR/launch/imu_calibration.launch" << LAUNCH_EOF
<launch>
    <node pkg="imu_utils" type="imu_an" name="imu_an" output="screen">
        <param name="imu_topic" type="string" value="\$IMU_TOPIC"/>
        <param name="imu_name" type="string" value="A3"/>
        <param name="data_save_path" type="string" value="/tmp/"/>
        <param name="max_time_min" type="int" value="\$MAX_TIME_MIN"/>
        <param name="max_cluster" type="int" value="100"/>
    </node>
</launch>
LAUNCH_EOF

# 启动roscore（如果未运行）
if ! pgrep -x "roscore" > /dev/null; then
    echo "启动roscore..."
    source "\$ROS_SETUP_FILE" || true
    roscore &
    ROSCORE_PID=\$!
    sleep 5
fi

# 启动标定程序
source "\$ROS_SETUP_FILE" || true
echo "使用直接运行可执行文件方式 (避免roslaunch路径问题)..."
"\$IMU_AN_EXEC" \
    _imu_topic:="\$IMU_TOPIC" \
    _imu_name:="A3" \
    _data_save_path:="/tmp/" \
    _max_time_min:="\$MAX_TIME_MIN" \
    _max_cluster:="100" &
LAUNCH_PID=\$!

# 等待标定程序启动
sleep 10

# 播放bag文件
echo "播放bag文件..."
BAG_FILE="/tmp/\$BAG_FILE_PARAM"
if [ -f "\$BAG_FILE" ]; then
    echo "找到bag文件：\$BAG_FILE"
    source "\$ROS_SETUP_FILE" || true
    rosbag play -r 200 "\$BAG_FILE" &
    ROSBAG_PID=\$!

    # 等待rosbag播放完成
    echo "等待bag文件播放完成..."
    wait \$ROSBAG_PID
    echo "Bag文件播放完成"
else
    echo "错误：未找到bag文件 \$BAG_FILE"
    ls -la /tmp/
    exit 1
fi

# 等待标定程序完成
echo "等待标定程序完成..."
sleep 30

# 检查结果文件
if [ -f "/tmp/A3_imu_param.yaml" ]; then
    echo "标定完成，结果文件已生成"
    cat /tmp/A3_imu_param.yaml
else
    echo "警告：未找到结果文件，检查可能的输出文件..."
    ls -la /tmp/A3_* 2>/dev/null || echo "无A3_*文件"
    ls -la /tmp/*imu* 2>/dev/null || echo "无imu相关文件"
fi

# 停止相关进程
echo "清理进程..."
kill \$LAUNCH_PID 2>/dev/null || true
if [ ! -z "\$ROSCORE_PID" ]; then
    kill \$ROSCORE_PID 2>/dev/null || true
fi

echo "Docker标定流程完成"
DOCKER_SCRIPT

    # 复制脚本到容器并执行
    docker cp /tmp/docker_calibration_script.sh "${DOCKER_CONTAINER_NAME}:/tmp/"
    docker exec "$DOCKER_CONTAINER_NAME" chmod +x /tmp/docker_calibration_script.sh

    log_info "在Docker容器内执行完整标定流程..."
    if docker exec "$DOCKER_CONTAINER_NAME" /tmp/docker_calibration_script.sh "$bag_name"; then
        log_success "Docker容器内标定完成"

        # 复制结果文件
        log_info "复制标定结果文件..."
        mkdir -p "$output_dir"

        # 检查容器内有哪些A3相关文件
        log_info "检查容器内生成的文件..."
        docker exec "$DOCKER_CONTAINER_NAME" ls -la /tmp/A3_* /tmp/data_A3_* 2>/dev/null || echo "检查文件列表"

        # 复制所有A3相关的结果文件
        local files_copied=0

        # 复制主要的yaml参数文件
        if docker cp "${DOCKER_CONTAINER_NAME}:/tmp/A3_imu_param.yaml" "$output_dir/" 2>/dev/null; then
            log_success "A3_imu_param.yaml 复制成功"
            files_copied=$((files_copied + 1))
        else
            log_warn "A3_imu_param.yaml 复制失败"
        fi

        # 复制所有data_A3*.txt文件
        log_info "复制所有data_A3*.txt文件..."
        local temp_list=$(docker exec "$DOCKER_CONTAINER_NAME" bash -c "ls /tmp/data_A3*.txt 2>/dev/null")
        if [ -n "$temp_list" ]; then
            while IFS= read -r filepath; do
                local filename=$(basename "$filepath")
                if docker cp "${DOCKER_CONTAINER_NAME}:$filepath" "$output_dir/" 2>/dev/null; then
                    log_info "已复制: $filename"
                    files_copied=$((files_copied + 1))
                fi
            done <<< "$temp_list"
        else
            log_warn "容器内未找到data_A3*.txt文件"
        fi

        log_success "总共复制了 $files_copied 个结果文件到 $output_dir"

        return 0
    else
        log_error "Docker容器内标定失败"
        return 1
    fi
}


# 清理函数
cleanup() {
    log_info "清理临时文件..."

    # 杀死后台进程
    pkill -f "rosbag play" 2>/dev/null || true
    pkill -f "roslaunch" 2>/dev/null || true
}

# 主函数
main() {
    log_info "开始IMU标定自动化流程..."

    # 设置清理陷阱
    trap cleanup EXIT

    # 解析命令行参数
    BAG_FILE=""
    OUTPUT_DIR="./imu_calibration_results"

    while [[ $# -gt 0 ]]; do
        case $1 in
            --bag-file)
                BAG_FILE="$2"
                shift 2
                ;;
            --output-dir)
                OUTPUT_DIR="$2"
                shift 2
                ;;
            --imu-topic)
                IMU_TOPIC="$2"
                shift 2
                ;;
            --docker-container|--docker_container)
                DOCKER_CONTAINER_NAME="$2"
                shift 2
                ;;
            --docker-image|--docker_image)
                DOCKER_IMAGE_NAME="$2"
                USER_SPECIFIED_DOCKER_IMAGE=true
                KALIBR_IMAGE_SELECTED=false
                shift 2
                ;;
            --help)
                echo "用法: $0 [选项]"
                echo "选项:"
                echo "  --bag-file FILE       使用现有的bag文件（支持相对路径和绝对路径）"
                echo "  --output-dir DIR      输出目录（默认：./imu_calibration_results）"
                echo "  --imu-topic TOPIC     IMU话题名（默认：/imu/data_raw）"
                echo "  --docker-container NAME  Docker容器名称（默认：kalibr）"
                echo "  --docker_container NAME  (同上，支持下划线格式)"
                echo "  --docker-image IMAGE     Docker镜像名称（默认：kalibr:v1.0）"
                echo "  --docker_image IMAGE     (同上，支持下划线格式)"
                echo "  --help               显示此帮助信息"
                echo ""
                echo "说明："
                echo "  自动使用Docker执行标定，支持完整配置和设备访问"
                echo ""
                echo "示例："
                echo "  $0 --bag-file data.bag                    # 当前目录下的文件"
                echo "  $0 --bag-file ./rosbag/data.bag           # 相对路径"
                echo "  $0 --bag-file /home/user/data.bag         # 绝对路径"
                echo "  $0 --bag-file ../rosbag2_2025_09_12       # ROS2 bag目录"
                echo ""
                echo "Docker定制示例："
                echo "  $0 --bag-file data.bag --docker-container my_kalibr  # 自定义容器名"
                echo "  $0 --bag-file data.bag --docker_container my_kalibr  # 下划线格式"
                echo "  $0 --bag-file data.bag --docker-image kalibr:v1.0    # 自定义镜像"
                echo "  $0 --bag-file data.bag --docker_image kalibr:v1.0    # 下划线格式"
                exit 0
                ;;
            *)
                log_error "未知选项: $1"
                exit 1
                ;;
        esac
    done

    # 立即检查bag文件参数，避免执行任何安装操作
    if [ -z "$BAG_FILE" ]; then
        log_error "错误：缺少必需的bag文件参数"
        echo ""
        echo "使用方法："
        echo "  $0 --bag-file <文件路径> [其他选项]"
        echo ""
        echo "示例："
        echo "  $0 --bag-file data.bag                    # 当前目录下的文件"
        echo "  $0 --bag-file ./rosbag/data.bag           # 相对路径"
        echo "  $0 --bag-file /home/user/data.bag         # 绝对路径"
        echo "  $0 --bag-file ../rosbag2_2025_09_12       # 相对目录路径"
        echo ""
        echo "使用 --help 查看所有可用选项"
        exit 1
    fi

    # 转换为绝对路径并检查文件/目录是否存在
    if [[ "$BAG_FILE" = /* ]]; then
        # 已经是绝对路径
        BAG_FILE_ABS="$BAG_FILE"
    else
        # 相对路径，转换为绝对路径
        if [ -f "$BAG_FILE" ] || [ -d "$BAG_FILE" ]; then
            BAG_FILE_ABS="$(cd "$(dirname "$BAG_FILE")" && pwd)/$(basename "$BAG_FILE")"
        else
            BAG_FILE_ABS="$(pwd)/$BAG_FILE"
        fi
    fi

    # 检查指定的bag文件或目录是否存在
    if [ ! -f "$BAG_FILE_ABS" ] && [ ! -d "$BAG_FILE_ABS" ]; then
        log_error "指定的bag文件或目录不存在：$BAG_FILE"
        log_error "解析的绝对路径：$BAG_FILE_ABS"
        exit 1
    fi

    # 更新BAG_FILE为绝对路径
    BAG_FILE="$BAG_FILE_ABS"
    log_info "使用bag文件：$BAG_FILE"

    # 转换输出目录为绝对路径
    mkdir -p "$OUTPUT_DIR"
    OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd)"
    log_info "输出目录：$OUTPUT_DIR"

    # 默认使用Docker模式
    USE_DOCKER=true
    select_kalibr_docker_image
    check_docker

    # 如果是ROS2 bag，进行转换
    if is_ros2_bag "$BAG_FILE"; then
        log_info "检测到ROS2 bag格式，需要转换为ROS1格式"

        # 生成转换后的bag文件名
        local converted_bag="$OUTPUT_DIR/$(basename "$BAG_FILE")_converted.bag"

        # 执行转换
        if convert_ros2_bag "$BAG_FILE" "$converted_bag"; then
            BAG_FILE="$converted_bag"
            log_success "使用转换后的bag文件：$BAG_FILE"
        else
            log_error "ROS2 bag转换失败，无法继续"
            exit 1
        fi
    fi

    # 依据bag数据估计IMU频率
    local computed_rate=""
    computed_rate=$(compute_imu_rate_from_bag "$BAG_FILE" "$IMU_TOPIC") || true
    if [ -n "$computed_rate" ] && [[ "$computed_rate" != "0" ]]; then
        IMU_BAG_RATE="$computed_rate"
        IMU_BAG_RATE_INT=$(printf '%.0f' "$computed_rate" 2>/dev/null || echo "")
        if [ -z "$IMU_BAG_RATE_INT" ] || [ "$IMU_BAG_RATE_INT" -le 0 ] 2>/dev/null; then
            IMU_BAG_RATE_INT=""
        fi
        if [ -n "$IMU_BAG_RATE_INT" ]; then
            log_info "检测到IMU平均频率: ${IMU_BAG_RATE} Hz (用于Kalibr: ${IMU_BAG_RATE_INT} Hz)"
        else
            log_info "检测到IMU平均频率: ${IMU_BAG_RATE} Hz"
        fi
    else
        log_warn "无法自动计算IMU频率，将使用默认 update_rate 200 Hz"
    fi

    # 统一清理之前的标定结果文件（本地和Docker模式都需要）
    log_info "清理之前的标定结果文件..."
    find "$OUTPUT_DIR" -name "A3_*.*" -o -name "data_A3*.*" | xargs rm -f 2>/dev/null || true
    log_info "清理完成"

    # 执行标定（使用Docker）
    run_calibration_docker "$BAG_FILE" "$OUTPUT_DIR"

    # 解析结果
    parse_calibration_results "$OUTPUT_DIR"
    generate_kalibr_yaml "$OUTPUT_DIR"

    log_success "IMU标定流程完成！"
    log_info "结果保存在：$OUTPUT_DIR"
}

# 脚本入口
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
