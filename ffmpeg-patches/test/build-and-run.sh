#!/usr/bin/env bash
#
# build-and-run.sh — apply the PROJECT patch stack to a pristine FFmpeg n8.1.1,
# build, and smoke-test the filters. The CI gate for ffmpeg-patches/.
#
# Copyright 2026 The PROJECT Authors. EUPL-1.2.
#
# Requires: a FFmpeg git checkout, libproject installed (pkg-config), a Vulkan
# loader + headers, and a SPIR-V compiler (libshaderc or libglslang).
# Frame tests also require GNU timeout and Python 3 for the host's ENOSYS.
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

# Limit the source too, so showinfo cannot see extra frames buffered before the output limit.
vk_run() {
  local level="$1" fmt="$2" chain="$3" extra="$4"
  local source="testsrc2=size=322x182:rate=25:duration=0.12"
  local device="vulkan=vk${VULKAN_DEVICE:+:$VULKAN_DEVICE}"
  shift 4
  if [[ "$1" == --odd-420 ]]; then
    # testsrc2 rounds down subsampled sizes. Crop exactly and allocate the planes separately.
    source+=",format=yuv420p,lutyuv=y=64:u=64:v=64,crop=321:181:0:0:exact=1"
    device+=",disable_multiplane=1"
    shift
  fi
  timeout --kill-after=10 120 "$WORKTREE/ffmpeg" -hide_banner -nostdin -nostats -y -loglevel "$level" -xerror \
    -init_hw_device "$device" -filter_hw_device vk \
    -f lavfi -i "$source" -frames:v 3 \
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

# Rawvideo has no frame delimiters, so require exactly three tightly packed frames.
raw_matches() {
  local frame_bytes="$1" value="$2" octal total wrong
  printf -v octal '\\%03o' "$value" || return 1
  total="$(wc -c <"$RAW")" || return 1
  wrong="$(LC_ALL=C tr -d "$octal" <"$RAW" | wc -c)" || return 1
  [[ "$total" -eq $((3 * frame_bytes)) && "$wrong" -eq 0 ]]
}

# Plant a single zero frame and the wrong samples from missing bias (32) and boolean scale (115).
check_raw_rejections() {
  printf '\0' >"$RAW"
  if raw_matches 1 0; then
    echo "raw check accepted one frame"
    exit 1
  fi
  printf '\040\163\123' >"$RAW"
  if raw_matches 1 83; then
    echo "raw check accepted incorrect scale+bias samples"
    exit 1
  fi
}

# Check that scale=0 gives three zero frames of the format's size; $1 = pixel format.
check_zero_bytes() {
  local fmt="$1" frame_bytes
  case "$fmt" in
    nv12 | yuv420p) frame_bytes=$((322 * 182 + 2 * 161 * 91)) ;;
    rgba) frame_bytes=$((322 * 182 * 4)) ;;
    *) return 1 ;;
  esac
  vk_run error "$fmt" "project_vulkan=scale=0," "" -f rawvideo "$RAW" || ff_fail "$fmt" "scale=0 raw output"
  raw_matches "$frame_bytes" 0 || {
    echo "$fmt: scale=0 expected three zero frames of $frame_bytes bytes each"
    exit 1
  }
}

# Check scale+bias on an odd 321x181 yuv420p frame: 8-bit UNORM maps 64 * 0.5 + 255 * 0.2 to 83 in every plane.
check_scale_bias() {
  vk_run error yuv420p "project_vulkan=scale=0.5:bias=0.2," "" --odd-420 -f rawvideo "$RAW" ||
    ff_fail yuv420p "odd scale+bias"
  raw_matches $((321 * 181 + 2 * 161 * 91)) 83 || {
    echo "yuv420p: expected three 321x181 frames with every sample equal to 83"
    exit 1
  }
  if raw_matches $((321 * 181 + 2 * 160 * 90)) 83; then
    echo "yuv420p: raw check accepted rounded-down chroma dimensions"
    exit 1
  fi
}

# A timeout or crash can follow the diagnostic, and an unrelated failure can also return ENOSYS.
refusal_matches() {
  local fmt="$1" status="$2" log="$3"
  [[ "$status" -eq "$enosys_status" && "$log" == *"Unsupported input format $fmt: samples must fill 8 or 16 bits"* ]]
}

# Require the filter to refuse format $1 with its own error and exit status.
check_unsupported_format() {
  local fmt="$1" log status=0
  log="$(vk_run error "$fmt" "project_vulkan=bias=0.2," "" -f null - 2>&1)" || status=$?
  refusal_matches "$fmt" "$status" "$log" || {
    echo "$fmt: expected project_vulkan format error with status $enosys_status, got status $status"
    echo "$log"
    exit 1
  }
  if refusal_matches "$fmt" 124 "$log" || refusal_matches "$fmt" 139 "$log" ||
    refusal_matches "$fmt" "$status" ""; then
    echo "$fmt: refusal check accepted a timeout, crash or missing diagnostic"
    exit 1
  fi
}

# Match the ABI v1.0 header, little-endian PTS, grid/producer, directory and flags=1 summary.
metadata_matches() {
  local uuid="$1" expected_blobs="${2:-3}" line frame=-1 frames=0 count=0 pts
  local header=50524f4a3031000001000000480000000100000001002800
  local producer=0000000050524f4a directory=01000000380000001000000000000000
  local summary=00000000000000000100000000000000
  while IFS= read -r line; do
    if [[ "$expected_blobs" -eq 0 && "$line" == *"UUID=$uuid"* ]]; then
      return 1
    elif [[ "$line" =~ n:[[:space:]]*([0-9]+)[[:space:]]pts: ]]; then
      frame="${BASH_REMATCH[1]}"
      [[ "$frame" == "$frames" ]] || return 1
      frames=$((frames + 1))
    elif [[ "$line" == *"UUID=$uuid" ]]; then
      [[ "$frame" == "$count" ]] || return 1
      printf -v pts '%02x00000000000000' "$frame" || return 1
      IFS= read -r line || return 1
      [[ "$line" == *"User Data=$header$pts$producer$directory$summary" ]] || return 1
      count=$((count + 1))
    fi
  done
  [[ "$frames" -eq 3 && "$count" -eq "$expected_blobs" ]]
}

# Check that showinfo sees the project UUID with meta=1 and not without; $1 = pixel format, $2 = UUID.
check_uuid() {
  local fmt="$1" uuid="$2" log
  log="$(vk_run info "$fmt" "project_vulkan=meta=1," ",showinfo" -f null - 2>&1)" || ff_fail "$fmt" "meta=1 showinfo"
  metadata_matches "$uuid" <<<"$log" || {
    echo "$fmt: expected one valid PROJECT blob on each of three frames"
    exit 1
  }
  if metadata_matches "$uuid" <<<"${log/UUID="$uuid"/}" ||
    metadata_matches "$uuid" <<<"${log/User Data=50524f4a/User Data=}" ||
    metadata_matches "$uuid" <<<"${log/00000000000000000100000000000000/}"; then
    echo "$fmt: metadata check accepted a missing UUID, corrupt header or missing summary"
    exit 1
  fi
  log="$(vk_run info "$fmt" "project_vulkan=meta=0," ",showinfo" -f null - 2>&1)" || ff_fail "$fmt" "meta=0 showinfo"
  metadata_matches "$uuid" 0 <<<"$log" || {
    echo "$fmt: expected three frames without UUID $uuid for meta=0"
    exit 1
  }
  if metadata_matches "$uuid" 0 <<<"${log%* pts:*}"; then
    echo "$fmt: meta=0 check accepted a missing frame"
    exit 1
  fi
}

if [[ -n "${SKIP_FRAME_TEST:-}" ]]; then
  echo "== frame test: SKIPPED (SKIP_FRAME_TEST is set); the shader was not compiled =="
else
  echo "== frame test: identity, zero, odd-size scale+bias and per-frame metadata =="
  uuid="$(project_uuid)"
  RAW="$(mktemp "${TMPDIR:-/tmp}/project-ff-raw.XXXXXX")"
  trap 'rm -f "$RAW"' EXIT
  check_raw_rejections
  check_scale_bias
  # The shell sees the low byte of FFmpeg's AVERROR(ENOSYS).
  enosys_status="$(python3 -c 'import errno; print(256 - errno.ENOSYS)')"
  check_unsupported_format yuv420p10le
  check_unsupported_format p010le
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
