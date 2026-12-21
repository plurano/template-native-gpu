#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 The PROJECT Authors
# SPDX-License-Identifier: EUPL-1.2

set -euo pipefail

readonly attempts="${APT_INSTALL_ATTEMPTS-4}"
readonly seconds="${APT_INSTALL_SECONDS-150}"
readonly mirror_file="${APT_MIRROR_FILE-/etc/apt/apt-mirrors.txt}"

if (($# == 0)); then
  printf 'usage: %s <package>...\n' "${0##*/}" >&2
  exit 2
fi
if [[ ! $attempts =~ ^[1-4]$ || ! $seconds =~ ^[1-9][0-9]{0,2}$ ]] || ((seconds > 150)); then
  printf 'apt-install: expected 1-4 attempts and 1-150 seconds\n' >&2
  exit 2
fi

mirrors=()
# Read the mirrors in the order APT tries them; leaves the list empty when it cannot be rotated safely.
load_mirrors() {
  local ordered i
  local entry=$'^([^[:space:]]+)\tpriority:[0-9]+$'
  if [[ ! -s $mirror_file ]]; then
    printf 'apt-install: no mirror file or empty list, skipping rotation\n' >&2
    return
  fi
  # APT picks the lowest priority even when the file is out of order.
  ordered="$(sort -s -t $'\t' -k2,2V -- "$mirror_file")"
  mapfile -t mirrors <<<"$ordered"
  for ((i = 0; i < ${#mirrors[@]}; i++)); do
    if [[ ! ${mirrors[i]} =~ $entry ]]; then
      printf 'apt-install: unexpected mirror format, skipping rotation\n' >&2
      mirrors=()
      return
    fi
    mirrors[i]="${BASH_REMATCH[1]}"
  done
  if ((${#mirrors[@]} == 1)); then
    printf 'apt-install: only one mirror, skipping rotation\n' >&2
  fi
}

# Put the mirror APT tried first at the end, so the next attempt starts on another one.
rotate_mirrors() {
  local i
  if ((${#mirrors[@]} < 2)); then
    return 0
  fi
  mirrors=("${mirrors[@]:1}" "${mirrors[0]}")
  # APT must never see a partially written list or lose read access.
  pending="$(mktemp "$mirror_file.XXXXXX")"
  trap 'rm -f -- "$pending"' EXIT
  for ((i = 0; i < ${#mirrors[@]}; i++)); do
    printf '%s\tpriority:%d\n' "${mirrors[i]}" "$((i + 1))"
  done >"$pending"
  chmod --reference="$mirror_file" "$pending"
  mv -- "$pending" "$mirror_file"
  trap - EXIT
}

load_mirrors
install_args=(-y --no-install-recommends "$@")
for ((attempt = 1; attempt <= attempts; attempt++)); do
  start=$SECONDS
  status=0
  timeout --kill-after=10s "${seconds}s" bash -c \
    'apt-get update && exec apt-get install --download-only "$@"' apt-download "${install_args[@]}" ||
    status=$?
  printf 'attempt=%d status=%d seconds=%d mirror=%s\n' \
    "$attempt" "$status" "$((SECONDS - start))" "${mirrors[0]:-none}"
  if ((status == 0)); then
    # Interrupting dpkg during unpack can leave packages half-installed.
    exec apt-get install "${install_args[@]}"
  fi
  rotate_mirrors
done
printf 'apt-install: download failed after %d attempts\n' "$attempts" >&2
exit 1
