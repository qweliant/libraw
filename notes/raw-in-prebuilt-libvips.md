# Getting RAW support into the libvips that Vix ships

Checked 2026-12-31. Nothing has been posted upstream yet.

## The problem

libvips can open camera RAW files through libraw (`dcrawload`, since 8.18).
Vix users don't get that by default, because the prebuilt libvips it downloads
is built with `-Draw=disabled`. Today they need their own libvips and
`VIX_COMPILATION_MODE=PLATFORM_PROVIDED_LIBVIPS`, or this library.

## Where the binaries come from

1. [lovell/sharp-libvips](https://github.com/lovell/sharp-libvips) has the build
   scripts. `build/posix.sh` (macOS, Linux) contains the `-Draw=disabled`.
2. [libvips/build-win64-mxe](https://github.com/libvips/build-win64-mxe) builds
   the Windows version. It can already build libraw, but
   [PR 77](https://github.com/libvips/build-win64-mxe/pull/77) turned it off for
   the "web" variant, the one used here.
3. [akash-akya/sharp-libvips](https://github.com/akash-akya/sharp-libvips), a
   fork by Vix's author, publishes what Vix downloads. Its issues are disabled,
   so use the [Vix repo](https://github.com/akash-akya/vix/issues).

## The obstacle is the license

sharp's maintainer
[in 2016](https://github.com/lovell/sharp/issues/616):

> libraw is currently dual licensed via either (a) LGPL2.1 but not later, which
> is incompatible with Apache 2.0 or (b) CDDL, which is incompatible with LGPL 3.

LibRaw's licenses are still the same two. The prebuilt binary links everything
into one library and uses glib, libheif, pango, libvips and others under the
LGPLv3, so the objection probably still stands. I found no newer discussion of
it. A pull request that only flips the flag is likely to be closed.

This library doesn't combine libraw with any LGPLv3 code, so it isn't affected.

## What to do, in order

### 1. Ask first

Open an issue on lovell/sharp-libvips. Draft:

> **Would you consider libraw in the prebuilt binaries?**
>
> libvips 8.18 added `dcrawload`, and `build/posix.sh` sets `-Draw=disabled`.
> In lovell/sharp#616 you said libraw's licenses (LGPL-2.1-only or CDDL-1.0)
> were a problem for the prebuilt binaries. Is that still your view?
>
> If so, would it help if libvips could build `dcrawload` as a separate module,
> as it can for libheif and ImageMagick, so that libraw stays out of the main
> library? I'd be happy to work on that.
>
> For size: libraw 0.22.3, static, `-Os`, no OpenMP or lcms, adds about 0.9 MB
> (0.3 MB gzipped) on macOS arm64.

Ask Vix's author the same thing. The fork is theirs to configure, and Vix
users are the ones who benefit, but the license question applies to it as well.

### 2a. If they say yes: add it to the build

- `versions.properties`: `VERSION_RAW=0.22.3`
- `build/posix.sh`: build libraw before libvips, then remove `-Draw=disabled`.
  These flags work on macOS arm64; cross-compiling is untested:

  ```sh
  ./configure --enable-static --disable-shared --disable-dependency-tracking \
    --disable-openmp --disable-lcms --disable-examples --enable-jpeg --enable-zlib
  ```

- `build/posix.sh`: add libraw to the generated `versions.json`.
- `THIRD-PARTY-NOTICES.md`: add libraw.
- build-win64-mxe, in `build/plugins/web-deps/`: remove `-Draw=disabled` from
  `overrides.mk`, and add libraw to the dependencies and version list in
  `vips-web.mk`.
- Then the fork has to pick it up, and Vix has to raise `@release_tag` in
  `build_scripts/precompiler.exs`.

Leave OpenMP off. Four simultaneous decodes of a 45 MP file took 19.9 s with
Homebrew's OpenMP build and 1.9 s with this library's
([PR 24](https://github.com/qweliant/libraw/pull/24)).

### 2b. If the license is a no: make it a module

libvips has `heif-module`, `jpeg-xl-module`, `magick-module`,
`openslide-module` and `poppler-module` build options, but none for raw. Adding
`raw-module` is a self-contained libvips contribution, useful to Linux
distributions too. It would let libraw ship as a separate file. Whether that
settles the license question is for the maintainers to say.

### 3. Useful either way

Offer Vix a short docs section on RAW files: `dcrawload` with a
platform-provided libvips, or this library plus `Vix.Vips.Image.new_from_binary`.

## If it works

Most of this library's advantage goes away for people who already use Vix. What
would remain is decoding without libvips, plus `metadata/1` and `thumbnail/1`.
