# Use the template

Begin a new project by creating a repository from `plurano/template-native-gpu`
on GitHub (or cloning it and pointing `origin` at your new remote), then run a
case-preserving rename across file contents and paths.

## Clone the repository

```bash
git clone https://github.com/plurano/template-native-gpu.git myproject
cd myproject
```

If you used GitHub's **Use this template** button, clone your new repository
directly instead.

## Placeholder scheme

Rename these identifiers consistently across the tree. Mind the case forms
(`project`, `PROJECT`, `Proj`, `PROJ`):

| Placeholder | Meaning | Example real value |
| --- | --- | --- |
| `project` | Library and product name, lowercase (directories, soname, pkg-config) | `pelorus` |
| `PROJECT` | The same name in prose and display form | `Pelorus` |
| `libproject` | The shared core library directory and `lib<name>.so` | `libpelorus` |
| `proj_` | C function and type prefix (`proj_blob_pack`, `ProjSideData`) | `pel_` / `Pelorus...` |
| `PROJ_` | C macro prefix (`PROJ_OK`, `PROJ_ABI_MINOR`) | `PEL_` / `PELORUS_` |
| `myproject` | The repository and binary name in docs, CI and deploy manifests | `vmafx` |
| `your-org` | The GitHub organisation or owner | `plurano` |

## Rename steps

1. **Inspect matches before editing.** The sweep touches both file contents and
   directory or header paths:

   ```bash
   grep -rl 'project\|PROJECT\|libproject\|Proj\|proj_\|PROJ' . --exclude-dir=.git
   ```

2. **Replace contents and move paths.** Substitute each case form (`project`,
   `PROJECT`, `Proj`, `PROJ`, `libproject`, `proj_`, `PROJ_`), then rename the files
   before their parent directories. For example, Meson looks for both
   `pelorus.h` and `pelorus.comp` after replacing `project` with `pelorus`.
   Run these commands from the repository root before changing the example
   paths in this guide:

   ```bash
   git mv libproject/include/project/project.h libproject/include/project/pelorus.h
   git mv libproject/shaders/project.comp libproject/shaders/pelorus.comp
   git mv libproject/include/project libproject/include/pelorus
   git mv libproject libpelorus
   git mv deploy/helm/project deploy/helm/pelorus
   ```

   Rename the FFmpeg filter files to match their new references as well.
   Keep the Meson functions `project()` and
   `add_project_arguments()` and the method `meson.project_version()`: in
   `project()`, change only the name string. Then run both builds again.

3. **Regenerate the side-data UUID.** Run `uuidgen`. Replace the UUID in the
   comment of [`libproject/include/project/interop.h`][interop-h], and the
   comment and the 16-byte array in
   [`libproject/src/interop.c`](../libproject/src/interop.c), so your
   `AV_FRAME_DATA_SEI_UNREGISTERED` payloads never collide with another
   project's frames.

4. **Replace the documentation site configuration.**
   [`mkdocs.yml`](../mkdocs.yml) currently holds the values of this template's
   own site rather than placeholder tokens. In `mkdocs.yml`, replace the site
   name (`site_name`), description (`site_description`), address (`site_url`),
   repository (`repo_url` and `repo_name`) and `nav`. Local previews use
   the branch in `edit_uri` for source links. Published guides link to the
   commit that built the site. If you publish from another branch,
   update `edit_uri` and the publish workflow together.

5. **Point the public links at your repository.** Replace
   `plurano/template-native-gpu` and `plurano.github.io/template-native-gpu` in
   the badges and links of [`README.md`](../README.md), in
   [`docs/index.md`](index.md), [`docs/roadmap.md`](roadmap.md) and
   [`.bestpractices.json`](../.bestpractices.json). The OpenSSF badge in
   `README.md` belongs to this template: remove it, or put your own project
   number in its two addresses.

6. **Update repository, chart and contact metadata.** Replace `your-org`,
   `myproject`, funding handles, copyright lines and contact details across
   [`.github/`](../.github/), [`SECURITY.md`](../SECURITY.md),
   [`GOVERNANCE.md`](../GOVERNANCE.md), [`MAINTAINERS.md`](../MAINTAINERS.md),
   [`REUSE.toml`](../REUSE.toml) and [`deploy/helm/`](../deploy/helm/).

7. **Choose your code layout.** Keep the minimal root build as-is, or promote
   `examples/full-gpu-matrix/core/` to a top-level `core/` directory as
   described in [`examples/full-gpu-matrix/README.md`][matrix-readme]. Replace
   the trivial `scale` kernel and `proj_hello_mean` function with your domain
   compute.

[interop-h]: ../libproject/include/project/interop.h
[matrix-readme]: ../examples/full-gpu-matrix/README.md

## GitHub Pages

Every push to `main` builds the documentation site and publishes it to GitHub
Pages. GitHub does not copy the Pages setting to a new repository, so the
publish job, and `required-checks` with it, fails on `main` until you choose one
of these.

- **Publish the site.** Open the repository settings, go to **Pages** and set
  the source to **GitHub Actions**.
- **Do without the site.** Delete `.github/workflows/docs-publish.yml`.
  Pull requests still build the pages in `docs.yml`, so a broken link still
  fails. In [`README.md`](../README.md), link to the files under `docs/`, for
  example `docs/getting-started.md`, instead of the site address.

To retry publication, choose **Re-run all jobs**. Each attempt builds a new
package. Retrying only the deploy job fails because it cannot reuse a package
from an earlier attempt.

Before applying the example ruleset to a maintenance branch, check that it
runs **Docs site build** on pull requests. Older branches may lack that job.

A private repository needs a paid GitHub plan for Pages.

## Private vulnerability reporting

Enable private vulnerability reporting in the new repository's security
settings after creation. GitHub does not copy repository settings from a
template repository, and [`SECURITY.md`](../SECURITY.md) names private
vulnerability reporting as the sole disclosure channel.

GitHub offers private vulnerability reporting on public repositories only. If
your new repository is private, replace the reporting channel in
[`SECURITY.md`](../SECURITY.md) and the `Security disclosure` link in
[`.github/ISSUE_TEMPLATE/config.yml`](../.github/ISSUE_TEMPLATE/config.yml)
with a security contact you control.
