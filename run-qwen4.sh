#!/usr/bin/env bash
# run-qwen4.sh - launch llama-server for Qwen4-35B-A3B (arch: qwen4exp)
# on a CPU-only dual-socket Xeon E5 v4 (AVX2) RHEL 8 host.
#
# Put this next to the built `llama-server` (or set LLAMA_SERVER=/path/to/llama-server).
#
# Quick start:
#   ./run-qwen4.sh                          # auto-download UD-Q4_K_XL via Hugging Face
#   MODEL=/data/...-00001-of-00002.gguf ./run-qwen4.sh
#   QUANT=Q8_0 ./run-qwen4.sh               # use a different quant
#   CTX=32768 THREADS=28 PORT=8080 ./run-qwen4.sh
#   DRY_RUN=1 ./run-qwen4.sh                # print the command, do not run
#
# Any extra arguments are passed straight through to llama-server, e.g.:
#   ./run-qwen4.sh --verbose
#
# Environment:
#   MODEL      Path to the FIRST split shard (llama.cpp loads the rest).
#   HF_REPO    HF repo id      (default: unsloth/Qwen4-35B-A3B-GGUF)
#   QUANT      Quant subfolder (default: UD-Q4_K_XL ; Q8_0 also valid)
#   CTX        Context size    (default: 16384 ; 1M is possible but KV is huge)
#   THREADS    CPU threads     (default: physical cores via lscpu)
#   HOST       Bind address    (default: 0.0.0.0)
#   PORT       Port            (default: 8080)
#   LOAD_MODE  auto|none|mmap|mlock|mmap+mlock (default: mmap)
#   MLOCK      1 = use mmap+mlock and raise memlock limit
#   MMPROJ     Optional mmproj path for image input
#   DRY_RUN    1 = print the command only
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN="${LLAMA_SERVER:-$SCRIPT_DIR/llama-server}"
if [ ! -x "$BIN" ]; then
    BIN="$(command -v llama-server 2>/dev/null || true)"
fi
if [ -z "$BIN" ] || [ ! -x "$BIN" ]; then
    echo "error: llama-server not found. Put it next to this script or set LLAMA_SERVER." >&2
    exit 1
fi

HF_REPO="${HF_REPO:-unsloth/Qwen4-35B-A3B-GGUF}"
QUANT="${QUANT:-UD-Q4_K_XL}"
CTX="${CTX:-16384}"
HOST="${HOST:-0.0.0.0}"
PORT="${PORT:-8080}"
LOAD_MODE="${LOAD_MODE:-mmap}"

# Threads = physical cores (socket,core pairs), which is what serves this MoE best.
if [ -z "${THREADS:-}" ]; then
    THREADS="$(lscpu -p=SOCKET,CORE 2>/dev/null | grep -v '^#' | sort -u | wc -l | tr -d ' ')"
    case "$THREADS" in
        ''|*[!0-9]*|0) THREADS="$(nproc 2>/dev/null || echo 4)" ;;
    esac
fi
THREADS="$(echo "$THREADS" | tr -d ' ')"

NUM_NODES="$(ls -d /sys/devices/system/node/node[0-9]* 2>/dev/null | wc -l | tr -d ' ')"

ARGS=(
    -c "$CTX"
    -t "$THREADS"
    --host "$HOST"
    --port "$PORT"
    --jinja
    -fa auto
    --alias qwen4-35b-a3b
)

# Spread work across both sockets on dual-Xeon NUMA systems.
if [ "${NUM_NODES:-0}" -gt 1 ]; then
    ARGS+=(--numa distribute)
fi

if [ "${MLOCK:-0}" = "1" ]; then
    LOAD_MODE="mmap+mlock"
    ulimit -l unlimited 2>/dev/null || \
        echo "warning: could not raise memlock limit; mlock might fail (run as root or adjust limits.conf)" >&2
fi
ARGS+=(--load-mode "$LOAD_MODE")

if [ -n "${MMPROJ:-}" ]; then
    ARGS+=(--mmproj "$MMPROJ")
fi

if [ -n "${MODEL:-}" ]; then
    MODEL_DESC="$MODEL"
    ARGS+=(-m "$MODEL")
else
    MODEL_DESC="${HF_REPO}:${QUANT}"
    ARGS+=(-hf "${HF_REPO}:${QUANT}")
fi

echo "llama-server : $BIN"
echo "model        : $MODEL_DESC"
echo "ctx / threads: $CTX / $THREADS (physical cores)"
echo "listen       : http://$HOST:$PORT"
echo "load / numa  : $LOAD_MODE / nodes=$NUM_NODES"
echo

if [ "${DRY_RUN:-0}" = "1" ]; then
    printf 'cmd:'; printf ' %q' "$BIN" "${ARGS[@]}" "$@"; echo
    exit 0
fi

exec "$BIN" "${ARGS[@]}" "$@"
