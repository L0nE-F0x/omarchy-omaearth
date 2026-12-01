# Shader provenance

OmaEarth's runtime loads two precompiled Qt Shader Baker (`.qsb`) binaries
next to their GLSL sources:

- `globe.frag` → `globe.frag.qsb`
- `stars.frag` → `stars.frag.qsb`

`GlobeView.qml` references those `.qsb` files from `ShaderEffect.fragmentShader`.

## Pinned tool

| Item | Pin |
|---|---|
| Tool | `/usr/lib/qt6/bin/qsb` |
| Package | `qt6-shadertools` 6.12.0-1 (Arch) |
| Reported version | `qsb 6.12.0` |
| Banner | `Qt Shader Baker (using QShader from Qt 6.12.0)` |

`build-shaders.sh` and `verify-shaders.sh --rebuild` fail closed if `qsb` is
missing or if `qsb --version` is not exactly `qsb 6.12.0`.

## Reproducible build

From this directory, or via `./build-shaders.sh`:

```bash
/usr/lib/qt6/bin/qsb --glsl "120,330,300 es" -o globe.frag.qsb globe.frag
/usr/lib/qt6/bin/qsb --glsl "120,330,300 es" -o stars.frag.qsb stars.frag
```

GLSL 330 and 300 es serve the Omarchy shell's GL 4.6 context. GLSL 120 (with
`GL_EXT_gpu_shader4` and `GL_ARB_shader_texture_lod`, emitted by SPIRV-Cross)
serves contexts that report GL 2.x.

## Independent verification

`SHA256SUMS` records SHA-256 digests of both sources and both binaries.

Integrity of the committed files (no rebuild):

```bash
./verify-shaders.sh
```

Rebuild from the reviewed GLSL with the pinned tool, in a temporary directory,
and require bit-identical `.qsb` digests (this is what CI runs):

```bash
./verify-shaders.sh --rebuild
```

A rebuild that does not match `SHA256SUMS`, or a `qsb` that is not 6.12.0, is a
failure. The shipped artifacts are not overwritten by `--rebuild`.

The GitHub Actions workflow [`.github/workflows/verify-shaders.yml`](../.github/workflows/verify-shaders.yml)
runs that rebuild on every push and pull request that touches `shaders/`. An
Arch Linux container runs [`install-pinned-qsb.sh`](install-pinned-qsb.sh),
which installs `qt6-shadertools` 6.12.0-1 from the
[Arch Linux Archive](https://archive.archlinux.org/packages/q/qt6-shadertools/qt6-shadertools-6.12.0-1-x86_64.pkg.tar.zst)
by pinned URL. Current Arch `extra` ships 6.12.1, so CI must not install the
live package. The script checks the package SHA-256
(`6e7863301b3111a6a9acd8b042b9e5a874c0c289287b3ecdd6209d6d67f6554a`) and
`pacman` verifies the official packager signature (Antonio Rojas,
`9D74 DF6F 91B7 BDAB D581 5CA8 4AC5 588F 941C 2A25`). `qt6-base` comes from
current `extra` because 6.12.0-1 depends on `qt6-base` with no version pin;
the baker itself is the pinned `qsb`. The install and
`verify-shaders.sh --rebuild` both fail closed unless `qsb --version` is
exactly `qsb 6.12.0`. On pushes to `main` the workflow also publishes a
build provenance attestation for the two `.qsb` files
(`gh attestation verify`).

On 1 December 2026 a rebuild with the pinned `qsb 6.12.0` and the flags above
reproduced the shipped binaries bit-identically.
