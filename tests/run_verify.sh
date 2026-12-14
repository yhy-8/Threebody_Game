#!/usr/bin/env bash
set -euo pipefail

# Threebody_Game 一键全量自动化与实机视觉回归验证脚本
# 用法：
#   ./tests/run_verify.sh [--all | --headless | --visual] [--shot-dir <dir>]
# 环境变量：
#   GODOT_BIN            指定 Godot 可执行文件（默认 godot）
#   THREEBODY_SHOT_DIR   指定 9 张实机截图输出目录（默认 /tmp/threebody_verify_shots）
#   PRESERVE_GODOT_HOME  设为 1 时不重写 HOME / XDG_* 临时隔离目录

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
GODOT_BIN="${GODOT_BIN:-godot}"
MODE="all"
SHOT_DIR="${THREEBODY_SHOT_DIR:-/tmp/threebody_verify_shots}"

usage() {
	cat <<'EOF'
用法: ./tests/run_verify.sh [选项]

选项:
  --all              执行全部 6 项验证（5 项无头测试 + Vulkan 实机 9 图视觉回归，默认）
  --headless         仅执行 5 项无头门禁测试（--quit / core_sim / playthrough / persistence / ui_flow）
  --visual           仅执行 Vulkan 实机视觉回归（1920x1080 & 1280x720 零重叠检测 + 9 张 PNG 截图）
  --shot-dir <dir>   指定实机截图输出目录（默认 /tmp/threebody_verify_shots）
  -h, --help         显示此帮助信息
EOF
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--all)
			MODE="all"
			shift
			;;
		--headless)
			MODE="headless"
			shift
			;;
		--visual)
			MODE="visual"
			shift
			;;
		--shot-dir)
			if [[ $# -lt 2 ]]; then
				echo "[ERROR] --shot-dir 需要指定目录路径" >&2
				exit 2
			fi
			SHOT_DIR="$2"
			shift 2
			;;
		-h|--help)
			usage
			exit 0
			;;
		*)
			echo "[ERROR] 未知参数: $1" >&2
			usage >&2
			exit 2
			;;
	esac
done

if ! command -v "${GODOT_BIN}" >/dev/null 2>&1; then
	echo "[ERROR] 找不到 Godot 可执行文件: ${GODOT_BIN}" >&2
	exit 127
fi

# 沙箱/只读 HOME 环境下隔离 Godot 数据/配置/缓存目录，避免权限报错
if [[ "${PRESERVE_GODOT_HOME:-0}" != "1" ]]; then
	export HOME="/tmp/godot_home"
	export XDG_DATA_HOME="/tmp/godot_home/data"
	export XDG_CONFIG_HOME="/tmp/godot_home/config"
	export XDG_CACHE_HOME="/tmp/godot_home/cache"
	mkdir -p "${XDG_DATA_HOME}" "${XDG_CONFIG_HOME}" "${XDG_CACHE_HOME}"
fi

PASSED=()

run_headless_stage() {
	local label="$1"
	shift
	echo "============================================================"
	echo "[VERIFY] ${label}"
	echo "============================================================"
	"${GODOT_BIN}" --headless --path "${PROJECT_ROOT}" "$@"
	PASSED+=("${label}")
}

run_visual_stage() {
	echo "============================================================"
	echo "[VERIFY] 6/6 visual_verify_test (1920x1080 & 1280x720 + 11 PNG)"
	echo "============================================================"
	mkdir -p "${SHOT_DIR}"
	export THREEBODY_SHOT_DIR="${SHOT_DIR}"

	local cmd=("${GODOT_BIN}" --path "${PROJECT_ROOT}" --resolution 1920x1080 res://tests/visual_verify_test.tscn)
	if [[ -n "${DISPLAY:-}" ]]; then
		"${cmd[@]}"
	elif [[ -S /tmp/.X11-unix/X0 ]]; then
		DISPLAY=:0 "${cmd[@]}"
	elif command -v xvfb-run >/dev/null 2>&1; then
		xvfb-run -a "${cmd[@]}"
	else
		echo "[ERROR] 未检测到可用 X11 显示环境（DISPLAY 未设置、/tmp/.X11-unix/X0 不存在且无 xvfb-run）。" >&2
		echo "        如需在纯无头环境执行逻辑回归，请运行: ./tests/run_verify.sh --headless" >&2
		exit 1
	fi
	PASSED+=("6/6 visual_verify_test")
}

if [[ "${MODE}" == "all" || "${MODE}" == "headless" ]]; then
	run_headless_stage "1/6 parse_and_startup (--quit)" --quit
	run_headless_stage "2/6 core_sim_test" res://tests/core_sim_test.tscn
	run_headless_stage "3/6 playthrough_verify_test (零作弊前中期通关)" res://tests/playthrough_verify_test.tscn
	run_headless_stage "4/6 persistence_test (schema 22 往返)" res://tests/persistence_test.tscn
	run_headless_stage "5/6 ui_flow_test" res://tests/ui_flow_test.tscn
fi

if [[ "${MODE}" == "all" || "${MODE}" == "visual" ]]; then
	run_visual_stage
fi

echo ""
echo "============================================================"
echo "[PASS] 全部选定验证项均已零报错通过 (${#PASSED[@]} 项):"
for item in "${PASSED[@]}"; do
	echo "  ✓ ${item}"
done

if [[ "${MODE}" == "all" || "${MODE}" == "visual" ]]; then
	echo ""
	echo "[SHOTS] 实机截图目录: ${SHOT_DIR}"
	for shot in \
		01_cover_title.png \
		02_start_menu.png \
		03_global_soft_fog.png \
		04_micro_colony_construction.png \
		05_overlay_thermal_softfog.png \
		06_hub_automation_disconnected.png \
		07_tech_tree_empirical.png \
		08_starmap_intermittent_obs.png \
		09_blueprint_cancel.png \
		10_conduit_inspector.png \
		11_hub_network_highlight.png; do
		if [[ -f "${SHOT_DIR}/${shot}" ]]; then
			echo "  - ${SHOT_DIR}/${shot}"
		else
			echo "  [WARN] 缺失预期截图: ${SHOT_DIR}/${shot}" >&2
			exit 1
		fi
	done
	echo ""
	echo "[NEXT] 请对照 docs/验证方案.md 逐张人工/AI 审验上述 11 张 PNG 截图！"
fi
echo "============================================================"
