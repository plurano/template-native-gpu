<!-- markdownlint-disable MD013 MD033 MD041 -->
<div align="center">

# template-native-gpu

A project template for native C and C++ code, GPU backends and FFmpeg filters.
For people who want the build, tests, checks and docs in place on day one.

[![Latest release](https://img.shields.io/github/v/release/plurano/template-native-gpu?style=for-the-badge&labelColor=111a35)](https://github.com/plurano/template-native-gpu/releases)
[![CI](https://img.shields.io/github/actions/workflow/status/plurano/template-native-gpu/ci.yml?branch=main&label=CI&style=for-the-badge&labelColor=111a35)](https://github.com/plurano/template-native-gpu/actions/workflows/ci.yml)
[![Licence: EUPL-1.2](https://img.shields.io/badge/licence-EUPL--1.2-3b82f6?style=for-the-badge&labelColor=111a35)](LICENSE)

[Documentation](https://plurano.github.io/template-native-gpu/) · [Releases](https://github.com/plurano/template-native-gpu/releases) · [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Support](SUPPORT.md)

<picture>
  <source media="(max-width: 600px)" srcset="docs/assets/readme-phone.png">
  <img src="docs/assets/readme.png" width="100%" alt="template-native-gpu — one mould, many builds. An open casting mould beside a furnace and five gears.">
</picture>

</div>

> **Status of `main`:** a [release](https://github.com/plurano/template-native-gpu/releases) can be behind it.
> Release 0.2.0 has only a placeholder for the FFmpeg patch.
> CI builds and tests `libproject` (append-only side-data ABI), the FFmpeg
> `n8.1.1` Vulkan filter patches and the GPU dispatch layer.
> Nothing runs on a GPU there: CUDA, HIP and SYCL are tested as stubs, Metal
> is compiled on macOS, and the Vulkan reference shader is compiled only.
> With its SDK enabled, only SYCL runs a kernel; the CUDA, HIP and Metal code
> returns `-ENOSYS` until you add the driver calls. The compute is deliberately
> trivial (a `scale` kernel, a `mean` function) for you to replace, and there
> are no prebuilt library packages.

## Why

Starting a C or C++ GPU project requires wiring Meson, five vendor toolchains,
FFmpeg patches, forward-compatible side-data framing, sanitizers, supply-chain
attestations and REUSE licensing before writing domain code. This template puts
that layer in place on day one, with `-ENOSYS` stubs so every target compiles
and passes tests without a GPU or GPU SDK installed.

## Start

Needs `meson` 0.63 or newer, `ninja`, C11/C++20 compilers, `pkg-config` and
`glslangValidator` (no GPU, no GPU SDK). On macOS the second line also needs
Xcode, or `-Denable_metal=disabled`:

```bash
meson setup build && meson compile -C build && meson test -C build
meson setup build-gpu examples/full-gpu-matrix/core && meson test -C build-gpu
```

```text
1/2 interop-abi            OK
2/2 shader-project-compile OK
Ok:                 2
Fail:               0

1/2 gpu-dispatch           OK
2/2 sycl-dispatch-strategy OK
Ok:                 2
Fail:               0
```

To begin a project from it, create a repository from the template (or clone
it), sweep the `project` / `PROJECT` / `libproject` / `proj_` / `PROJ_` /
`your-org` / `myproject` placeholders, regenerate the side-data UUID and
replace the site settings in `mkdocs.yml`; see
[Use the template](https://plurano.github.io/template-native-gpu/use-the-template/).

## How it works

```mermaid
%%{init: {'theme': 'base', 'themeVariables': {'fontFamily': 'ui-sans-serif, Segoe UI, Helvetica, Arial, sans-serif', 'fontSize': '15px', 'primaryColor': '#111a35', 'primaryTextColor': '#e2e8f0', 'primaryBorderColor': '#3b82f6', 'lineColor': '#3b82f6', 'edgeLabelBackground': '#111a35', 'tertiaryColor': '#0b1020'}}}%%
flowchart TD
  classDef input fill:#0b1020,stroke:#06b6d4,stroke-width:2px,color:#e2e8f0
  classDef step fill:#111a35,stroke:#3b82f6,stroke-width:2px,color:#e2e8f0
  classDef decide fill:#111a35,stroke:#8b5cf6,stroke-width:2px,color:#e2e8f0

  A["FFmpeg AVFrame<br/>in Vulkan VRAM"]:::input --> B["vf_project_vulkan<br/>compute + SEI pack"]:::step
  B --> C["libproject ABI<br/>append-only reader"]:::step

  D["Host dispatch call<br/>env strategy pick"]:::input --> E{"Backend SDK<br/>enabled?"}:::decide
  E -->|yes| F["SYCL runs a kernel<br/>CUDA, HIP and Metal<br/>wait for your code"]:::step
  E -->|no| G["stubs.c returns<br/>-ENOSYS without SDK"]:::step
```

## Documentation

| Page | What it answers |
| --- | --- |
| [Getting started](https://plurano.github.io/template-native-gpu/getting-started/) | How do I build and test both variants without a GPU SDK? |
| [Use the template](https://plurano.github.io/template-native-gpu/use-the-template/) | Which placeholders, UUIDs, `mkdocs.yml` keys and repo settings do I rename? |
| [What's inside](https://plurano.github.io/template-native-gpu/whats-inside/) | What ships in the cross-cutting layer and the two load-bearing patterns? |
| [Architecture](https://plurano.github.io/template-native-gpu/architecture/overview/) | How do `libproject`, `vf_project_*` and the GPU dispatch containers fit together? |
| [Principles](https://plurano.github.io/template-native-gpu/principles/) | Which Power-of-10, CERT-C, testing and supply-chain rules gate merges? |
| [Interop ABI](https://plurano.github.io/template-native-gpu/api/interop-abi/) | How does the append-only `ProjSideData` blob evolve across versions? |
| [Build and test](https://plurano.github.io/template-native-gpu/development/build/) | How do I enable CUDA, HIP, Metal, SYCL, sanitizers or the FFmpeg patch build? |
| [Decisions](https://plurano.github.io/template-native-gpu/adr/) | Why were these ABI, patch-stack, GPU-stub and licence choices made? |
| [Status](https://plurano.github.io/template-native-gpu/roadmap/) | What has landed on `main` and what is left to downstream projects? |

## The name

`template-native-gpu` says what it is: a reusable project template for native C
and C++ host code paired with GPU compute kernels. The name joins its role
(`template`) with its two execution layers (`native` and `gpu`) in kebab-case.
Pronounce it as the English words "template" and "native" followed by the
letters "G-P-U" (`/ˈtɛmpleɪt ˈneɪtɪv ˌdʒiːpiːˈjuː/`).

## Contribute

Read [CONTRIBUTING.md](CONTRIBUTING.md),
[docs/development/build.md](docs/development/build.md) and
[docs/development/adr-workflow.md](docs/development/adr-workflow.md) before
opening a pull request. Local checks named in [AGENTS.md](AGENTS.md); the last
one needs [`praetorctl`](https://github.com/tekmora/praetor):

```bash
pre-commit run --all-files
meson test -C build --suite=fast
make verify-all
```

## Licence

- Code, configuration and tooling: `EUPL-1.2` ([LICENSE](LICENSE)).
- Documentation text: `CC-BY-SA-4.0`.
- FFmpeg filter sources and patches (`ffmpeg-patches/files/`,
  `ffmpeg-patches/*.patch`): `LGPL-2.1-or-later`, because they become part of
  FFmpeg; FFmpeg's copyright applies next to the authors'.
- `CODE_OF_CONDUCT.md`: `CC-BY-4.0` (Contributor Covenant).
- Fonts under `docs/assets/fonts/`: `OFL-1.1`.

[`REUSE.toml`](REUSE.toml) maps every file to its licence and `reuse lint`
verifies it; licence texts are in [`LICENSES/`](LICENSES/). See also
[NOTICE](NOTICE) and [ADR-0005](docs/adr/0005-eupl-licence.md).

## Further checks

<!-- markdownlint-disable MD013 -->
[![Security](https://img.shields.io/github/actions/workflow/status/plurano/template-native-gpu/security-scans.yml?branch=main&label=Security&style=for-the-badge&labelColor=111a35)](https://github.com/plurano/template-native-gpu/actions/workflows/security-scans.yml)
[![OpenSSF Best Practices](https://img.shields.io/cii/level/16159?label=OpenSSF%20Best%20Practices&style=for-the-badge&labelColor=111a35)](https://www.bestpractices.dev/projects/16159)
<!-- markdownlint-enable MD013 -->

## Governance

<!-- praetor:readme-governance:start -->
![HISS Adopted][praetor-hiss-badge]

Praetor manages this repository's declared governance policy. This managed
block records adoption state; it is not a verification certificate.

**Verification**: `make verify-all` runs the repository's configured
verification cascade.

**HISS Audit**: `praetorctl audit` enforces policy, generated-surface
integrity, and the debt ratchet.

**Context Sync**: `praetorctl compile-context --verify` verifies every
generated agent context against `AGENTS.md`.

**Debt Baseline**: `.standards-baseline.json` anchors the debt ratchet at
10 recorded infractions; audit forbids growth.

[praetor-hiss-badge]: https://img.shields.io/badge/Standards-HISS%20Adopted%20(10%20baselined)-yellow
<!-- praetor:readme-governance:end -->
