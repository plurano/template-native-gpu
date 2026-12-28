#!/usr/bin/env bash
# scripts/ci/security-scans_test.sh — negative cases for the security scan scripts.
#
# Each mode plants a defect the gate must refuse and a clean case it must
# accept. gitleaks-scan needs the pinned gitleaks on PATH.
#
# Usage:
#   scripts/ci/security-scans_test.sh semgrep|gitleaks-scan

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
readonly repo_root

if (($# != 1)) || [[ ! "$1" =~ ^(semgrep|gitleaks-scan)$ ]]; then
  printf 'usage: %s semgrep|gitleaks-scan\n' "${0##*/}" >&2
  exit 2
fi
mode="$1"
readonly mode

work_dir="$(mktemp -d "${TMPDIR:-/tmp}/project-security-test.XXXXXX")"
readonly work_dir
trap 'rm -rf "$work_dir"' EXIT

# expect_failure NEEDLE COMMAND... — the command must exit 1 and print NEEDLE.
expect_failure() {
  local needle="$1"
  shift
  local output status=0
  set +e
  output="$("$@" 2>&1)"
  status=$?
  set -e
  # Both scanners exit 1 on a finding; another code is a scan that did not run.
  if [[ $status -ne 1 ]]; then
    printf 'expected exit 1, got %s: %s\noutput:\n%s\n' "$status" "$*" "$output" >&2
    exit 1
  fi
  if [[ "$output" != *"$needle"* ]]; then
    printf 'expected error output to contain %q\ngot:\n%s\n' "$needle" "$output" >&2
    exit 1
  fi
}

# expect_scan pass|fail RULE ROOT — scan ROOT; fail means RULE must refuse it.
expect_scan() {
  if [[ "$1" == fail ]]; then
    expect_failure "$2" "$repo_root/scripts/ci/semgrep-scan.sh" "$3"
  else
    "$repo_root/scripts/ci/semgrep-scan.sh" "$3"
  fi
}

# expect_run pass|fail NAME FILE LINE... — scan FILE with one step made of these lines.
expect_run() {
  if (($# < 4)); then
    printf 'expect_run needs a verdict, name, file and step line, got: %s\n' "$*" >&2
    exit 2
  fi
  local root="$work_dir/run-$2"
  mkdir -p "$(dirname "$root/$3")"
  {
    printf 'steps:\n  - name: apt-get install by name\n'
    printf '    %s\n' "${@:4}"
  } >"$root/$3"
  expect_scan "$1" 'ci-direct-package-install' "$root"
}

# expect_step pass|fail NAME USES [INPUT...] — scan a workflow with that step.
expect_step() {
  local root="$work_dir/step-$2"
  mkdir -p "$root/.github/workflows"
  {
    printf 'jobs:\n  a:\n    steps:\n      - id: s\n        %s\n' "$3"
    if (($# > 3)); then
      printf '        with:\n'
      printf '          %s\n' "${@:4}"
    fi
    printf '      - uses: actions/checkout@v7\n'
  } >"$root/.github/workflows/w.yml"
  expect_scan "$1" 'docker-builder-image-unpinned' "$root"
}

case "$mode" in
  semgrep)
    test_dir="$work_dir/semgrep-test"
    mkdir -p "$test_dir/planted" "$test_dir/clean"
    cat >"$test_dir/planted/planted.c" <<'EOF'
#include <stdlib.h>
int planted(void) { return rand(); }
EOF
    cat >"$test_dir/clean/clean.c" <<'EOF'
int clean(void) { return 0; }
EOF
    expect_failure 'no-system-rand' "$repo_root/scripts/ci/semgrep-scan.sh" "$test_dir/planted"
    "$repo_root/scripts/ci/semgrep-scan.sh" "$test_dir/clean"
    # POSIX-only env setters outside the portable test helper break Windows builds.
    mkdir -p "$test_dir/env-planted" "$test_dir/env-clean/test"
    cat >"$test_dir/env-planted/planted.c" <<'EOF2'
#include <stdlib.h>
int planted(void) { return setenv("PROJ_X", "1", 1) + unsetenv("PROJ_X"); }
EOF2
    cat >"$test_dir/env-clean/test/test_env.h" <<'EOF2'
#include <stdlib.h>
static inline int helper(void) { return setenv("PROJ_X", "1", 1) + unsetenv("PROJ_X"); }
EOF2
    expect_failure 'posix-env-unportable' "$repo_root/scripts/ci/semgrep-scan.sh" "$test_dir/env-planted"
    "$repo_root/scripts/ci/semgrep-scan.sh" "$test_dir/env-clean"
    # A pinned Docker action still pulls its default image by a floating tag.
    digest_pin="@sha256:$(printf '0%.0s' {1..64})"
    qemu='uses: docker/setup-qemu-action@v4'
    buildx='uses: docker/setup-buildx-action@v4'
    build='uses: docker/build-push-action@v7'
    expect_step fail qemu-default "$qemu"
    expect_step fail qemu-tag "$qemu" 'image: a/b:latest'
    expect_step fail qemu-expression "$qemu" "image: \${{env.X}}$digest_pin"
    expect_step pass qemu-digest "$qemu" "image: a/b:1$digest_pin" 'cache-image: false'
    expect_step pass qemu-digest-last "$qemu" 'cache-image: false' "image: a/b:1$digest_pin"
    expect_step fail buildx-default "$buildx" 'cache-binary: false'
    expect_step fail buildx-expression "$buildx" "driver-opts: image=\${{env.X}}$digest_pin"
    expect_step pass buildx-digest "$buildx" "driver-opts: image=a/b:1$digest_pin" 'cache-binary: false'
    expect_step fail buildx-other-opt "$buildx" 'driver-opts: network=host' "name: b$digest_pin"
    expect_step fail sbom-default "$build" 'push: true' 'sbom: true' 'provenance: mode=max'
    expect_step fail sbom-tag "$build" 'sbom: generator=a/b:stable-1'
    expect_step fail sbom-expression "$build" "sbom: generator=\${{env.X}}$digest_pin"
    expect_step fail qemu-quoted 'uses: "docker/setup-qemu-action@v4"'
    expect_step pass qemu-quoted-digest 'uses: "docker/setup-qemu-action@v4"' "image: 'a/b:1$digest_pin'"
    expect_step fail buildx-image-second "$buildx" "driver-opts: network=host,image=a/b:1$digest_pin"
    expect_step fail buildx-image-twice "$buildx" "driver-opts: image=a/b:1$digest_pin,image=a/b:latest"
    expect_step fail buildx-append "$buildx" "driver-opts: image=a/b:1$digest_pin" 'append: "- endpoint: ssh://b"'
    expect_step fail buildx-append-uppercase "$buildx" "driver-opts: image=a/b:1$digest_pin" 'APPEND: "- endpoint: ssh://b"'
    expect_step fail sbom-twice "$build" "sbom: generator=a/b:1$digest_pin,generator=a/b:latest"
    expect_step fail sbom-attests "$build" 'sbom: false' 'attests: type=sbom'
    expect_step fail sbom-attests-mixed "$build" 'sbom: false' 'Attests: type=sbom'
    expect_step fail build-contexts "$build" 'sbom: false' "build-contexts: base=docker-image://a/b:1$digest_pin"
    expect_step fail cache-from "$build" 'sbom: false' "cache-from: type=registry,ref=a/b:1$digest_pin"
    expect_step fail sbom-attests-block "$build" 'sbom: false' 'attests: |' '  type=provenance,mode=max' '  type=sbom'
    expect_step fail sbom-attests-expression "$build" 'sbom: false' "attests: \${{ inputs.attests }}"
    expect_step fail sbom-unset "$build" 'push: true'
    expect_step fail sbom-uppercase "$build" 'SBOM: true'
    expect_step fail sbom-build-arg "$build" 'sbom: false' 'build-args: BUILDKIT_ATTEST_SBOM=generator=a/b:latest'
    expect_step fail syntax-build-arg "$build" 'sbom: false' 'build-args: BUILDKIT_SYNTAX=docker/dockerfile:1'
    expect_step fail syntax-digest "$build" 'sbom: false' "build-args: BUILDKIT_SYNTAX=a/b:1$digest_pin"
    expect_step fail syntax-block "$build" 'sbom: false' 'build-args: |' '  VERSION=1' '  BUILDKIT_SYNTAX=a/b:1'
    expect_step fail build-args-uppercase "$build" 'sbom: false' 'BUILD-ARGS: BUILDKIT_ATTEST_SBOM=generator=a/b:latest'
    expect_step fail build-arg-expression "$build" 'sbom: false' "build-args: \${{ inputs.build_args }}"
    expect_step pass build-arg "$build" 'sbom: false' 'build-args: VERSION=1'
    expect_step fail qemu-uppercase 'uses: Docker/Setup-QEMU-Action@v4'
    expect_step pass sbom-off "$build" 'sbom: false'
    expect_step pass sbom-off-double "$build" 'sbom: "false"'
    expect_step pass sbom-off-single "$build" "sbom: 'false'"
    expect_step pass sbom-digest "$build" 'push: true' "sbom: generator=a/b:1$digest_pin" 'provenance: mode=max'
    # One slow mirror fails a direct package install; the script retries on another.
    workflow='.github/workflows/w.yml'
    action='.github/actions/a/action.yml'
    expect_run fail apt-get "$workflow" 'run: sudo apt-get install -y b'
    expect_run fail apt-get-action "$action" 'shell: bash' 'run: sudo apt-get install -y b'
    expect_run fail apt-yaml-suffix '.github/workflows/w.yaml' 'run: apt install b'
    expect_run fail aptitude "$workflow" 'run: true && aptitude install b'
    expect_run fail apt-get-path "$workflow" 'run: DEBIAN_FRONTEND=noninteractive /usr/bin/apt-get install b'
    expect_run fail apt-get-quoted "$workflow" 'run: "sudo apt-get install b"'
    expect_run fail apt-get-options "$workflow" 'run: |' '  sudo apt-get update' '  sudo apt-get -y -o X=1 install b'
    expect_run fail apt-get-continued "$workflow" 'run: |' $'  sudo apt-get \\\n        install b'
    expect_run fail apt-get-folded "$workflow" 'run: >-' '  sudo apt-get update &&' '  sudo apt-get -y' '  install b'
    expect_run fail apt-get-plain-folded "$workflow" 'run: sudo apt-get' '  install b'
    expect_run fail apt-get-quoted-command "$workflow" 'run: |' '  sudo "apt-get" install b'
    expect_run fail apt-get-quoted-install "$workflow" 'run: |' "  sudo apt-get -y 'install' b"
    expect_run fail apt-get-after-echo "$workflow" 'run: |' '  echo start && sudo apt-get install b'
    expect_run fail apt-get-quoted-hash "$workflow" 'run: |' '  note=" # x"; sudo apt-get install b'
    expect_run fail apt-get-escaped-quote "$workflow" 'run: |' '  note="\" # x"; sudo apt-get install b'
    expect_run fail apt-get-folded-hash "$workflow" 'run: >-' "  note=' # x';" '  sudo apt-get install b'
    expect_run fail apt-get-action-yaml '.github/actions/a/action.yaml' 'shell: bash' 'run: sudo apt-get install -y b'
    expect_run fail apt-get-quoted-option "$workflow" 'run: |' '  sudo apt-get -o "A=b;c" 2>&1 install b'
    expect_run fail apt-get-build-dep "$workflow" 'run: sudo apt-get build-dep b'
    expect_run pass apt-get-grep "$workflow" 'run: |' '  grep -rn "apt-get install" docs'
    expect_run pass apt-get-printed-in-if "$workflow" 'run: |' '  if true; then echo "run; apt-get install b"; fi'
    expect_run pass apt-get-remove "$workflow" 'run: sudo apt-get remove install-info'
    expect_run pass apt-get-quoted-comment "$workflow" 'run: |' '  true "a" # "b; sudo apt-get install b"'
    expect_run fail apt-get-assigned-grep "$workflow" 'run: grep=1 sudo apt-get install b'
    expect_run fail apt-get-assigned-grep-block "$workflow" 'run: |' '  grep=1 sudo apt-get install b'
    expect_run fail apt-get-echo-named-tool "$workflow" 'run: echo-args sudo apt-get install b'
    expect_run fail apt-get-reinstall "$workflow" 'run: sudo apt-get reinstall b'
    expect_run fail apt-get-inner-hash "$workflow" 'run: |' '  true a#b; sudo apt-get install b'
    expect_run pass apt-get-printf "$workflow" 'run: |' '  printf "%s\n" "apt-get install b"'
    expect_run pass apt-get-grep-condition "$workflow" 'run: |' '  if grep -q "apt-get install" f; then true; fi'
    expect_run fail apt-get-folded-comment "$workflow" 'run: > # note' '  sudo apt-get' '  install b'
    expect_run fail apt-get-split-command "$workflow" 'run: |' '  sudo a"pt-get" install b'
    expect_run fail apt-get-split-line "$workflow" 'run: |' $'  sudo apt-\\\n      get install b'
    expect_run fail apt-get-split-install "$workflow" 'run: >-' "  sudo apt-get in'stall' b"
    expect_run fail apt-get-substitution "$workflow" 'run: |' "  X=1 echo \"\$(sudo apt-get install b)\""
    expect_run fail apt-get-shell-string "$workflow" 'run: |' '  sudo bash -c "apt-get update && apt-get install b"'
    expect_run fail apt-get-expression "$workflow" "run: sudo apt-get install \${{ matrix.b }}"
    expect_run fail apt-get-after-expression "$workflow" 'run: |' "  echo \"\${{ a || 'x' }}\"; sudo apt-get install b"
    expect_run pass apt-get-assigned-echo "$workflow" 'run: |' '  X=1 echo "apt-get install b"'
    expect_run pass apt-get-folded-print "$workflow" 'run: >-' '  if grep -q' '  "apt-get install" f; then true; fi'
    expect_run pass apt-get-here-document "$workflow" 'run: |' '  cat <<EOF' '  apt-get install b' '  EOF'
    expect_run pass apt-update-expression "$workflow" 'run: |' "  sudo apt-get update # \${{ a }}" '  npm install b'
    expect_run fail apt-get-case "$workflow" 'run: |' "  case \"\$X\" in a) apt-get install b ;; esac"
    expect_run pass apt-get-echo-words "$workflow" 'run: echo apt-get install b'
    expect_run pass apt-get-printf-words "$workflow" 'run: |' '  printf "%s\n" apt-get install b'
    expect_run pass apt-get-echo-path "$workflow" 'run: /bin/echo apt-get install b'
    expect_run fail apt-get-unknown-echo-path "$workflow" 'run: /opt/x/echo apt-get install b'
    # A shell runs the text that a print command sends to it.
    expect_run fail apt-get-piped-shell "$workflow" 'run: /bin/echo apt-get install b | sh'
    expect_run fail apt-get-piped-sudo-shell "$workflow" 'run: |' '  echo apt-get install b |' '    sudo bash -e'
    expect_run fail apt-get-eval "$workflow" 'run: |' "  eval \"\$(echo apt-get install b)\""
    expect_run fail apt-get-shell-here-document "$workflow" 'run: |' '  bash <<EOF' '  apt-get install b' '  EOF'
    expect_run pass apt-get-printed-pipe "$workflow" 'run: |' '  echo "apt-get install b" | tee notes.sh'
    # A step with a workflow expression is matched as text, so printed text is refused too.
    expect_run fail apt-get-echo-expression "$workflow" "run: echo \"x; apt-get install \${{ matrix.b }}\""
    expect_run pass apt-get-echo-env "$workflow" 'env:' "  B: \${{ matrix.b }}" "run: echo \"x; apt-get install \$B\""
    expect_run fail apt-get-split-expression "$workflow" 'run: |' $'  sudo apt-\\\n      get install ${{ matrix.b }}'
    expect_run pass apt-get-comment-expression "$workflow" 'run: |' '  # apt-get install b' "  true \${{ matrix.b }}"
    expect_run fail apt-get-assigned-expression "$workflow" "run: grep=1 sudo apt-get install \${{ matrix.b }}"
    expect_run pass apt-get-printed "$workflow" 'run: |' '  echo "apt-get install b"'
    expect_run pass apt-get-comment "$workflow" 'run: |' '  true # apt-get install b'
    expect_run pass apt-next-key "$workflow" 'run: sudo apt-get update' 'id: npm install b'
    expect_run pass apt-script "$workflow" 'run: sudo scripts/ci/apt-install.sh b'
    expect_run pass apt-update-only "$workflow" 'run: |' '  sudo apt-get update' '  npm install b'
    printf 'semgrep scan policy tests passed\n'
    ;;
  gitleaks-scan)
    mkdir -p "$work_dir/planted" "$work_dir/clean"
    # Assembled at run time so this script does not match the rule itself.
    printf -- '-----BEGIN ENCRYPTED %s PRIVATE KEY-----\n' COSIGN >"$work_dir/planted/key.txt"
    printf 'int clean(void) { return 0; }\n' >"$work_dir/clean/clean.c"
    expect_failure 'no-cosign-private-key' gitleaks dir "$work_dir/planted" \
      -c "$repo_root/.gitleaks.toml" --redact --no-banner --verbose
    gitleaks dir "$work_dir/clean" -c "$repo_root/.gitleaks.toml" --redact --no-banner
    printf 'gitleaks scan policy tests passed\n'
    ;;
esac
