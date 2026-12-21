# LibRaw

[![Hex.pm](https://img.shields.io/hexpm/v/libraw.svg)](https://hex.pm/packages/libraw)
[![Docs](https://img.shields.io/badge/hex-docs-blue.svg)](https://hexdocs.pm/libraw)

An Elixir library for native camera RAW decoding on the BEAM, powered by a
[Rustler](https://github.com/rusterlium/rustler) NIF that wraps
[libraw](https://www.libraw.org/).

Open CR2, CR3, NEF, ARW, DNG, RAF and other camera RAW files directly from
Elixir: no Python sidecar, no shelling out to `dcraw` or ImageMagick.

```elixir
{:ok, meta} = LibRaw.metadata("IMG_0042.CR3")
meta.captured_at
# => ~N[2023-06-15 10:32:11]

# The camera's own JPEG preview, for thumbnails and culling
{:ok, %{format: :jpeg, data: jpeg}} = LibRaw.thumbnail("IMG_0042.CR3")

{:ok, %{pixels: pixels, width: w, height: h, colors: c}} =
  LibRaw.decode("IMG_0042.CR3")

# Hand the pixels to Vix / Image for resizing, encoding, etc.
# (With `output_bps: 16`, use :VIPS_FORMAT_USHORT instead.)
{:ok, img} = Vix.Vips.Image.new_from_binary(pixels, w, h, c, :VIPS_FORMAT_UCHAR)
```

Precompiled NIFs ship for macOS and Linux on x86\_64 and ARM, so no Rust
toolchain is needed. You do need libraw itself installed; see below.

## Prerequisites

**libraw must be installed** on every machine that runs `:libraw` — including
machines that use the precompiled NIF:

```bash
# macOS
brew install libraw

# Debian / Ubuntu
apt install libraw-dev
```

> **LGPL compliance:** libraw is dynamically linked at runtime. Distributing
> your application requires that end users can replace the libraw shared
> library. See the [libraw license](https://www.libraw.org/license) for
> details.

Elixir **1.15 or later** is required (`rustler` itself declares `~> 1.15`).

A **Rust toolchain is not required** for the targets listed under *Supported
Platforms* below. For unsupported targets the package falls back to compiling
the NIF from source, which requires Rust and the libraw headers above. You can
also opt into a source build explicitly with `LIBRAW_BUILD=1`.

### libraw version matters

The precompiled NIFs are dynamically linked against a **specific libraw
ABI**, baked in when the release is built:

| Platform | Required libraw | Shipped by |
|----------|-----------------|------------|
| Linux x86\_64 / ARM64 | `libraw_r.so.23` (libraw 0.21.x) | Ubuntu 24.04+, Debian 13+ |
| macOS (both arches) | `libraw_r.25.dylib` (libraw 0.22.x) | current Homebrew `libraw` |

`libraw_r` is libraw's thread-safe build. It comes in the same package as
plain libraw (`libraw-dev` / `brew install libraw`), so there's nothing extra
to install. This library uses it because the BEAM runs several decodes at once.

If your system provides a different major version — Ubuntu 22.04 and Debian 12
ship `libraw_r.so.20` — the precompiled NIF will fail to load with an error like
`libraw_r.so.23: cannot open shared object file`. Install a newer libraw, or
build from source with `LIBRAW_BUILD=1` to link against whatever you have.

On macOS the NIF references Homebrew's default prefix (`/opt/homebrew` on
Apple Silicon, `/usr/local` on Intel) by absolute path. Non-default Homebrew
prefixes, MacPorts, and Nix installs need a source build.

## Installation

Add `:libraw` to your `mix.exs` dependencies:

```elixir
def deps do
  [
    {:libraw, "~> 0.3"}
  ]
end
```

### Supported Platforms

Precompiled NIF binaries are downloaded automatically for:

| Target | Platform |
|--------|----------|
| `aarch64-apple-darwin` | macOS (Apple Silicon) |
| `x86_64-apple-darwin` | macOS (Intel) |
| `x86_64-unknown-linux-gnu` | Linux x86\_64 (glibc, libraw 0.21.x) |
| `aarch64-unknown-linux-gnu` | Linux ARM64 (glibc, libraw 0.21.x) |

MUSL / Alpine Linux is not supported — libraw is not reliable on musl libc.

**Forcing a source build:** set `LIBRAW_BUILD=1` before `mix deps.compile`.
You will also need [Rust installed](https://rustup.rs) and `libraw-dev` headers.

`:rustler` is an *optional* dependency of `:libraw`, so it is not installed on
the precompiled path. A source build needs it in **your** dependency list:

```elixir
def deps do
  [
    {:libraw, "~> 0.3"},
    {:rustler, "~> 0.38", runtime: false}
  ]
end
```

Without it the build fails with `Rustler dependency is needed to force the
build`.

The same thing can be done from config, which is useful when the env var is
awkward to thread through a release build:

```elixir
config :rustler_precompiled, :force_build, libraw: true
```

## Usage

### Decode a RAW file

```elixir
{:ok, image} = LibRaw.decode("/path/to/photo.CR3")
# => %{pixels: <<...>>, width: 6000, height: 4000, colors: 3, bps: 8}

# 16-bit output with linear gamma
{:ok, image16} = LibRaw.decode("/path/to/photo.CR3",
  output_bps: 16,
  gamma: :linear
)

# Custom gamma curve
{:ok, image_custom} = LibRaw.decode("/path/to/photo.NEF",
  gamma: {2.4, 12.92},
  use_camera_wb: true,
  no_auto_bright: true
)

# Half width and height, and much faster
{:ok, small} = LibRaw.decode("/path/to/photo.CR3", half_size: true)
```

#### Options

| Option           | Type                            | Default  | Description                              |
|------------------|---------------------------------|----------|------------------------------------------|
| `use_camera_wb`  | `boolean`                       | `true`   | Use white balance stored in the file     |
| `no_auto_bright` | `boolean`                       | `false`  | Disable automatic brightening            |
| `output_bps`     | `8 \| 16`                      | `8`      | Bits per sample in the output            |
| `gamma`          | `:srgb \| :linear \| {g0, g1}` | `:srgb`  | Gamma curve                              |
| `half_size`      | `boolean`                       | `false`  | Merge each 2×2 sensor block into one pixel instead of demosaicing |

#### Return value

```elixir
%{
  pixels: binary(),         # row-major, interleaved RGB; 16-bit samples are native byte order
  width:  non_neg_integer(),
  height: non_neg_integer(),
  colors: non_neg_integer(), # number of color channels (typically 3)
  bps:    non_neg_integer()  # bits per sample of the output
}
```

### Read metadata without decoding

```elixir
{:ok, meta} = LibRaw.metadata("/path/to/photo.CR3")
# => %{
#      camera_make:  "Canon",
#      camera_model: "EOS R5",
#      captured_at:  ~N[2023-06-15 10:32:11],   # camera clock, no timezone; or nil
#      iso:          400.0,
#      shutter:      0.002,                        # seconds
#      aperture:     2.8,                          # f-number
#      orientation:  0                             # libraw flip code, see below
#    }
```

`orientation` is libraw's `flip` value, **not** an EXIF orientation tag:
`0` = no rotation, `3` = 180°, `5` = 90° counter-clockwise, `6` = 90°
clockwise.

`captured_at` is a `NaiveDateTime` because cameras record local time with no
timezone. libraw itself converts that time using the host machine's timezone,
so the same file gives different instants on different machines; this library
undoes the conversion so every machine gets the time the camera wrote. One
edge case: on a host whose timezone observes daylight saving, a photo taken in
the skipped "spring forward" hour comes back an hour later. Hosts running in
UTC are exact.

### Extract the embedded preview

```elixir
{:ok, preview} = LibRaw.thumbnail("/path/to/photo.CR3")
# => %{format: :jpeg, data: <<0xFF, 0xD8, ...>>, width: 6000, height: 4000,
#      colors: nil, bps: nil}

File.write!("preview.jpg", preview.data)
```

Nearly every camera embeds a JPEG preview in its RAW files, often at or near
full resolution. Reading it skips decoding entirely, so it's the fast path for
thumbnails, galleries and culling. The preview is what the camera rendered
(its picture style and white balance, not `decode/2`'s options) and is **not**
rotated; apply `orientation` from `metadata/1`.

`format` is `:jpeg` for almost every camera. A few older models store an
uncompressed preview instead, returned as `:bitmap` with interleaved pixels in
`data` and `colors`/`bps` set. Files with no preview return
`{:error, :no_thumbnail}`.

### Errors

Every function returns `{:error, reason}` instead of raising. The reasons you
will actually see:

| Reason | Usually means |
|--------|---------------|
| `:io_error` | file missing, unreadable, or too short to identify |
| `:unsupported_format` | not a RAW file, or a camera this libraw version doesn't know |
| `:data_error` | RAW file is truncated or corrupt |
| `:no_thumbnail` | `thumbnail/1` only: the file has no embedded preview |
| `:unsupported_thumbnail` | `thumbnail/1` only: the preview is in a format libraw can't extract |
| `:out_of_memory` / `:too_big` | the image exceeds available memory or libraw's limits |
| `:invalid_path` | the path contains a null byte |
| `{:invalid_output_bps, n}` | `decode/2`: `:output_bps` other than `8` or `16` |
| `{:invalid_gamma, term}` | `decode/2`: `:gamma` not `:srgb`, `:linear`, or `{g0, g1}` |
| `{:libraw_error, code}` | a libraw code this library doesn't map, e.g. from a newer libraw |

`:unsupported_format` on a file you know is a valid RAW usually means the
camera is newer than your installed libraw; upgrading libraw (or building from
source against a newer one) fixes it. The full list is the `LibRaw.error_reason`
type in the docs.

## Architecture

```
lib/
  lib_raw.ex          Public API: decode/2, metadata/1, thumbnail/1, option validation
  lib_raw/
    nif.ex            use RustlerPrecompiled + NIF stubs (nif_not_loaded fallbacks)
native/
  libraw_nif/
    Cargo.toml        deps: rustler = "0.39"; build-deps: cc = "1", pkg-config = "0.3"
    build.rs          pkg_config::probe("libraw_r") for dynamic linking; cc::Build compiles wrapper.c
    src/
      lib.rs          rustler::init! and three #[rustler::nif(schedule = "DirtyCpu")] functions
      wrapper.c       thin C shim — C compiler resolves all struct field offsets
      raw.rs          safe Rust RAII wrappers around libraw_data_t / libraw_processed_image_t
      error.rs        libraw error codes -> Elixir atoms
```

### Why a C shim?

Direct bindgen / libraw-sys approaches embed struct field offsets at compile
time, which can break across libraw versions 0.20, 0.21, and 0.22 as the
struct layout evolves.  `wrapper.c` is compiled with the same headers as the
installed libraw, so the C compiler always uses the correct offsets.  Rust
calls only opaque C functions and never touches libraw structs directly.

### Dirty CPU Schedulers

All three NIFs (`decode_nif`, `metadata_nif` and `thumbnail_nif`) are annotated with
`schedule = "DirtyCpu"`.  A full decode takes hundreds of milliseconds to
several seconds depending on sensor size and CPU, which is far beyond the 1 ms
NIF time budget for normal schedulers.  Running
on dirty schedulers prevents blocking the BEAM scheduler threads.

## Development

```bash
mix deps.get
mix test           # unit tests + real decodes of DNGs generated at test time (no RAW file required)
mix test.smoke     # end-to-end decode test; requires test/fixtures/sample.raw
```

Working on this repo **always builds the NIF from source**, so a Rust
toolchain and the libraw headers are required — `config/config.exs` sets
`force_build` for the `:dev` and `:test` environments. This is deliberate: a
checkout is normally ahead of the last published release, so downloading a
precompiled NIF would either 404 or hand you a stale binary that ignores your
Rust changes. That config is never seen by applications that depend on
`:libraw`.

To run the smoke test, drop any RAW file (CR2, CR3, NEF, ARW, DNG, RAF,
etc.) at `test/fixtures/sample.raw`. The path is gitignored.

Cutting a release is documented in [RELEASING.md](https://github.com/qweliant/libraw/blob/main/RELEASING.md) — the git tag
and the `mix.exs` version are tightly coupled and a mismatch 404s every
consumer.

## License

MIT — see [LICENSE](https://github.com/qweliant/libraw/blob/main/LICENSE).
