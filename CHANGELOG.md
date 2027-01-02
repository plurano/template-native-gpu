# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and this project adheres
to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

release-please maintains this file from Conventional Commits; the
`changelog.d/` fragments are the human-readable staging area (see
`changelog.d/README.md`).

## [0.2.1](https://github.com/plurano/template-native-gpu/compare/v0.2.0...v0.2.1) (2027-01-02)


### Fixed

* **ci:** check .bestpractices.json release claims against the tags ([#81](https://github.com/plurano/template-native-gpu/issues/81)) ([1b86314](https://github.com/plurano/template-native-gpu/commit/1b863145142bac67936538679c06c5c4ae1140ac))
* **ci:** judge only the newest check run per name in required-checks ([#76](https://github.com/plurano/template-native-gpu/issues/76)) ([981c1d4](https://github.com/plurano/template-native-gpu/commit/981c1d485ec82035962498f5c16f47ecece4e644))
* **pages:** pin source links and publish only the current attempt ([#120](https://github.com/plurano/template-native-gpu/issues/120)) ([15bc1db](https://github.com/plurano/template-native-gpu/commit/15bc1dbe2f6ab652d9fbbba1986246ef074234c5))
* **test:** keep example env setup portable to the Windows C runtime ([#80](https://github.com/plurano/template-native-gpu/issues/80)) ([27a56a7](https://github.com/plurano/template-native-gpu/commit/27a56a75639a452d3187fda6b50e439b0538ddf4))

## [0.2.0](https://github.com/golusoris/template-native-gpu/compare/v0.1.0...v0.2.0) (2026-11-15)


### ⚠ BREAKING CHANGES

* **license:** the template is no longer permissively licensed; files are EUPL-1.2 unless REUSE.toml says otherwise.

### chore

* **license:** relicense under EUPL-1.2 with LGPL FFmpeg patches ([#8](https://github.com/golusoris/template-native-gpu/issues/8)) ([7eb56a7](https://github.com/golusoris/template-native-gpu/commit/7eb56a75c856f55e68f363828f63df1cfe829308))


### Fixed

* **deps:** bump filelock to 4.2.1 and virtualenv to 21.14.13 in the dev lock ([#20](https://github.com/golusoris/template-native-gpu/issues/20)) ([bddaaa9](https://github.com/golusoris/template-native-gpu/commit/bddaaa99daaf83bfaa2a4e597c076150d03358d0))
* **deps:** bump virtualenv to 21.14.10 for the symlink and quoting CVEs ([#16](https://github.com/golusoris/template-native-gpu/issues/16)) ([66781ef](https://github.com/golusoris/template-native-gpu/commit/66781efef86a56078948f7ce4eeef7f15d6012d4))
* **deps:** drop semgrep from the dev image lock and pin node ([#24](https://github.com/golusoris/template-native-gpu/issues/24)) ([a5d51d6](https://github.com/golusoris/template-native-gpu/commit/a5d51d6ca64222012fd71acd88c606d9937f29a6))
* **deps:** lock certifi 2026.10.19 for PYSEC-2026-4320 ([#11](https://github.com/golusoris/template-native-gpu/issues/11)) ([6bb0e31](https://github.com/golusoris/template-native-gpu/commit/6bb0e318a8bb978a923be7b6b1ec90fbe36de530))
* **security:** clear the Trivy Dockerfile and Helm findings ([#5](https://github.com/golusoris/template-native-gpu/issues/5)) ([c72a24a](https://github.com/golusoris/template-native-gpu/commit/c72a24a20cf1ff1c42b39925476143a24e0eeaeb))

## [Unreleased]

### Added

* Initial template scaffold: minimal seed (libproject append-only interop ABI +
  Vulkan reference shader + FFmpeg patch stack) and the full GPU-matrix example
  (CUDA/HIP/Metal/SYCL/Vulkan dispatch).

<!-- release-please output uses two blank lines between sections, URL-length bullets, and asterisk bullets. -->
<!-- markdownlint-configure-file {"MD004": {"style": "asterisk"}, "MD012": {"maximum": 2}, "MD013": false} -->
