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
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
PATCHDIR="$(dirname "$HERE")"
FFMPEG_REPO="${FFMPEG_REPO:-$HOME/dev/ffmpeg}"
BASE_TAG="${BASE_TAG:-n8.1.1}"
WORKTREE="${WORKTREE:-/tmp/project-ffmpeg-test}"
JOBS="${JOBS:-$(nproc)}"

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
  "${configure_args[@]}" \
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

if [[ -z "${KEEP_WORKTREE:-}" ]]; then
  git -C "$FFMPEG_REPO" worktree remove --force "$WORKTREE"
fi
echo "OK"
