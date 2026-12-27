# What's inside

`template-native-gpu` pairs the cross-cutting engineering layer of a native C
and C++ GPU repository with two working code layouts. Every kernel and host
function in the template is deliberately trivial — a `scale` kernel and a
`proj_hello_mean` mean function — so you replace the stubs with your real
algorithm and keep the build wiring, ABI framing and CI gates.

## Two code variants

- **Minimal seed** (the repository root) — one C11 shared library
  ([`libproject/`](../libproject/)) with an append-only side-data interop ABI
  and a `proj_hello_mean` stub, a single Vulkan reference compute shader
  ([`libproject/shaders/project.comp`](../libproject/shaders/project.comp)),
  and an FFmpeg `n8.1.1` patch stack ([`ffmpeg-patches/`](../ffmpeg-patches/)).
  This is what `meson setup build` builds.
- **Full GPU matrix**
  ([`examples/full-gpu-matrix/`](../examples/full-gpu-matrix/README.md)) —
  CUDA, HIP, Metal, SYCL and Vulkan compute-dispatch scaffolding behind one
  host layer, showing each backend's device-code compilation pipeline and the
  `-fsycl` and `-ENOSYS` patterns.

For the container view and data plane, read
[Architecture overview](architecture/overview.md) and
[Engineering principles](principles.md).

## What you get (the cross-cutting layer)

- **Build**: Meson and Ninja, warning-clean C11 and C++20 baseline, and
  `pkg-config` export for `libproject`.
- **CI** ([`.github/workflows/`](../.github/workflows/)): `ci` (build and test
  matrix, format and lint), `security-scans` (CodeQL, semgrep, trivy, gitleaks,
  cargo-deny), `sanitizers` (ASan, UBSan and TSan), `supply-chain`
  (SLSA Build Level 2 provenance, cosign keyless signing and SBOMs),
  `scorecard`, `docker-publish` (calls `docker-build` for multi-arch images and
  provenance), `docs` (strict MkDocs site build on pull requests and on `main`),
  `docs-publish` (GitHub Pages deployment), `reuse`, `release-please`, and
  `required-aggregator` (one job that requires every check on the commit).
- **Quality configuration**: `.clang-format`, `.clang-tidy`, `.semgrep.yml`,
  `.gitleaks.toml`, `.cppcheck-suppressions.txt`, `.codespellrc`,
  `.markdownlint.json`, `.codacy.yml`, `.editorconfig`, `.iwyu.imp`,
  `.pre-commit-config.yaml`, `renovate.json`, `deny.toml`, and
  `release-please-config.json`.
- **Documentation**: ADR template, [ADR workflow](development/adr-workflow.md)
  and five seed ADRs ([Decisions](adr/README.md)), [Principles](principles.md),
  [Architecture overview](architecture/overview.md),
  [Interop ABI reference](api/interop-abi.md), and [`mkdocs.yml`](../mkdocs.yml)
  with self-hosted fonts and CSS.
- **Changelog and ADR scripts**: [`changelog.d/`](../changelog.d/) fragments
  with renderer [`scripts/release/concat-changelog-fragments.sh`][concat], plus
  ADR number allocator
  [`scripts/adr/next-free.sh`](../scripts/adr/next-free.sh).
- **Community health**: [`SECURITY.md`](../SECURITY.md),
  [`GOVERNANCE.md`](../GOVERNANCE.md), [`MAINTAINERS.md`](../MAINTAINERS.md),
  [`CONTRIBUTING.md`](../CONTRIBUTING.md),
  [`CODE_OF_CONDUCT.md`](../CODE_OF_CONDUCT.md), [`SUPPORT.md`](../SUPPORT.md),
  and [`.github/`](../.github/) (`CODEOWNERS`, `FUNDING.yml`, issue forms and
  pull request template).
- **Licence mapping**: `EUPL-1.2` (code, configuration and tooling),
  `CC-BY-SA-4.0` (documentation), `LGPL-2.1-or-later` (FFmpeg filter sources
  and patches), `CC-BY-4.0` (`CODE_OF_CONDUCT.md`), and `OFL-1.1` (fonts under
  `docs/assets/fonts/`), mapped by [`REUSE.toml`](../REUSE.toml); licence texts
  live in [`LICENSES/`](../LICENSES/) alongside [`NOTICE`](../NOTICE).
- **Deploy and containers**: application-agnostic Helm chart
  ([`deploy/helm/project/`](../deploy/helm/project/)) supporting `Deployment`,
  `Job` and `StatefulSet`, GPU node affinity, `ServiceMonitor`, hardened pod
  security and `values.schema.json`; [`.devcontainer/`](../.devcontainer/); and
  development Dockerfiles ([`docker/dev/`](../docker/dev/) for host, CUDA and
  SYCL).
- **AI agents** ([`AGENTS.md`](../AGENTS.md) and [`.claude/`](../.claude/)):
  per-backend reviewer agents, hooks (`block-unsafe-bash`,
  `auto-format-on-edit`, `docs-drift-warn`, `session-start`, `stop`), skills
  (`add-gpu-backend`, `new-adr`, `render-changelog`, `cut-release`,
  `adhd-format`, `caveman`, `social-text`), and a least-privilege
  `settings.json` allowlist.

## The two load-bearing patterns

1. **Append-only interop ABI** —
   [`libproject/include/project/interop.h`][interop-h] (rules R1–R6). New
   fields append at the end of a section or as a new section bit; bump
   `PROJ_ABI_MINOR`; the `_Static_assert` size locks and
   [`libproject/test/interop_test.c`](../libproject/test/interop_test.c) act as
   the backstop so an `N+1`-minor producer's blob stays parseable by an
   `N`-minor consumer. See [ADR-0002](adr/0002-interop-sidedata-abi.md) and
   [Interop ABI reference](api/interop-abi.md).
2. **GPU dispatch, `-ENOSYS` stubs and `-fsycl` propagation** — every backend
   builds on a stock runner without a GPU SDK by linking a `stubs.c`
   translation unit whose entry points return `-ENOSYS` in exact signature
   lockstep with `common.*`. SYCL is single-source and propagates `-fsycl` once
   through `declare_dependency(link_args: ['-fsycl'])` so every link target
   registers device kernels. See [ADR-0004](adr/0004-gpu-backend-dispatch.md)
   and [`examples/full-gpu-matrix/README.md`][matrix-readme].

[concat]: ../scripts/release/concat-changelog-fragments.sh
[interop-h]: ../libproject/include/project/interop.h
[matrix-readme]: ../examples/full-gpu-matrix/README.md
