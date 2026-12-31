# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.3.3] - 2026-12-31

### Added

- Windows: a precompiled NIF for `x86_64-pc-windows-msvc`. Paths with any
  Unicode characters work.
- `LIBRAW_SRC`: point a source build at an unpacked libraw release to compile
  it in. `scripts/fetch_libraw.sh` in the repository downloads one.

### Changed

- The precompiled NIFs now contain libraw 0.22.3. **libraw no longer has to be
  installed**, and its version on your system no longer matters.
- On Linux the precompiled NIFs need glibc 2.35 or newer (Ubuntu 22.04,
  Debian 12), down from 2.39.
- The bundled libraw is built without OpenMP. Decoding Fujifilm X-Trans files
  with Homebrew's OpenMP build gave slightly different pixels on every run;
  the bundled one is repeatable. Bayer demosaicing, the slowest step for most
  cameras, runs on several threads without it.

## [0.3.2] - 2026-12-21

**Contains breaking changes** to `metadata/1`'s `captured_at` and to every
error value; see *Changed*. Dependencies declared as `~> 0.3.1` (the form
hex.pm suggests) or `~> 0.3` will pick this release up on `mix deps.update`.

### Added

- `LibRaw.thumbnail/1` extracts the camera's embedded preview (usually a
  JPEG) without decoding the RAW data. Returns
  `%{format: :jpeg | :bitmap, data:, width:, height:, colors:, bps:}`, or
  `{:error, :no_thumbnail}`.
- `decode/2` option `half_size: true`: half width and height, merging each
  2x2 sensor block instead of demosaicing. Several times faster.
- `t:LibRaw.error_reason/0` type documenting every error value.
- The default test suite now decodes DNGs generated at test time, so CI
  exercises `decode/2`, `metadata/1` and `thumbnail/1` against real libraw
  without a checked-in fixture. One CI job runs under a non-UTC `TZ`.

### Changed

- **Breaking:** `metadata/1` returns `captured_at` as a `NaiveDateTime` (the
  camera's clock time) instead of a `DateTime` in UTC. libraw converts the
  zoneless EXIF time using the *host's* timezone, so the old value was
  shifted by the host's UTC offset and differed between machines. The NIF
  now undoes that conversion.

  Migration: `DateTime.to_naive(old)` was never a reliable equivalent; re-read
  the metadata. To get a `DateTime`, attach the zone the camera was set to:
  `DateTime.from_naive!(meta.captured_at, "Europe/Berlin")`.
- **Breaking:** errors are atoms instead of strings. `"libraw error code -100009"`
  is now `:io_error`, `-2` is `:unsupported_format`, and so on;
  `"invalid path: contains null byte"` is `:invalid_path`. Codes without a
  mapping return `{:libraw_error, code}`. `{:invalid_output_bps, n}` and
  `{:invalid_gamma, term}` are unchanged.
- Decode-time documentation now says "hundreds of milliseconds to several
  seconds"; the previous "100–500 ms" was not measured and was optimistic for
  24 MP+ sensors.

### Fixed

- **Thread safety:** the NIF now links `libraw_r` instead of `libraw`.
  libraw's API notes say plain `libraw` keeps intermediate unpacker state in
  globals and is only safe with exactly one LibRaw object in the process, but
  the BEAM runs concurrent NIF calls on several dirty schedulers, each with
  its own object. Both libraries ship in the same distro and Homebrew
  packages. The precompiled binaries now require `libraw_r.so.23` (Linux) /
  `libraw_r.25.dylib` (macOS).
- `build.rs` now declares `rerun-if-changed` for `src/wrapper.c`. Because
  `cc` emits `rerun-if-env-changed`, Cargo had stopped rerunning the build
  script on source edits, so changes to the C shim were silently skipped and
  the NIF failed to load with an undefined symbol.
- Docs: `orientation` is libraw's `flip` code, not an EXIF orientation tag;
  decoded pixels are RGB, never RGBA.
- Charlist paths (`~c"photo.CR3"`) raised `ArgumentError` despite the
  `Path.t()` specs; all three functions now accept any chardata path, as
  `File` does.
- A non-boolean `:use_camera_wb`, `:no_auto_bright` or `:half_size` raised a
  `FunctionClauseError` from a private helper; it now raises an
  `ArgumentError` naming the option. The docs no longer claim every function
  returns instead of raising.
- Removed an unneeded `unsafe impl Send` from the Rust wrapper.

## [0.3.1] - 2026-11-22

Dependency and release-tooling refresh. No API changes.

### Changed

- `rustler` crate 0.37 → 0.39 (`OwnedBinary::new` is now infallible). Hex
  `rustler` 0.37 → 0.38 (latest on Hex); source builds should now use
  `{:rustler, "~> 0.38", runtime: false}`.
- `rustler_precompiled` 0.9 → 0.10.1 in the lockfile. 0.10.1 fixes artifact
  downloads failing with `header_too_long` on GitHub redirects. The dependency
  requirement is unchanged (`~> 0.8`), so consumers already resolve to it.
- Release workflow: `actions/checkout` 7, `actions/cache` 6,
  `actions/upload-artifact` 7, `actions/download-artifact` 8.
- `cc` / `pkg-config` build-dependency bumps; `ex_doc` 0.40.4.

### Notes

- `rustler_precompiled` 0.10 declares `elixir: "~> 1.16"`. On Elixir 1.15 Mix
  warns about this but still compiles; the 1.15 floor is unchanged and CI keeps
  testing it.

## [0.3.0] - 2026-08-01

### Added

- Precompiled NIF binaries via `rustler_precompiled`. Supported targets:
  `aarch64-apple-darwin`, `x86_64-apple-darwin`, `x86_64-unknown-linux-gnu`,
  `aarch64-unknown-linux-gnu`. Users on these platforms no longer need a Rust
  toolchain installed.
- `.github/workflows/release.yml`: GitHub Actions workflow that builds and
  uploads NIF artifacts on every `v*` tag push. Runs on native macOS and Linux
  ARM/x86 runners; `brew install libraw` / `apt install libraw-dev` installs
  the required shared library into the build environment.
- `LIBRAW_BUILD=1` env-var opt-in for forcing a local source build (useful for
  development or unsupported targets).

### Changed

- `lib/lib_raw/nif.ex` now uses `RustlerPrecompiled` instead of plain `Rustler`.
  The libraw system library is still required at runtime on every platform
  (dynamic linking, LGPL).
- Installation docs updated: version constraint bumped to `~> 0.3`, new
  "Supported Platforms" table, Rust prerequisite scoped to source-build cases.

### Notes

- MUSL / Alpine Linux is intentionally excluded: libraw is not reliable on
  musl libc.
- The download URL is derived from the `mix.exs` version, so the git tag must
  be exactly `v` + that version or every download 404s. `RELEASING.md`
  documents the procedure this coupling requires.

## [0.2.0] - 2026-05-02

### Fixed

- `:srgb` gamma now resolves to `{2.4, 12.92}` (the dcraw / libraw sRGB
  convention). Previously `{2.222, 12.92}`, which produced incorrect pixel
  values for every caller using the default.

### Changed

- **Breaking (source builds):** Bumped `rustler` to `~> 0.37` on both the
  Elixir and Rust sides (was `~> 0.33`). Consumers compiling the NIF from
  source need a compatible Rust toolchain; no API changes for Elixir callers.
- `decode/2` no longer makes an intermediate `Vec<u8>` copy of the libraw
  pixel buffer. The data is copied once, directly into the `OwnedBinary`
  returned to the BEAM. Saves ~72 MB of allocation+copy per 24-megapixel
  8-bit decode.

### Removed

- Unused `LibRawError::UnexpectedImageType` variant and dead helpers in
  `error.rs` (`result_to_term/2`, `From<LibRawError> for rustler::Error`).

### Internal

- Added `mix format` config and ran the formatter.
- Added an integration test (`mix test.smoke`) that exercises a real RAW
  file end-to-end. Excluded from `mix test` by default; drop any RAW at
  `test/fixtures/sample.raw` to run it.

## [0.1.0] - 2026-04-26

### Added

- Initial release.
- `LibRaw.decode/2` — full libraw pipeline (open → unpack → dcraw_process →
  in-memory bitmap), with options for white balance, auto-bright, output
  bits-per-sample, and gamma curve.
- `LibRaw.metadata/1` — EXIF metadata (make, model, captured_at, ISO,
  shutter, aperture, orientation) without the full decode pipeline.
- Both NIFs scheduled on Dirty CPU schedulers.
- Thin `wrapper.c` shim avoids bindgen / struct-offset breakage across
  libraw 0.20 / 0.21 / 0.22.

[0.3.3]: https://github.com/qweliant/libraw/compare/v0.3.2...v0.3.3
[0.3.2]: https://github.com/qweliant/libraw/compare/v0.3.1...v0.3.2
[0.3.1]: https://github.com/qweliant/libraw/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/qweliant/libraw/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/qweliant/libraw/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/qweliant/libraw/releases/tag/v0.1.0
