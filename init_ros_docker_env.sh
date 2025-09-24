#!/bin/bash
# 初始化ROS与Docker环境的辅助脚本
# 用法：./init_ros_docker_env.sh [--use-docker] [--skip-docker-install]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log() {
    local level="$1"; shift
    printf "%b[%s]%b %s\n" "${BLUE}" "$level" "${NC}" "$*"
}

log_warn() {
    printf "%b[WARN]%b %s\n" "${YELLOW}" "${NC}" "$*"
}

log_error() {
    printf "%b[ERROR]%b %s\n" "${RED}" "${NC}" "$*" >&2
}

AUTO_INSTALL_DOCKER=true
KALIBR_IMAGE=""
KALIBR_IMAGE_LIST_FILE="${SCRIPT_DIR}/kalibr_docker_images.txt"
declare -a KALIBR_IMAGE_MIRRORS=()

while [[ $# -gt 0 ]]; do
    case $1 in
        --install-docker)
            AUTO_INSTALL_DOCKER=true
            shift
            ;;
        --skip-docker-install)
            AUTO_INSTALL_DOCKER=false
            shift
            ;;
        --kalibr-image)
            KALIBR_IMAGE="$2"
            shift 2
            ;;
        --kalibr-mirror)
            KALIBR_IMAGE_MIRRORS+=("$2")
            shift 2
            ;;
        --kalibr-image-list)
            KALIBR_IMAGE_LIST_FILE="$2"
            shift 2
            ;;
        -h|--help)
            cat <<'USAGE'
Usage: ./init_ros_docker_env.sh [--skip-docker-install] [--kalibr-image IMAGE]
                                [--kalibr-mirror IMAGE] [--kalibr-image-list FILE]

  --install-docker       兼容选项；默认已自动安装 Docker
  --skip-docker-install  跳过自动安装 docker.io
  --kalibr-image IMAGE   指定 Kalibr Docker 镜像名称
  --kalibr-mirror IMAGE  追加 Kalibr 镜像镜像地址，可重复传入
  --kalibr-image-list FILE  指定镜像列表文件（默认：脚本目录下的 kalibr_docker_images.txt）
  -h, --help             显示帮助

说明：
  默认使用Docker模式，专注于Docker环境的设置和Kalibr镜像准备

脚本会执行：
  1. 检查并自动安装 Docker（可用 --skip-docker-install 禁用）
  2. 检查并拉取 Kalibr Docker 镜像（根据列表按顺序拉取）
  3. 配置Docker用户权限和环境
USAGE
            exit 0
            ;;
        *)
            log_error "Unknown option: $1"
            exit 1
            ;;
    esac
done



ensure_kalibr_docker_image() {
    if ! command -v docker >/dev/null 2>&1; then
        log_warn "未检测到 docker，跳过 Kalibr 镜像检查"
        return 0
    fi

    # 跳过默认镜像检查，直接从文件获取镜像列表

    local -a raw_candidates=()
    # 跳过默认的 KALIBR_IMAGE，直接从 txt 文件获取镜像列表

    if [[ -f "$KALIBR_IMAGE_LIST_FILE" ]]; then
        log "INFO" "读取镜像列表：$KALIBR_IMAGE_LIST_FILE"
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="${line%%#*}"
            line=$(printf '%s' "$line" | xargs 2>/dev/null || true)
            if [[ -n "$line" ]]; then
                raw_candidates+=("$line")
            fi
        done < "$KALIBR_IMAGE_LIST_FILE"
    else
        log_warn "未找到镜像列表文件：$KALIBR_IMAGE_LIST_FILE"
    fi

    if [[ ${#KALIBR_IMAGE_MIRRORS[@]} -gt 0 ]]; then
        raw_candidates+=("${KALIBR_IMAGE_MIRRORS[@]}")
    fi

    declare -A seen=()
    local -a candidates=()
    local candidate=""
    for candidate in "${raw_candidates[@]}"; do
        [[ -z "$candidate" ]] && continue
        if [[ -z "${seen[$candidate]:-}" ]]; then
            candidates+=("$candidate")
            seen[$candidate]=1
        fi
    done

    if [[ ${#candidates[@]} -eq 0 ]]; then
        log_error "没有可用的 Kalibr 镜像候选项"
        return 1
    fi

    # 输出从 txt 文件获取的镜像列表并自动拉取
    if [[ ${#candidates[@]} -gt 0 ]]; then
        log "INFO" "从 txt 文件获取到以下 Docker 镜像："
        local pulled=false
        for candidate in "${candidates[@]}"; do
            echo "  - $candidate"
            if docker image inspect "$candidate" >/dev/null 2>&1; then
                log "INFO" "本地已存在镜像：$candidate"
                pulled=true
            else
                log "INFO" "开始自动拉取镜像：$candidate"
                if docker pull "$candidate"; then
                    log "INFO" "镜像拉取成功：$candidate"
                    pulled=true
                    break
                else
                    log_warn "镜像拉取失败：$candidate"
                fi
            fi
        done

        if [[ "$pulled" == true ]]; then
            log "INFO" "Kalibr Docker 镜像准备完成"
        else
            log_error "所有镜像拉取失败"
            return 1
        fi
    else
        log_warn "未从 txt 文件获取到任何镜像"
        return 1
    fi

    return 0
}

install_docker() {
    if command -v docker >/dev/null 2>&1; then
        log "INFO" "Docker 已安装"
        return 0
    fi

    if ! $AUTO_INSTALL_DOCKER; then
        log_warn "未检测到 docker，已根据 --skip-docker-install 跳过自动安装"
        return 0
    fi

    if ! command -v sudo >/dev/null 2>&1; then
        log_error "系统缺少 sudo，无法自动安装 docker.io"
        return 1
    fi

    if ! command -v apt-get >/dev/null 2>&1; then
        log_error "系统缺少 apt-get，无法自动安装 docker.io"
        return 1
    fi

    log "INFO" "未检测到 docker，自动安装 docker.io"
    if ! sudo apt-get update; then
        log_error "执行 apt-get update 失败，无法安装 docker.io"
        return 1
    fi

    if ! sudo apt-get install -y docker.io; then
        log_error "安装 docker.io 失败"
        return 1
    fi

    if command -v systemctl >/dev/null 2>&1; then
        sudo systemctl enable docker >/dev/null 2>&1 || log_warn "无法启用 docker 服务"
        sudo systemctl start docker >/dev/null 2>&1 || log_warn "无法启动 docker 服务"
    fi

    if command -v docker >/dev/null 2>&1; then
        log "INFO" "Docker 安装完成"
    else
        log_warn "安装 docker 后仍未检测到 docker 命令"
    fi
}

post_install_hint() {
    if command -v docker >/dev/null 2>&1; then
        if ! groups "$USER" | grep -qw docker; then
            log_warn "当前用户不在 docker 组，可执行：sudo usermod -aG docker $USER && newgrp docker"
        fi
        log "INFO" "Docker 版本：$(docker --version 2>/dev/null || echo '获取失败')"
    fi

    log "INFO" "ROS 发行版：${ROS_DISTRO:-未设置}"
}

main() {
    log "INFO" "Docker 模式初始化，专注于Docker环境设置"

    install_docker

    if ! ensure_kalibr_docker_image; then
        log_warn "Kalibr Docker 镜像准备失败，可手动拉取或使用 --kalibr-mirror"
    fi

    post_install_hint

    log "INFO" "Docker 环境已就绪，可运行标定脚本"
    log "INFO" "环境检查完成"
}

main "$@"
