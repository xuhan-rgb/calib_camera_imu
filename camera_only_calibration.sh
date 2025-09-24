#!/bin/bash

set -euo pipefail

TEMP_BAG_DIR=""

cleanup() {
    if [[ -n "$TEMP_BAG_DIR" && -d "$TEMP_BAG_DIR" ]]; then
        rm -rf "$TEMP_BAG_DIR"
    fi
    if [[ -n "$OUTPUT_DIR" && -d "$OUTPUT_DIR" ]]; then
        echo "校准结果保存在: $OUTPUT_DIR"
        echo "文件列表:"
        ls -la "$OUTPUT_DIR"
    fi
}
trap cleanup EXIT

MODE=""
BAG=""
TARGET="april_6x6_24x24mm.yaml"
BAG_FROM=""
BAG_TO=""
MODELS=""
TOPICS=()
EXTRA_ARGS=()
DOCKER_IMAGE="kalibr:v1.0"
# DOCKER_IMAGE="stereolabs/kalibr:kinetic"
# 创建输出目录（将在解析MODE后设置）
OUTPUT_DIR=""
DOCKER_COMMON_ARGS=()
USER_SPECIFIED_DOCKER_IMAGE=false

# kalibr_calibrate_cameras specific parameters
APPROX_SYNC=""
QR_TOL=""
MI_TOL=""
NO_SHUFFLE=false
NO_OUTLIERS_REMOVAL=false
NO_FINAL_FILTERING=false
MIN_VIEWS_OUTLIER=""
USE_BLAKEZISSERMAN=false
PLOT_OUTLIERS=false
VERBOSE=false
SHOW_EXTRACTION=false
PLOT=false
DONT_SHOW_REPORT=true

usage() {
    cat <<'EOF'
Usage: camera_only_calibration.sh <mono|stereo> [OPTIONS]

快速封装 Kalibr 相机标定命令：
  mono   默认调用 pinhole-radtan 5~20 秒，话题 /camera/fisheye/image_raw
  stereo 默认调用 pinhole-radtan 双目，时间段 5~30 秒，话题 /stereo/left 和 /stereo/right

基本参数：
  --bag FILE             数据包路径 (必填)
  --target YAML          标定板配置，默认 april_6x6_24x24mm.yaml
  --from SEC             bag 起始时间 (可选)
  --to SEC               bag 结束时间 (可选)
  --models M1 [M2 ...]   覆盖相机模型列表
  --topics T1 [T2 ...]   覆盖相机话题列表

图像同步：
  --approx-sync SEC      图像同步时间容差 [s] (默认: 0.02)

校准器设置：
  --qr-tol VAL           QR分解因子容差 (默认: 0.02)
  --mi-tol VAL           互信息容差 (默认: 0.2)
  --no-shuffle           禁用数据集处理顺序随机化
  --min-views-outlier N  统计的最小原始视图数 (默认: 20)

异常值过滤：
  --no-outliers-removal  禁用角点异常值过滤
  --no-final-filtering   禁用后处理过滤
  --use-blakezisserman   启用Blake-Zisserman m-估计器
  --plot-outliers        绘制检测到的异常值

输出控制：
  --verbose              启用详细输出
  --show-extraction      显示标定板提取过程
  --plot                 校准过程中绘图
  --show-report          显示屏幕报告 (默认禁用)

其他：
  --extra "--flag value" 追加传给 Kalibr 的原生参数（可多次）
  --docker-image IMAGE   指定默认 Docker 镜像，并在交互选择时优先显示
  -h, --help             查看帮助

示例：
  ./camera_only_calibration.sh mono --bag data/imu_camera/rosbag2_2025_09_19-04_53_33/ --target calibration_board/checkerboard.yaml --topics /camera_left/image_raw
  ./camera_only_calibration.sh stereo --bag data/imu_camera/rosbag2_2025_09_19-04_53_33/ \
          --target calibration_board/checkerboard.yaml \
          --topics /camera_left/image_raw /camera_right/image_raw \
          --show-extraction
EOF
}

if [[ $# -lt 1 ]]; then
    usage
    exit 1
fi

MODE=$1
shift

case "$MODE" in
    mono)
        BAG_FROM=""
        BAG_TO=""
        MODELS="pinhole-radtan"
        TOPICS=("/camera/fisheye/image_raw")
        OUTPUT_DIR="calibration_results/mono"
        ;;
    stereo)
        BAG_FROM=""
        BAG_TO=""
        MODELS="pinhole-radtan pinhole-radtan"
        TOPICS=("/stereo/left/image_raw" "/stereo/right/image_raw")
        OUTPUT_DIR="calibration_results/stereo"
        ;;
    -h|--help)
        usage
        exit 0
        ;;
    *)
        echo "错误: 第一个参数必须是 mono 或 stereo"
        usage
        exit 1
        ;;
esac

# 创建输出目录
mkdir -p "$OUTPUT_DIR"
OUTPUT_DIR=$(realpath "$OUTPUT_DIR")

# 清理输出目录中的旧文件
if [ -d "$OUTPUT_DIR" ] && [ "$(ls -A "$OUTPUT_DIR" 2>/dev/null)" ]; then
    echo "清理输出目录中的旧文件: $OUTPUT_DIR"
    rm -rf "$OUTPUT_DIR"/*
fi

# 设置Docker参数
DOCKER_COMMON_ARGS=(-e MPLBACKEND=Agg -v "$(pwd)":/workspace -v "$OUTPUT_DIR":/output -v /tmp:/tmp -w /output)

while [[ $# -gt 0 ]]; do
    case "$1" in
        --bag)
            BAG=${2:-}
            shift 2
            ;;
        --target)
            TARGET=${2:-}
            shift 2
            ;;
        --from)
            BAG_FROM=${2:-}
            shift 2
            ;;
        --to)
            BAG_TO=${2:-}
            shift 2
            ;;
        --models)
            shift
            MODELS=""
            while [[ $# -gt 0 && $1 != --* ]]; do
                MODELS+="$1 "
                shift
            done
            MODELS=${MODELS%% }
            continue
            ;;
        --topics)
            shift
            TOPICS=()
            while [[ $# -gt 0 && $1 != --* ]]; do
                TOPICS+=("$1")
                shift
            done
            continue
            ;;
        # 图像同步
        --approx-sync)
            APPROX_SYNC=${2:-}
            shift 2
            ;;
        # 校准器设置
        --qr-tol)
            QR_TOL=${2:-}
            shift 2
            ;;
        --mi-tol)
            MI_TOL=${2:-}
            shift 2
            ;;
        --no-shuffle)
            NO_SHUFFLE=true
            shift
            ;;
        --min-views-outlier)
            MIN_VIEWS_OUTLIER=${2:-}
            shift 2
            ;;
        # 异常值过滤
        --no-outliers-removal)
            NO_OUTLIERS_REMOVAL=true
            shift
            ;;
        --no-final-filtering)
            NO_FINAL_FILTERING=true
            shift
            ;;
        --use-blakezisserman)
            USE_BLAKEZISSERMAN=true
            shift
            ;;
        --plot-outliers)
            PLOT_OUTLIERS=true
            shift
            ;;
        # 输出控制
        --verbose)
            VERBOSE=true
            shift
            ;;
        --show-extraction)
            SHOW_EXTRACTION=true
            shift
            ;;
        --plot)
            PLOT=true
            shift
            ;;
        --show-report)
            DONT_SHOW_REPORT=false
            shift
            ;;
        --extra)
            EXTRA_ARGS+=($2)
            shift 2
            ;;
        --docker-image)
            DOCKER_IMAGE=${2:-}
            USER_SPECIFIED_DOCKER_IMAGE=true
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "未知参数: $1"
            usage
            exit 1
            ;;
    esac
done

if [[ -z "$BAG" ]]; then
    echo "错误: 必须通过 --bag 指定 bag 文件"
    exit 1
fi

prepare_bag() {
    local resource="$1"
    if [[ -d "$resource" ]]; then
        if ! command -v rosbags-convert >/dev/null 2>&1; then
            echo "错误: rosbags-convert 未安装，无法转换 ROS2 bag"
            exit 1
        fi
        TEMP_BAG_DIR=$(mktemp -d "/tmp/rosbag_convert_camera.XXXXXX")
        local converted="$TEMP_BAG_DIR/converted.bag"
        echo "检测到 ROS2 bag 目录，开始转换 -> $converted" >&2
        local convert_cmd=(rosbags-convert --src "$resource" --dst "$converted")
        local exclude_topics=(/events/write_split /parameter_events /rosout)
        for topic in "${exclude_topics[@]}"; do
            convert_cmd+=(--exclude-topic "$topic")
        done
        if ! "${convert_cmd[@]}"; then
            echo "错误: rosbags-convert 转换失败" >&2
            exit 1
        fi
        echo "ROS2 bag 转换完成: $converted" >&2
        echo "$converted"
    elif [[ -f "$resource" ]]; then
        echo "$resource"
    else
        echo "错误: 找不到 bag 资源 $resource"
        exit 1
    fi
}

resolve_path_for_docker() {
    local path="$1"
    if [[ -e "$path" ]]; then
        realpath --relative-to="$(pwd)" "$path"
    else
        echo "$path"
    fi
}

resolve_path_for_workspace() {
    local path="$1"
    if [[ -e "$path" ]]; then
        echo "/workspace/$(realpath --relative-to="$(pwd)" "$path")"
    else
        echo "/workspace/$path"
    fi
}

select_kalibr_docker_image() {
    if ! command -v docker >/dev/null 2>&1; then
        echo "错误: 未检测到 docker 命令，无法运行 Kalibr 容器" >&2
        exit 1
    fi

    if [[ $USER_SPECIFIED_DOCKER_IMAGE == true ]]; then
        echo "已通过 --docker-image 指定默认镜像: $DOCKER_IMAGE"
    fi

    local docker_output=""
    if ! docker_output=$(docker images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null); then
        echo "警告: 无法列出本地 Docker 镜像，继续使用默认镜像: $DOCKER_IMAGE" >&2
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
        echo "未在本地找到包含 kalibr 的 Docker 镜像，继续使用默认镜像: $DOCKER_IMAGE"
        return
    fi

    if [[ ! -t 0 || ! -t 1 ]]; then
        echo "检测到非交互式环境，使用镜像: $DOCKER_IMAGE"
        return
    fi

    echo "检测到以下包含 kalibr 的 Docker 镜像："
    local i=0
    for ((i = 0; i < ${#candidates[@]}; i++)); do
        local idx=$((i + 1))
        local mark=""
        if [[ "${candidates[$i]}" == "$DOCKER_IMAGE" ]]; then
            mark="(默认)"
        fi
        printf "  [%d] %s %s\n" "$idx" "${candidates[$i]}" "$mark"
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
            echo "输入无效，请重新输入。"
        fi
    done

    echo "已选择镜像: $DOCKER_IMAGE"
}

BAG_PATH=$(prepare_bag "$BAG")

TARGET_PATH="$(resolve_path_for_workspace "$TARGET")"
BAG_REL_PATH="$(resolve_path_for_workspace "$BAG_PATH")"

CMD=(kalibr_calibrate_cameras --target "$TARGET_PATH" --bag "$BAG_REL_PATH")

if [[ -n "$BAG_FROM" || -n "$BAG_TO" ]]; then
    CMD+=(--bag-from-to "${BAG_FROM:-0}" "${BAG_TO:-0}")
fi

if [[ -n "$MODELS" ]]; then
    CMD+=(--models $MODELS)
fi

if [[ ${#TOPICS[@]} -gt 0 ]]; then
    CMD+=(--topics "${TOPICS[@]}")
fi

# 图像同步
if [[ -n "$APPROX_SYNC" ]]; then
    CMD+=(--approx-sync "$APPROX_SYNC")
fi

# 校准器设置
if [[ -n "$QR_TOL" ]]; then
    CMD+=(--qr-tol "$QR_TOL")
fi

if [[ -n "$MI_TOL" ]]; then
    CMD+=(--mi-tol "$MI_TOL")
fi

if [[ "$NO_SHUFFLE" == true ]]; then
    CMD+=(--no-shuffle)
fi

if [[ -n "$MIN_VIEWS_OUTLIER" ]]; then
    CMD+=(--min-views-outlier "$MIN_VIEWS_OUTLIER")
fi

# 异常值过滤
if [[ "$NO_OUTLIERS_REMOVAL" == true ]]; then
    CMD+=(--no-outliers-removal)
fi

if [[ "$NO_FINAL_FILTERING" == true ]]; then
    CMD+=(--no-final-filtering)
fi

if [[ "$USE_BLAKEZISSERMAN" == true ]]; then
    CMD+=(--use-blakezisserman)
fi

if [[ "$PLOT_OUTLIERS" == true ]]; then
    CMD+=(--plot-outliers)
fi

# 输出控制
if [[ "$VERBOSE" == true ]]; then
    CMD+=(--verbose)
fi

if [[ "$SHOW_EXTRACTION" == true ]]; then
    CMD+=(--show-extraction)
fi

if [[ "$PLOT" == true ]]; then
    CMD+=(--plot)
fi

if [[ "$DONT_SHOW_REPORT" == true ]]; then
    CMD+=(--dont-show-report)
fi

if [[ ${#EXTRA_ARGS[@]} -gt 0 ]]; then
    for arg in "${EXTRA_ARGS[@]}"; do
        CMD+=($arg)
    done
fi

# 根据--show-extraction参数配置显示
if [[ "$SHOW_EXTRACTION" == true ]]; then
    echo "检测到 --show-extraction 参数，配置显示支持..."

    # 仅配置显示相关选项
    DOCKER_DISPLAY_ARGS=(
        -e DISPLAY=$DISPLAY
        -v /tmp/.X11-unix:/tmp/.X11-unix
        --privileged
        --network host
    )

    FINAL_DOCKER_ARGS=("${DOCKER_COMMON_ARGS[@]}" "${DOCKER_DISPLAY_ARGS[@]}")
else
    echo "无显示参数，使用标准模式..."
    FINAL_DOCKER_ARGS=("${DOCKER_COMMON_ARGS[@]}")
fi

echo "输出目录: $OUTPUT_DIR"
echo "运行命令:"
printf '%s ' "${CMD[@]}"
echo

select_kalibr_docker_image

docker run --rm \
    "${FINAL_DOCKER_ARGS[@]}" \
    "$DOCKER_IMAGE" \
    "${CMD[@]}"
