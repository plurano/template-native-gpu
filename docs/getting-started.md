# Getting started

`template-native-gpu` builds and runs its test suites on a stock workstation
without a GPU or any vendor GPU SDK. The compute in this repository is
deliberately trivial — a `scale` kernel and a `proj_hello_mean` mean function —
so you can check the build, ABI framing and dispatch wiring before writing your
own algorithm.

## Prerequisites

- `meson` (`>= 0.63.0`) and `ninja`
- C11 and C++20 compilers (`gcc` or `clang`) and `pkg-config`
- `glslangValidator` (GLSL compiler for the Vulkan reference shader check)

On Linux the default build needs no GPU device and no vendor GPU SDK (CUDA,
ROCm or oneAPI). On macOS the GPU matrix turns the Metal backend on by itself
and needs Xcode; pass `-Denable_metal=disabled` to build it without Xcode.

## Build and test the minimal seed

From the repository root, configure, compile and test `libproject` and the
reference Vulkan shader:

```bash
meson setup build && meson compile -C build && meson test -C build
```

Test summary:

```text
1/2 interop-abi            OK
2/2 shader-project-compile OK

Ok:                 2
Fail:               0
```

`interop-abi` checks the append-only `ProjSideData` wire layout and forward
compatibility (`libproject/test/interop_test.c`). `shader-project-compile`
compiles `libproject/shaders/project.comp` to SPIR-V with `glslangValidator`.

## Build and test the full GPU matrix

Configure and test the GPU dispatch tree under
[`examples/full-gpu-matrix/core/`](../examples/full-gpu-matrix/core/):

```bash
meson setup build-gpu examples/full-gpu-matrix/core && meson test -C build-gpu
```

Test summary:

```text
1/2 gpu-dispatch           OK
2/2 sycl-dispatch-strategy OK

Ok:                 2
Fail:               0
```

A disabled CUDA, HIP, Metal or SYCL backend links its `stubs.c` translation
unit, which returns `-ENOSYS`. An enabled SYCL backend runs its kernel. The
enabled CUDA, HIP and Metal code still returns `-ENOSYS` until you add the
driver calls. Vulkan has no host backend here: the build only
compiles its reference shader. The tests `gpu-dispatch` and
`sycl-dispatch-strategy` cover the `PROJ_<BACKEND>_DISPATCH` parser, once-only
environment snapshot, picture pool and SYCL strategy selector.

## Enable local hooks

Install the local commit gate once in your clone:

```bash
pre-commit install
```

## Next steps

- Clone and rename the placeholders for a new project in
  [Use the template](use-the-template.md).
- Enable individual GPU toolchains, run sanitizers or test the FFmpeg patch
  stack in [Build and test](development/build.md).
- Review the cross-cutting workflows and contracts in
  [What's inside](whats-inside.md).
