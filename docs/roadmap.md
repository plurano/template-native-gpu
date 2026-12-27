# Status

The [releases][releases] and [`CHANGELOG.md`](../CHANGELOG.md) say what is out.
Release 0.2.0 has only a placeholder for the FFmpeg patch.

[releases]: https://github.com/plurano/template-native-gpu/releases

## Landed

This list describes `main`, which can be ahead of the current release.

- [x] **Minimal seed** — `libproject` append-only side-data interop ABI,
  `proj_hello_mean` reference function, Vulkan reference compute shader
  (`libproject/shaders/project.comp`), and the cumulative FFmpeg `n8.1.1`
  `vf_project_vulkan` patch stack ([`ffmpeg-patches/`](../ffmpeg-patches/)).
- [x] **Full GPU-matrix example** — CUDA, HIP, Metal, SYCL and Vulkan compute
  dispatch under
  [`examples/full-gpu-matrix/core/`](../examples/full-gpu-matrix/core/) with
  `-ENOSYS` stub translation units, `-fsycl` link propagation, strategy parser,
  picture pool and fuzz target. CI runs the dispatch tests without a GPU:
  CUDA, HIP and SYCL are stubbed, and the macOS job compiles the Metal backend.
- [x] **Cross-cutting layer** — CI matrix, CodeQL/semgrep/trivy/gitleaks scans,
  ASan/UBSan/TSan runs, SLSA Build Level 2 provenance with cosign keyless
  signing and SBOMs, REUSE 3.3 licence mapping, Helm chart, development
  Dockerfiles, agent harness and an MkDocs documentation site on GitHub Pages.

## Deliberate scope limits

- **Illustrative compute only.** Device kernels (`scale`) and host compute
  (`proj_hello_mean`) are stubs by design; adopters replace them with domain
  algorithms after cloning.
- **Source template delivery.** The repository ships no prebuilt binary release
  packages; downstream projects publish their own release artifacts through the
  included `supply-chain` and `docker-publish` workflows.
- **FFmpeg patch constraints.** `vf_project_vulkan` accepts 8-bit and 16-bit
  unshifted pixel formats against FFmpeg `n8.1.1`; upstream Vulkan filter notes
  are tracked in [`ffmpeg-patches/README.md`](../ffmpeg-patches/README.md).
