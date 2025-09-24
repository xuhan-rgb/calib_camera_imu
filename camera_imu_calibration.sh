#!/bin/bash

# Camera-IMU Calibration Script using Kalibr
# This script performs complete camera-IMU calibration including:
# 1. IMU parameter conversion from imu_utils format to kalibr format
# 2. Camera calibration (if needed)
# 3. Camera-IMU extrinsic calibration

set -euo pipefail

# Color output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

TEMP_BAG_DIR=""

cleanup() {
    if [[ -n "$TEMP_BAG_DIR" && -d "$TEMP_BAG_DIR" ]]; then
        rm -rf "$TEMP_BAG_DIR"
    fi
}
trap cleanup EXIT

# Default parameters
IMU_PARAM_FILE=""
CAMERA_YAML=""
CAMERA_YAML_PROVIDED=false
IMU_PARAM_PROVIDED=false
CALIBRATION_BAG=""
ROSBAG2_DIR=""
OUTPUT_DIR="calibration_results"
BOARD_CONFIG=""
RATE_HZ=200
IMU_TOPIC="/imu/data_raw"
DEFAULT_CAMERA_TOPIC="/camera/image_raw"
DEFAULT_CAMERA_MODEL="pinhole-radtan"
CAMERA_TOPICS=("$DEFAULT_CAMERA_TOPIC")
CAMERA_TOPIC_CUSTOM=false
TIME_OFFSET_PADDING="0.03"
RUN_OUTPUT_DIR=""
DOCKER_IMAGE="kalibr:v1.0"
DOCKER_COMMON_ARGS=(-e MPLBACKEND=Agg -v "$(pwd)":/workspace -v /tmp:/tmp -w /workspace)
USER_SPECIFIED_DOCKER_IMAGE=false
KALIBR_IMAGE_SELECTED=false

select_kalibr_docker_image() {
    if [[ $KALIBR_IMAGE_SELECTED == true ]]; then
        return
    fi

    if ! command -v docker >/dev/null 2>&1; then
        echo -e "${RED}Error: docker command not found. 请安装 Docker 或调整脚本运行模式。${NC}"
        exit 1
    fi

    if [[ $USER_SPECIFIED_DOCKER_IMAGE == true ]]; then
        echo -e "${BLUE}已通过 --docker-image 指定默认镜像: ${DOCKER_IMAGE}${NC}"
    fi

    local docker_output=""
    if ! docker_output=$(docker images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null); then
        echo -e "${YELLOW}Warning: 无法列出本地 Docker 镜像，继续使用 ${DOCKER_IMAGE}${NC}"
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
        if [[ "$image" == "$DOCKER_IMAGE" ]]; then
            has_default=true
            break
        fi
    done

    if [[ $has_default == false && -n "$DOCKER_IMAGE" ]]; then
        candidates=("$DOCKER_IMAGE" "${candidates[@]}")
    fi

    if [[ ${#candidates[@]} -eq 0 ]]; then
        echo -e "${BLUE}未找到包含 kalibr 的本地镜像，使用 ${DOCKER_IMAGE}${NC}"
        KALIBR_IMAGE_SELECTED=true
        return
    fi

    if [[ ! -t 0 || ! -t 1 ]]; then
        echo -e "${BLUE}检测到非交互式环境，使用镜像: ${DOCKER_IMAGE}${NC}"
        KALIBR_IMAGE_SELECTED=true
        return
    fi

    echo -e "${BLUE}检测到以下包含 kalibr 的 Docker 镜像：${NC}"
    local i=0
    for ((i = 0; i < ${#candidates[@]}; i++)); do
        local idx=$((i + 1))
        local mark=""
        if [[ "${candidates[$i]}" == "$DOCKER_IMAGE" ]]; then
            mark="(默认)"
        fi
        printf '  [%d] %s %s\n' "$idx" "${candidates[$i]}" "$mark"
    done

    local selection=""
    while true; do
        read -r -p "输入序号选择镜像 (回车保留 ${DOCKER_IMAGE}): " selection || true
        if [[ -z "$selection" ]]; then
            break
        elif [[ "$selection" =~ ^[0-9]+$ ]] && (( selection >= 1 && selection <= ${#candidates[@]} )); then
            DOCKER_IMAGE="${candidates[$((selection - 1))]}"
            break
        else
            echo -e "${YELLOW}输入无效，请重新输入${NC}"
        fi
    done

    echo -e "${GREEN}已选择镜像: ${DOCKER_IMAGE}${NC}"
    KALIBR_IMAGE_SELECTED=true
}

# kalibr_calibrate_cameras parameters
CAM_APPROX_SYNC=""
CAM_QR_TOL=""
CAM_MI_TOL=""
CAM_NO_SHUFFLE=false
CAM_NO_OUTLIERS_REMOVAL=false
CAM_NO_FINAL_FILTERING=false
CAM_MIN_VIEWS_OUTLIER=""
CAM_USE_BLAKEZISSERMAN=false
CAM_PLOT_OUTLIERS=false
CAM_VERBOSE=false
CAM_SHOW_EXTRACTION=false
CAM_PLOT=false
CAM_DONT_SHOW_REPORT=true

# kalibr_calibrate_imu_camera parameters
IMU_CAM_PERFORM_SYNC=false
IMU_CAM_RECOMPUTE_EXTRINSICS=false
IMU_CAM_REPROJECTION_SIGMA=""
IMU_CAM_DELAY_BY_CORRELATION=false
IMU_CAM_MODELS=""
IMU_CAM_NO_TIME_CALIBRATION=false
IMU_CAM_MAX_ITER=""
IMU_CAM_RECOVER_COVARIANCE=false
IMU_CAM_SHOW_EXTRACTION=false
IMU_CAM_EXTRACTION_STEPPING=false
IMU_CAM_VERBOSE=false
IMU_CAM_DONT_SHOW_REPORT=true

# Function to print usage
usage() {
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo -e "${RED}必需参数:${NC}"
    echo -e "  ${RED}-b, --bag FILE${NC}             Rosbag file with camera and IMU data"
    echo -e "  ${RED}--rosbag2 DIR${NC}              ROS2 bag directory (auto converted to ROS1)"
    echo -e "                             ${YELLOW}注: --bag 和 --rosbag2 二选一${NC}"
    echo -e "  ${RED}--target FILE${NC}            Calibration board configuration"
    echo -e "  ${RED}-i, --imu FILE${NC}          Kalibr格式IMU噪声文件 (示例: imu_calibration_results/imu.yaml)"
    echo -e "  ${RED}-c, --cam FILE${NC}          Kalibr相机或相机链配置 (camchain.yaml)"
    echo ""
    echo -e "${BLUE}可选参数:${NC}"
    echo "  -o, --output DIR           Output directory (default: $OUTPUT_DIR)"
    echo "  -r, --rate HZ              IMU rate in Hz (default: $RATE_HZ)"
    echo "  --imu-topic TOPIC          IMU topic name (default: $IMU_TOPIC)"
    echo "  --camera-topic TOPIC       Camera topic name (default: $DEFAULT_CAMERA_TOPIC)"
    echo "                           重复参数或在值中用空格分隔以配置多相机"
    echo "  --docker-image IMAGE       指定默认 Docker 镜像，交互选择时优先显示"
    echo "  --timeoffset-padding SEC   Kalibr timeoffset padding (default: $TIME_OFFSET_PADDING)"
    echo ""
    echo -e "  ${BLUE}相机校准参数:${NC}"
    echo "  --cam-approx-sync SEC      图像同步时间容差 [s] (默认: 0.02)"
    echo "  --cam-qr-tol VAL           QR分解因子容差 (默认: 0.02)"
    echo "  --cam-mi-tol VAL           互信息容差 (默认: 0.2)"
    echo "  --cam-no-shuffle           禁用数据集处理顺序随机化"
    echo "  --cam-min-views-outlier N  统计的最小原始视图数 (默认: 20)"
    echo "  --cam-no-outliers-removal  禁用角点异常值过滤"
    echo "  --cam-no-final-filtering   禁用后处理过滤"
    echo "  --cam-use-blakezisserman   启用Blake-Zisserman m-估计器"
    echo "  --cam-plot-outliers        绘制检测到的异常值"
    echo "  --cam-verbose              启用相机校准详细输出"
    echo "  --cam-show-extraction      显示相机校准标定板提取过程"
    echo "  --cam-plot                 相机校准过程中绘图"
    echo "  --cam-show-report          显示相机校准屏幕报告"
    echo ""
    echo -e "  ${BLUE}数据源参数:${NC}"
    echo "  --perform-synchronization  执行时钟同步 (Zhang et al. 2002算法)"
    echo ""
    echo -e "  ${BLUE}相机系统配置:${NC}"
    echo "  --cam, --cams CHAIN_YAML   相机系统配置YAML文件"
    echo "  --recompute-extrinsics     重新计算相机链外参 (仅用于调试)"
    echo "  --reprojection-sigma VAL   重投影角点分布标准差 [px] (默认: 1.0)"
    echo ""
    echo -e "  ${BLUE}IMU配置:${NC}"
    echo "  --imu-delay-by-correlation 通过相关性估计多IMU间延迟"
    echo "  --imu-models MODELS        IMU模型: calibrated, scale-misalignment, scale-misalignment-size-effect"
    echo ""
    echo -e "  ${BLUE}优化选项:${NC}"
    echo "  --no-time-calibration      禁用时间校准"
    echo "  --max-iter N               最大迭代次数 (默认: 30)"
    echo "  --recover-covariance       恢复设计变量的协方差"
    echo ""
    echo -e "  ${BLUE}输出选项:${NC}"
    echo "  --imu-show-extraction      显示校准目标提取过程 (禁用绘图)"
    echo "  --extraction-stepping      逐步显示每个图像的校准目标提取 (禁用绘图)"
    echo "  --imu-verbose              详细输出 (禁用绘图)"
    echo "  --imu-show-report          显示IMU校准屏幕报告"
    echo ""
    echo "  -h, --help                 Show this help message"
    echo ""
    echo -e "${GREEN}配置文件示例:${NC}"
    echo -e "  ${GREEN}example aprilgrid.yaml:${NC}       | ${GREEN}example imu.yaml: (ADIS16448)${NC}"
    echo -e "  ${GREEN}    target_type: 'aprilgrid'${NC}  |     ${GREEN}accelerometer_noise_density: 0.006${NC}"
    echo -e "  ${GREEN}    tagCols: 6${NC}                |     ${GREEN}accelerometer_random_walk: 0.0002${NC}"
    echo -e "  ${GREEN}    tagRows: 6${NC}                |     ${GREEN}gyroscope_noise_density: 0.0004${NC}"
    echo -e "  ${GREEN}    tagSize: 0.088${NC}            |     ${GREEN}gyroscope_random_walk: 4.0e-06${NC}"
    echo -e "  ${GREEN}    tagSpacing: 0.3${NC}           |     ${GREEN}update_rate: 200.0${NC}"
    echo ""
    echo -e "  ${YELLOW}注意: IMU topic在imu.yaml中定义，无需命令行指定${NC}"
    echo ""
    echo -e "${GREEN}使用示例:${NC}"
    echo -e "  ${GREEN}# 官方标准用法${NC}"
    echo -e "  ${GREEN}$0 --bag MYROSBAG.bag --cam camchain.yaml --imu imu.yaml --target aprilgrid.yaml${NC}"
    echo -e "  ${GREEN}# 使用ROS2 bag${NC}"
    echo -e "  ${GREEN}$0 --rosbag2 data/ros2_run --cam camera.yaml --imu imu.yaml --target board.yaml${NC}"
    echo -e "  ${GREEN}# 完整参数示例${NC}"
    echo -e "  ${GREEN}$0 --rosbag2 data/imu_camera/rosbag2_2025_09_19-04_53_33/${NC} \\"
    echo -e "  ${GREEN}            --target calibration_board/checkerboard.yaml${NC} \\"
    echo -e "  ${GREEN}            --imu imu_calibration_results/imu.yaml${NC} \\"
    echo -e "  ${GREEN}            --cam camchain/camchain.yaml${NC} \\"
    echo -e "  ${GREEN}            --timeoffset-padding 0.5 --max-iter 50 --recover-covariance${NC}"
}

convert_rosbag2() {
    local input_dir="$1"
    if [[ ! -d "$input_dir" ]]; then
        echo -e "${RED}Error: rosbag2 directory does not exist: $input_dir${NC}"
        exit 1
    fi
    if ! command -v rosbags-convert >/dev/null 2>&1; then
        echo -e "${RED}Error: rosbags-convert command not found; install it via 'pip install rosbags'${NC}"
        exit 1
    fi

    TEMP_BAG_DIR=$(mktemp -d "/tmp/rosbag_convert.XXXXXX")
    local converted_bag="$TEMP_BAG_DIR/converted.bag"
    echo -e "${BLUE}Converting rosbag2 -> ROS1 bag via rosbags-convert${NC}"
    # Exclude ROS2-specific topics that can't be converted to ROS1
    local convert_cmd=(rosbags-convert --src "$input_dir" --dst "$converted_bag")
    local exclude_topics=(/events/write_split /parameter_events /rosout)
    for topic in "${exclude_topics[@]}"; do
        convert_cmd+=(--exclude-topic "$topic")
    done
    if ! "${convert_cmd[@]}"; then
        echo -e "${RED}Error: rosbags-convert failed${NC}"
        exit 1
    fi

    if [[ ! -f "$converted_bag" ]]; then
        echo -e "${RED}Error: Converted ROS1 bag not found: $converted_bag${NC}"
        exit 1
    fi

    CALIBRATION_BAG="$converted_bag"
    echo -e "${GREEN}✓ ROS2 bag converted: $CALIBRATION_BAG${NC}"

    if command -v rosbag >/dev/null 2>&1; then
        echo -e "${BLUE}Converted bag topics (via rosbag info):${NC}"
        rosbag info "$CALIBRATION_BAG" | sed -n '/topics:/,$p' || true
    else
        echo -e "${YELLOW}rosbag command not found; skip topic listing${NC}"
    fi
}

prepare_bag() {
    local converted=false

    if [[ -n "$ROSBAG2_DIR" && -n "$CALIBRATION_BAG" ]]; then
        echo -e "${RED}Error: --bag and --rosbag2 are mutually exclusive${NC}"
        exit 1
    fi

    if [[ -n "$ROSBAG2_DIR" ]]; then
        convert_rosbag2 "$ROSBAG2_DIR"
        converted=true
    fi

    if [[ -z "$CALIBRATION_BAG" ]]; then
        echo -e "${RED}Error: Calibration bag is required${NC}"
        usage
        exit 1
    fi

    if [[ -d "$CALIBRATION_BAG" ]]; then
        echo -e "${BLUE}Detected rosbag2 directory via --bag: $CALIBRATION_BAG${NC}"
        convert_rosbag2 "$CALIBRATION_BAG"
        converted=true
    fi

    if [[ -f "$CALIBRATION_BAG" ]]; then
        return
    fi

    if [[ "$converted" == true ]]; then
        return
    fi

    echo -e "${RED}Error: bag resource not found or unsupported: $CALIBRATION_BAG${NC}"
    exit 1
}

# Function to check if IMU file is already in Kalibr format
# Function to convert IMU parameters
# Function to run camera calibration
run_camera_calibration() {
    echo -e "${BLUE}Running camera calibration...${NC}"
    
    if [ -z "$CAMERA_YAML" ]; then
        echo -e "${YELLOW}No camera calibration file provided. Performing camera calibration...${NC}"
        
        if [ -z "$BOARD_CONFIG" ]; then
            echo -e "${RED}Error: Board configuration is required for camera calibration${NC}"
            exit 1
        fi
        
        if [ -z "$CALIBRATION_BAG" ]; then
            echo -e "${RED}Error: Calibration bag is required${NC}"
            exit 1
        fi
        
        CAMERA_YAML="$RUN_OUTPUT_DIR/camera_calibration.yaml"
        
        local topic_args=("${CAMERA_TOPICS[@]}")
        if [ ${#topic_args[@]} -eq 0 ]; then
            topic_args=("$DEFAULT_CAMERA_TOPIC")
        fi

        local model_args=()
        for _ in "${topic_args[@]}"; do
            model_args+=("$DEFAULT_CAMERA_MODEL")
        done

        # Create temporary directory for Docker output
        TEMP_OUTPUT_DIR=$(mktemp -d)
        echo "Using temporary directory: $TEMP_OUTPUT_DIR"

        # 构建相机校准命令
        local cam_cmd=(kalibr_calibrate_cameras)
        cam_cmd+=(--bag "/workspace/$(realpath --relative-to="$(pwd)" "$CALIBRATION_BAG")")
        cam_cmd+=(--topics "${topic_args[@]}")
        cam_cmd+=(--models "${model_args[@]}")
        cam_cmd+=(--target "/workspace/$(realpath --relative-to="$(pwd)" "$BOARD_CONFIG")")

        # 添加相机校准可选参数
        if [[ -n "$CAM_APPROX_SYNC" ]]; then
            cam_cmd+=(--approx-sync "$CAM_APPROX_SYNC")
        fi
        if [[ -n "$CAM_QR_TOL" ]]; then
            cam_cmd+=(--qr-tol "$CAM_QR_TOL")
        fi
        if [[ -n "$CAM_MI_TOL" ]]; then
            cam_cmd+=(--mi-tol "$CAM_MI_TOL")
        fi
        if [[ "$CAM_NO_SHUFFLE" == true ]]; then
            cam_cmd+=(--no-shuffle)
        fi
        if [[ -n "$CAM_MIN_VIEWS_OUTLIER" ]]; then
            cam_cmd+=(--min-views-outlier "$CAM_MIN_VIEWS_OUTLIER")
        fi
        if [[ "$CAM_NO_OUTLIERS_REMOVAL" == true ]]; then
            cam_cmd+=(--no-outliers-removal)
        fi
        if [[ "$CAM_NO_FINAL_FILTERING" == true ]]; then
            cam_cmd+=(--no-final-filtering)
        fi
        if [[ "$CAM_USE_BLAKEZISSERMAN" == true ]]; then
            cam_cmd+=(--use-blakezisserman)
        fi
        if [[ "$CAM_PLOT_OUTLIERS" == true ]]; then
            cam_cmd+=(--plot-outliers)
        fi
        if [[ "$CAM_VERBOSE" == true ]]; then
            cam_cmd+=(--verbose)
        fi
        if [[ "$CAM_SHOW_EXTRACTION" == true ]]; then
            cam_cmd+=(--show-extraction)
        fi
        if [[ "$CAM_PLOT" == true ]]; then
            cam_cmd+=(--plot)
        fi
        if [[ "$CAM_DONT_SHOW_REPORT" == true ]]; then
            cam_cmd+=(--dont-show-report)
        fi

        select_kalibr_docker_image

        echo "Running: ${cam_cmd[*]}"
        if ! docker run --rm \
            "${DOCKER_COMMON_ARGS[@]}" \
            -v "$TEMP_OUTPUT_DIR:/output" \
            -w /output \
            "$DOCKER_IMAGE" \
            "${cam_cmd[@]}"; then
            echo -e "${RED}Error: Camera calibration failed${NC}"
            rm -rf "$TEMP_OUTPUT_DIR"
            exit 1
        fi

        # List files in temp directory for debugging
        echo "Files generated in temp directory:"
        ls -la "$TEMP_OUTPUT_DIR"

        # Find the generated camera calibration file in temp directory
        GENERATED_CAM_FILE=$(find "$TEMP_OUTPUT_DIR" -name "*camchain*.yaml" | head -1)
        if [ -n "$GENERATED_CAM_FILE" ]; then
            # Create output directory if it doesn't exist
            mkdir -p "$RUN_OUTPUT_DIR"
            cp "$GENERATED_CAM_FILE" "$CAMERA_YAML"

            # Copy all generated files to output directory
            echo "Copying calibration files from temp directory to $RUN_OUTPUT_DIR..."
            find "$TEMP_OUTPUT_DIR" -name "*cam*.yaml" -exec cp {} "$RUN_OUTPUT_DIR/" \; 2>/dev/null || true
            find "$TEMP_OUTPUT_DIR" -name "*cam*.pdf" -exec cp {} "$RUN_OUTPUT_DIR/" \; 2>/dev/null || true
            find "$TEMP_OUTPUT_DIR" -name "*cam*.txt" -exec cp {} "$RUN_OUTPUT_DIR/" \; 2>/dev/null || true

            # Clean up temporary directory
            rm -rf "$TEMP_OUTPUT_DIR"

            echo -e "${GREEN}✓ Camera calibration completed: $CAMERA_YAML${NC}"
            echo -e "${GREEN}✓ All calibration files saved to: $RUN_OUTPUT_DIR${NC}"
        else
            echo -e "${RED}Error: Camera calibration failed - no camchain file found${NC}"
            echo "Available files in temp directory:"
            ls -la "$TEMP_OUTPUT_DIR"
            rm -rf "$TEMP_OUTPUT_DIR"
            exit 1
        fi
    else
        if [[ ! -f "$CAMERA_YAML" ]]; then
            echo -e "${RED}Error: Camera calibration file not found: $CAMERA_YAML${NC}"
            exit 1
        fi
        echo -e "${GREEN}✓ Using existing camera calibration: $CAMERA_YAML${NC}"
    fi
}

# Function to run camera-IMU calibration
run_camera_imu_calibration() {
    echo -e "${BLUE}Running camera-IMU calibration...${NC}"
    
    if [ -z "$CALIBRATION_BAG" ]; then
        echo -e "${RED}Error: Calibration bag is required for camera-IMU calibration${NC}"
        exit 1
    fi
    
    if [ -z "$BOARD_CONFIG" ]; then
        echo -e "${RED}Error: Board configuration is required${NC}"
        exit 1
    fi
    
    # 构建IMU-相机校准命令
    local imu_cam_cmd=(kalibr_calibrate_imu_camera)
    imu_cam_cmd+=(--bag "$(realpath --relative-to="$(pwd)" "$CALIBRATION_BAG")")
    imu_cam_cmd+=(--cams "$(realpath --relative-to="$(pwd)" "$CAMERA_YAML")")
    imu_cam_cmd+=(--imu "$(realpath --relative-to="$(pwd)" "$IMU_PARAM_FILE")")
    imu_cam_cmd+=(--target "$(realpath --relative-to="$(pwd)" "$BOARD_CONFIG")")
    imu_cam_cmd+=(--timeoffset-padding "$TIME_OFFSET_PADDING")

    # 添加IMU-相机校准可选参数
    if [[ "$IMU_CAM_PERFORM_SYNC" == true ]]; then
        imu_cam_cmd+=(--perform-synchronization)
    fi
    if [[ "$IMU_CAM_RECOMPUTE_EXTRINSICS" == true ]]; then
        imu_cam_cmd+=(--recompute-camera-chain-extrinsics)
    fi
    if [[ -n "$IMU_CAM_REPROJECTION_SIGMA" ]]; then
        imu_cam_cmd+=(--reprojection-sigma "$IMU_CAM_REPROJECTION_SIGMA")
    fi
    if [[ "$IMU_CAM_DELAY_BY_CORRELATION" == true ]]; then
        imu_cam_cmd+=(--imu-delay-by-correlation)
    fi
    if [[ -n "$IMU_CAM_MODELS" ]]; then
        imu_cam_cmd+=(--imu-models "$IMU_CAM_MODELS")
    fi
    if [[ "$IMU_CAM_NO_TIME_CALIBRATION" == true ]]; then
        imu_cam_cmd+=(--no-time-calibration)
    fi
    if [[ -n "$IMU_CAM_MAX_ITER" ]]; then
        imu_cam_cmd+=(--max-iter "$IMU_CAM_MAX_ITER")
    fi
    if [[ "$IMU_CAM_RECOVER_COVARIANCE" == true ]]; then
        imu_cam_cmd+=(--recover-covariance)
    fi
    if [[ "$IMU_CAM_SHOW_EXTRACTION" == true ]]; then
        imu_cam_cmd+=(--show-extraction)
    fi
    if [[ "$IMU_CAM_EXTRACTION_STEPPING" == true ]]; then
        imu_cam_cmd+=(--extraction-stepping)
    fi
    if [[ "$IMU_CAM_VERBOSE" == true ]]; then
        imu_cam_cmd+=(--verbose)
    fi
    if [[ "$IMU_CAM_DONT_SHOW_REPORT" == true ]]; then
        imu_cam_cmd+=(--dont-show-report)
    fi

    select_kalibr_docker_image

    echo "Running: ${imu_cam_cmd[*]}"
    if ! docker run --rm \
        "${DOCKER_COMMON_ARGS[@]}" \
        "$DOCKER_IMAGE" \
        "${imu_cam_cmd[@]}"; then
        echo -e "${RED}Error: Camera-IMU calibration failed${NC}"
        exit 1
    fi

    # Move all generated IMU-camera calibration files to run-specific output directory
    mkdir -p "$RUN_OUTPUT_DIR"
    echo -e "${BLUE}Moving calibration result files to output directory...${NC}"

    # Move files with better error handling
    for pattern in "imu-*.yaml" "*-imu*.yaml" "report-*.pdf" "results*.txt"; do
        if ls ./$pattern 1> /dev/null 2>&1; then
            mv ./$pattern "$RUN_OUTPUT_DIR/" || echo -e "${YELLOW}Warning: Failed to move $pattern files${NC}"
        fi
    done

    echo -e "${GREEN}✓ Camera-IMU calibration completed${NC}"
}

# Parse command line arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        -i|--imu-param|--imu)
            IMU_PARAM_FILE="$2"
            IMU_PARAM_PROVIDED=true
            shift 2
            ;;
        -c|--camera-yaml|--cam|--cams)
            CAMERA_YAML="$2"
            CAMERA_YAML_PROVIDED=true
            shift 2
            ;;
        -b|--bag)
            CALIBRATION_BAG="$2"
            shift 2
            ;;
        -o|--output)
            OUTPUT_DIR="$2"
            shift 2
            ;;
        -r|--rate)
            RATE_HZ="$2"
            shift 2
            ;;
        --imu-topic)
            IMU_TOPIC="$2"
            shift 2
            ;;
        --camera-topic)
            if [ "$CAMERA_TOPIC_CUSTOM" = false ]; then
                CAMERA_TOPICS=()
                CAMERA_TOPIC_CUSTOM=true
            fi
            if [ -z "${2:-}" ]; then
                echo -e "${RED}Error: --camera-topic requires a value${NC}"
                exit 1
            fi
            read -r -a parsed_topics <<< "$2"
            if [ ${#parsed_topics[@]} -eq 0 ]; then
                echo -e "${RED}Error: --camera-topic value is empty${NC}"
                exit 1
            fi
            CAMERA_TOPICS+=("${parsed_topics[@]}")
            shift 2
            ;;
        --rosbag2)
            ROSBAG2_DIR="$2"
            shift 2
            ;;
        --target)
            BOARD_CONFIG="$2"
            shift 2
            ;;
        --docker-image|--docker_image)
            DOCKER_IMAGE="$2"
            USER_SPECIFIED_DOCKER_IMAGE=true
            KALIBR_IMAGE_SELECTED=false
            shift 2
            ;;
        --timeoffset-padding)
            TIME_OFFSET_PADDING="$2"
            shift 2
            ;;
        # 相机校准参数
        --cam-approx-sync)
            CAM_APPROX_SYNC="$2"
            shift 2
            ;;
        --cam-qr-tol)
            CAM_QR_TOL="$2"
            shift 2
            ;;
        --cam-mi-tol)
            CAM_MI_TOL="$2"
            shift 2
            ;;
        --cam-no-shuffle)
            CAM_NO_SHUFFLE=true
            shift
            ;;
        --cam-min-views-outlier)
            CAM_MIN_VIEWS_OUTLIER="$2"
            shift 2
            ;;
        --cam-no-outliers-removal)
            CAM_NO_OUTLIERS_REMOVAL=true
            shift
            ;;
        --cam-no-final-filtering)
            CAM_NO_FINAL_FILTERING=true
            shift
            ;;
        --cam-use-blakezisserman)
            CAM_USE_BLAKEZISSERMAN=true
            shift
            ;;
        --cam-plot-outliers)
            CAM_PLOT_OUTLIERS=true
            shift
            ;;
        --cam-verbose)
            CAM_VERBOSE=true
            shift
            ;;
        --cam-show-extraction)
            CAM_SHOW_EXTRACTION=true
            shift
            ;;
        --cam-plot)
            CAM_PLOT=true
            shift
            ;;
        --cam-show-report)
            CAM_DONT_SHOW_REPORT=false
            shift
            ;;
        # IMU-相机校准参数
        --perform-synchronization)
            IMU_CAM_PERFORM_SYNC=true
            shift
            ;;
        --recompute-extrinsics)
            IMU_CAM_RECOMPUTE_EXTRINSICS=true
            shift
            ;;
        --reprojection-sigma)
            IMU_CAM_REPROJECTION_SIGMA="$2"
            shift 2
            ;;
        --imu-delay-by-correlation)
            IMU_CAM_DELAY_BY_CORRELATION=true
            shift
            ;;
        --imu-models)
            IMU_CAM_MODELS="$2"
            shift 2
            ;;
        --no-time-calibration)
            IMU_CAM_NO_TIME_CALIBRATION=true
            shift
            ;;
        --max-iter)
            IMU_CAM_MAX_ITER="$2"
            shift 2
            ;;
        --recover-covariance)
            IMU_CAM_RECOVER_COVARIANCE=true
            shift
            ;;
        --imu-show-extraction)
            IMU_CAM_SHOW_EXTRACTION=true
            shift
            ;;
        --extraction-stepping)
            IMU_CAM_EXTRACTION_STEPPING=true
            shift
            ;;
        --imu-verbose)
            IMU_CAM_VERBOSE=true
            shift
            ;;
        --imu-show-report)
            IMU_CAM_DONT_SHOW_REPORT=false
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo -e "${RED}Unknown option: $1${NC}"
            usage
            exit 1
            ;;
    esac
done

# Validate required IMU and camera parameters
missing_required=()
if [[ "$IMU_PARAM_PROVIDED" != true ]]; then
    missing_required+=("--imu <FILE>")
fi
if [[ "$CAMERA_YAML_PROVIDED" != true ]]; then
    missing_required+=("--cam <FILE>")
fi
if [[ -z "$CALIBRATION_BAG" && -z "$ROSBAG2_DIR" ]]; then
    missing_required+=("--bag <FILE> 或 --rosbag2 <DIR>")
fi
if [[ -z "$BOARD_CONFIG" ]]; then
    missing_required+=("--target <FILE>")
fi

if [ ${#missing_required[@]} -gt 0 ]; then
    echo -e "${RED}Error: Missing required arguments:${NC}"
    for arg in "${missing_required[@]}"; do
        echo "  - $arg"
    done
    exit 1
fi

# When a camera calibration YAML is provided, ignore any camera topics passed in
if [[ "$CAMERA_YAML_PROVIDED" == true ]]; then
    if [ ${#CAMERA_TOPICS[@]} -gt 0 ]; then
        echo -e "${YELLOW}Ignoring --camera-topic values because --cam/--camera-yaml is provided.${NC}"
    fi
    CAMERA_TOPICS=()
    CAMERA_TOPIC_CUSTOM=false
fi

# Resolve bag resource (handles ROS2 conversion)
prepare_bag

# Prepare run-specific output directory (timestamped within OUTPUT_DIR)
BAG_BASE_NAME=$(basename "${CALIBRATION_BAG%.*}")
RUN_TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
RUN_OUTPUT_DIR="$OUTPUT_DIR/${BAG_BASE_NAME}_${RUN_TIMESTAMP}"
mkdir -p "$RUN_OUTPUT_DIR"

# Main execution
echo -e "${GREEN}=== Camera-IMU Calibration Pipeline ===${NC}"
echo "Configuration:"
echo "  IMU parameter file: $IMU_PARAM_FILE"
echo "  Camera YAML: $CAMERA_YAML"
echo "  Calibration bag: $CALIBRATION_BAG"
echo "  Output directory: $OUTPUT_DIR"
echo "  Run output dir: $RUN_OUTPUT_DIR"
echo "  IMU rate: $RATE_HZ Hz"
echo "  IMU topic: $IMU_TOPIC"
if [[ "$CAMERA_YAML_PROVIDED" == true ]]; then
    echo "  Camera topics: (ignored due to provided camchain)"
else
    echo "  Camera topics: ${CAMERA_TOPICS[*]}"
fi
if [[ "$CAMERA_YAML_PROVIDED" == true ]]; then
    echo "  Camera model: (from camchain file)"
else
    echo "  Camera model(s): ${DEFAULT_CAMERA_MODEL} (auto)"
fi
echo "  Board config: $BOARD_CONFIG"
echo "  Timeoffset padding: $TIME_OFFSET_PADDING s"
echo

# Create output directory and clean old files
mkdir -p "$RUN_OUTPUT_DIR"

# Clean output directory if it has files
if [ -d "$RUN_OUTPUT_DIR" ] && [ "$(ls -A "$RUN_OUTPUT_DIR" 2>/dev/null)" ]; then
    echo -e "${YELLOW}清理输出目录中的旧文件: $RUN_OUTPUT_DIR${NC}"
    rm -rf "$RUN_OUTPUT_DIR"/*
fi

# Step 1: Validate IMU configuration
if [ ! -f "$IMU_PARAM_FILE" ]; then
    echo -e "${RED}Error: IMU configuration file not found: $IMU_PARAM_FILE${NC}"
    exit 1
fi
echo -e "${GREEN}✓ Using existing IMU configuration: $IMU_PARAM_FILE${NC}"

# Step 2: Camera calibration (if needed)
run_camera_calibration

# Step 3: Camera-IMU calibration
run_camera_imu_calibration

echo -e "${GREEN}=== Calibration Pipeline Completed ===${NC}"
echo "Results saved in: $RUN_OUTPUT_DIR"
ls -la "$RUN_OUTPUT_DIR"
