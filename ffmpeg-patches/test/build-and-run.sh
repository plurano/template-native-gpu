#!/usr/bin/env bash
#
# build-and-run.sh — apply the PROJECT patch stack to a pristine FFmpeg n8.1.1,
# build, and smoke-test the filters. The CI gate for ffmpeg-patches/.
#
# Copyright 2026 The PROJECT Authors. EUPL-1.2.
#
# Requires: a FFmpeg git checkout, libproject installed (pkg-config), a Vulkan
# loader + headers, and a SPIR-V compiler (libshaderc or libglslang).
#
# Env:
#   FFMPEG_REPO  path to a FFmpeg git checkout      (default $HOME/dev/ffmpeg)
#   BASE_TAG     base tag to apply onto             (default n8.1.1)
#   WORKTREE     scratch worktree path              (default /tmp/project-ffmpeg-test)
#   JOBS         make -j value                      (default nproc)
#   COMPILE_DB   capture the filter compile database (default unset)
#   KEEP_WORKTREE keep the patched tree for tooling  (default unset)
#   INTERCEPT_BUILD capture tool                     (default intercept-build)
#   DISABLE_AUTODETECT disable optional auto-detected libraries (default unset)
#   VULKAN_DEVICE  device name or index for the frame test (default: FFmpeg's choice)
#   SKIP_FRAME_TEST  set on a host without a Vulkan device  (default unset)
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
PATCHDIR="$(dirname "$HERE")"
FFMPEG_REPO="${FFMPEG_REPO:-$HOME/dev/ffmpeg}"
BASE_TAG="${BASE_TAG:-n8.1.1}"
WORKTREE="${WORKTREE:-/tmp/project-ffmpeg-test}"
JOBS="${JOBS:-$(nproc)}"

if [[ -z "${SKIP_FRAME_TEST:-}" ]] && ! command -v timeout >/dev/null 2>&1; then
  echo "ERROR: timeout not found; install GNU coreutils (macOS: brew install coreutils, then put its gnubin first in PATH) or set SKIP_FRAME_TEST."
  exit 1
fi

echo "== libproject pkg-config =="
pkg-config --exists libproject || {
  echo "ERROR: libproject not found by pkg-config. Build+install it first:"
  echo "  meson setup build && ninja -C build && ninja -C build install"
  exit 1
}
pkg-config --modversion libproject

echo "== applying patch stack onto $BASE_TAG =="
if [ -e "$WORKTREE" ]; then
  git -C "$FFMPEG_REPO" worktree remove --force "$WORKTREE"
fi
git -C "$FFMPEG_REPO" worktree add --detach "$WORKTREE" "$BASE_TAG"
while read -r p; do
  case "$p" in '' | \#*) continue ;; esac
  echo "  am: $p"
  git -C "$WORKTREE" am --3way "$PATCHDIR/$p"
done <"$PATCHDIR/series.txt"

echo "== configure =="
configure_args=()
if [[ -n "${DISABLE_AUTODETECT:-}" ]]; then
  configure_args+=(--disable-autodetect)
fi
(cd "$WORKTREE" && ./configure \
  --enable-vulkan --enable-libshaderc \
  --disable-doc --disable-programs --enable-ffmpeg \
  ${configure_args[@]+"${configure_args[@]}"} \
  >/tmp/project-ff-configure.log 2>&1) || {
  echo "configure failed; tail:"
  tail -30 /tmp/project-ff-configure.log
  exit 1
}

echo "== single-TU compile (filter only) =="
if [[ -n "${COMPILE_DB:-}" ]]; then
  "${INTERCEPT_BUILD:-intercept-build}" --cdb "$COMPILE_DB" make -C "$WORKTREE" -j"$JOBS" libavfilter/vf_project_vulkan.o
else
  make -C "$WORKTREE" -j"$JOBS" libavfilter/vf_project_vulkan.o
fi

echo "== full build =="
make -C "$WORKTREE" -j"$JOBS"

echo "== smoke test: filter is registered =="
"$WORKTREE/ffmpeg" -hide_banner -filters 2>/dev/null | grep project_vulkan
"$WORKTREE/ffmpeg" -hide_banner -h filter=project_vulkan 2>/dev/null | head -40

# Run three testsrc2 frames through chain $3 in pixel format $2 at log level $1, then $4 filters; the rest are output args.
vk_run() {
  local level="$1" fmt="$2" chain="$3" extra="$4"
  shift 4
  timeout 120 "$WORKTREE/ffmpeg" -hide_banner -nostdin -y -loglevel "$level" -xerror \
    -init_hw_device "vulkan=vk${VULKAN_DEVICE:+:$VULKAN_DEVICE}" -filter_hw_device vk \
    -f lavfi -i testsrc2=size=322x182:rate=25 -frames:v 3 \
    -vf "format=$fmt,hwupload,${chain}hwdownload,format=$fmt${extra}" "$@"
}

# Stop the script with the format and check name when the command that follows fails.
ff_fail() {
  echo "$1: $2: ffmpeg failed"
  exit 1
}

# Print the MD5 of the frames; $1 = pixel format, $2 = filter chain.
frames_md5() {
  vk_run error "$1" "$2" "" -f md5 -
}

# Print the project side-data UUID as dashed lowercase hex, read from libproject's source.
project_uuid() {
  local src hex
  src="$(dirname "$PATCHDIR")/libproject/src/interop.c"
  hex="$(sed -n '/proj_sidedata_uuid\[.*{/,/};/p' "$src" | tr -s ', {}\t' '\n' |
    sed -n 's/^0x\([0-9a-fA-F][0-9a-fA-F]\)$/\1/p' | tr -d '\n' | tr 'A-F' 'a-f')"
  if [[ ${#hex} -ne 32 ]]; then
    echo "ERROR: cannot read 16 UUID bytes of proj_sidedata_uuid from $src" >&2
    exit 1
  fi
  echo "${hex:0:8}-${hex:8:4}-${hex:12:4}-${hex:16:4}-${hex:20:12}"
}

# Check that scale=0 gives a non-empty rawvideo output of only zero bytes; $1 = pixel format.
check_zero_bytes() {
  local fmt="$1" total nonzero
  vk_run error "$fmt" "project_vulkan=scale=0," "" -f rawvideo "$RAW" || ff_fail "$fmt" "scale=0 raw output"
  total="$(wc -c <"$RAW" | tr -d ' ')"
  nonzero="$(tr -d '\0' <"$RAW" | wc -c | tr -d ' ')"
  echo "$fmt: scale=0 bytes $total, nonzero $nonzero"
  [[ "$total" -gt 0 ]] || {
    echo "$fmt: scale=0 produced no output"
    exit 1
  }
  [[ "$nonzero" -eq 0 ]] || {
    echo "$fmt: scale=0 left $nonzero nonzero bytes"
    exit 1
  }
}

# Check that showinfo sees the project UUID with meta=1 and not without; $1 = pixel format, $2 = UUID.
check_uuid() {
  local fmt="$1" uuid="$2" log
  log="$(vk_run info "$fmt" "project_vulkan=meta=1," ",showinfo" -f null - 2>&1)" || ff_fail "$fmt" "meta=1 showinfo"
  [[ "$log" == *"UUID=$uuid"* ]] || {
    echo "$fmt: meta=1 did not attach UUID $uuid"
    exit 1
  }
  log="$(vk_run info "$fmt" "project_vulkan=meta=0," ",showinfo" -f null - 2>&1)" || ff_fail "$fmt" "meta=0 showinfo"
  [[ "$log" != *"UUID=$uuid"* ]] || {
    echo "$fmt: UUID $uuid present without meta=1"
    exit 1
  }
}

if [[ -n "${SKIP_FRAME_TEST:-}" ]]; then
  echo "== frame test: SKIPPED (SKIP_FRAME_TEST is set); the shader was not compiled =="
else
  echo "== frame test: the shader compiles, keeps every plane, zeroes at scale=0, and tags frames =="
  uuid="$(project_uuid)"
  RAW="$(mktemp "${TMPDIR:-/tmp}/project-ff-raw.XXXXXX")"
  trap 'rm -f "$RAW"' EXIT
  for fmt in nv12 yuv420p rgba; do
    source_md5="$(frames_md5 "$fmt" "")" || ff_fail "$fmt" "source md5"
    identity_md5="$(frames_md5 "$fmt" "project_vulkan=meta=1,")" || ff_fail "$fmt" "identity md5"
    echo "$fmt: source $source_md5 identity $identity_md5"
    [[ "$identity_md5" == "$source_md5" ]] || {
      echo "$fmt: identity pass changed the frame"
      exit 1
    }
    check_zero_bytes "$fmt"
    check_uuid "$fmt" "$uuid"
  done
fi

if [[ -z "${KEEP_WORKTREE:-}" ]]; then
  git -C "$FFMPEG_REPO" worktree remove --force "$WORKTREE"
fi
echo "OK"
