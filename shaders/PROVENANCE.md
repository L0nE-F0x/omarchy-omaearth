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

`SHA256SUMS` records SHA-256 digests of both sources and both binaries. Check
them without rebuilding:

```bash
./verify-shaders.sh
# or: sha256sum -c SHA256SUMS
```

On 1 December 2026 a rebuild with the pinned `qsb 6.12.0` and the flags above
reproduced the shipped binaries bit-identically (same SHA-256 digests). If a
rebuild with that tool and those flags does not match `SHA256SUMS`, do not
replace the shipped artifacts without reviewing the source and tool versions.
