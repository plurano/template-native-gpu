---
hide:
  - navigation
  - toc
---
<!-- markdownlint-disable MD013 MD033 MD041 -->

<div class="vx-hero" markdown>

<div class="vx-hero__intro" markdown>

# template-native-gpu

A project template for native C and C++ code with GPU backends and FFmpeg
filters. Start a repository with build, tests, checks and documentation in
place on day one.

[Get started](getting-started.md){ .md-button .md-button--primary }
[Use the template](use-the-template.md){ .md-button }

</div>

<div class="vx-hero__command" markdown>

Build and test without a GPU or GPU SDK

```bash
meson setup build
meson compile -C build
meson test -C build
```

</div>

</div>

**Status of `main`:** a
[release](https://github.com/plurano/template-native-gpu/releases) can be
behind it. Release 0.2.0 has only a placeholder for the FFmpeg patch. CI builds
and tests the minimal seed, the FFmpeg `n8.1.1` patches and the GPU dispatch layer.
It runs nothing on a GPU: CUDA, HIP and SYCL are tested as stubs, Metal is
compiled on macOS, the Vulkan reference shader is compiled only, and the FFmpeg
filter runs on Mesa's software Vulkan device. With its SDK enabled, only SYCL
runs a kernel; the CUDA, HIP and Metal code returns `-ENOSYS` until you add the
driver calls. The compute is deliberately trivial for you to replace. See [Status](roadmap.md).

## Start here

<div class="vx-steps" markdown>

1. **Run both builds.** Compile and test the minimal seed and the GPU matrix on
   a stock host in [Getting started](getting-started.md).
2. **Clone and rename.** Sweep the placeholders, regenerate the side-data UUID
   and update `mkdocs.yml` in [Use the template](use-the-template.md).
3. **Tour the contracts.** Inspect the cross-cutting layer and the two
   load-bearing patterns in [What's inside](whats-inside.md).
4. **Enable toolchains.** Turn on CUDA, HIP, Metal, SYCL, sanitizers or the
   FFmpeg patch build in [Build and test](development/build.md).

</div>

## What it does

<div class="grid cards" markdown>

- **[Minimal C11 seed](whats-inside.md#two-code-variants):**
  Ships `libproject`, a Vulkan reference compute shader and a cumulative FFmpeg
  `vf_project_vulkan` patch stack.

- **[Append-only interop ABI](api/interop-abi.md):**
  Packs per-frame metadata into a flat UUID-prefixed byte image so older
  consumers safely parse newer producers.

- **[GPU backend matrix][gpu-matrix]:**
  Wires CUDA, HIP, Metal and SYCL into one library, with `-ENOSYS` stubs when
  SDKs are absent, and compiles a Vulkan reference shader to SPIR-V.

- **[Checks and supply chain](principles.md):**
  Enforces Power-of-10 and CERT-C rules, sanitizers, static scans, REUSE
  licensing and SLSA Build Level 2 provenance.

</div>

[gpu-matrix]: architecture/overview.md#gpu-dispatch-matrix-variant

## How it works

![Template data flow (light theme)](assets/flow.light.svg#only-light)
![Template data flow (dark theme)](assets/flow.dark.svg#only-dark)
