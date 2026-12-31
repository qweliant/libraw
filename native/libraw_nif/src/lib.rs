// Nothing here calls these; naming them is what makes Cargo link the static
// libraries that the bundled libraw needs.
#[cfg(feature = "bundled")]
extern crate libz_sys as _;
#[cfg(feature = "bundled")]
extern crate mozjpeg_sys as _;

mod error;
mod raw;

use rustler::types::atom;
use rustler::types::map::map_new;
use rustler::{Encoder, Env, OwnedBinary, Term};

use error::{encode_error, LibRawError};
use raw::{RawHandle, IMAGE_JPEG};

// Atoms used for map keys returned to Elixir.
mod atoms {
    rustler::atoms! {
        ok,
        error,
        pixels,
        width,
        height,
        colors,
        bps,
        camera_make,
        camera_model,
        captured_at,
        iso,
        shutter,
        aperture,
        orientation,
        format,
        data,
        jpeg,
        bitmap,
    }
}

/// Copy a byte slice owned by libraw into a BEAM binary.
fn to_binary<'a>(env: Env<'a>, bytes: &[u8]) -> Term<'a> {
    let mut bin = OwnedBinary::new(bytes.len());
    bin.as_mut_slice().copy_from_slice(bytes);
    bin.release(env).encode(env)
}

/// Encode a value, or `nil` when it is zero (libraw's "unknown").
fn nonzero_or_nil<'a>(env: Env<'a>, v: u32) -> Term<'a> {
    if v == 0 {
        atom::nil().encode(env)
    } else {
        v.encode(env)
    }
}

/// Decode a RAW image file and return processed pixel data as an Elixir map.
///
/// Runs on a Dirty CPU Scheduler because a full decode takes hundreds of
/// milliseconds to several seconds.
#[rustler::nif(schedule = "DirtyCpu")]
#[allow(clippy::too_many_arguments)]
fn decode_nif<'a>(
    env: Env<'a>,
    path: String,
    use_camera_wb: i32,
    no_auto_bright: i32,
    output_bps: i32,
    gamma0: f64,
    gamma1: f64,
    half_size: i32,
) -> Term<'a> {
    let result = decode_inner(
        env,
        path,
        use_camera_wb,
        no_auto_bright,
        output_bps,
        gamma0,
        gamma1,
        half_size,
    );
    match result {
        Ok(term) => (atoms::ok(), term).encode(env),
        Err(e) => encode_error(env, e),
    }
}

#[allow(clippy::too_many_arguments)]
fn decode_inner<'a>(
    env: Env<'a>,
    path: String,
    use_camera_wb: i32,
    no_auto_bright: i32,
    output_bps: i32,
    gamma0: f64,
    gamma1: f64,
    half_size: i32,
) -> Result<Term<'a>, LibRawError> {
    let handle = RawHandle::new()?;
    handle.open(&path)?;
    handle.set_params(use_camera_wb, no_auto_bright, output_bps, gamma0, gamma1, half_size);
    handle.unpack()?;
    handle.dcraw_process()?;

    let img = handle.make_mem_image()?;

    let map = map_new(env);
    let map = map.map_put(atoms::pixels().encode(env), to_binary(env, img.as_slice())).unwrap();
    let map = map.map_put(atoms::width().encode(env),  img.width().encode(env)).unwrap();
    let map = map.map_put(atoms::height().encode(env), img.height().encode(env)).unwrap();
    let map = map.map_put(atoms::colors().encode(env), img.colors().encode(env)).unwrap();
    let map = map.map_put(atoms::bps().encode(env),    img.bits().encode(env)).unwrap();

    Ok(map)
}

/// Read EXIF metadata from a RAW file without full decoding.
///
/// Runs on a Dirty CPU Scheduler because file I/O can block.
#[rustler::nif(schedule = "DirtyCpu")]
fn metadata_nif<'a>(env: Env<'a>, path: String) -> Term<'a> {
    let result = metadata_inner(env, path);
    match result {
        Ok(term) => (atoms::ok(), term).encode(env),
        Err(e) => encode_error(env, e),
    }
}

fn metadata_inner<'a>(env: Env<'a>, path: String) -> Result<Term<'a>, LibRawError> {
    let handle = RawHandle::new()?;
    handle.open(&path)?;

    // No unpack/process needed for metadata; libraw populates idata/other/sizes
    // during open_file.

    // {year, month, day, hour, minute, second} in the camera's local clock,
    // or nil. Elixir turns this into a NaiveDateTime.
    let captured_at: Term = match handle.local_time() {
        Some([y, mo, d, h, mi, s]) => ((y, mo, d), (h, mi, s)).encode(env),
        None => atom::nil().encode(env),
    };

    let map = map_new(env);
    let map = map.map_put(atoms::camera_make().encode(env),  handle.make().encode(env)).unwrap();
    let map = map.map_put(atoms::camera_model().encode(env), handle.model().encode(env)).unwrap();
    let map = map.map_put(atoms::captured_at().encode(env),  captured_at).unwrap();
    let map = map.map_put(atoms::iso().encode(env),          handle.iso().encode(env)).unwrap();
    let map = map.map_put(atoms::shutter().encode(env),      handle.shutter().encode(env)).unwrap();
    let map = map.map_put(atoms::aperture().encode(env),     handle.aperture().encode(env)).unwrap();
    let map = map.map_put(atoms::orientation().encode(env),  handle.flip().encode(env)).unwrap();

    Ok(map)
}

/// Extract the embedded preview without decoding the RAW data.
///
/// Most cameras embed a full- or near-full-size JPEG, so this is typically
/// orders of magnitude cheaper than `decode_nif`. Still dirty-scheduled
/// because it reads from disk.
#[rustler::nif(schedule = "DirtyCpu")]
fn thumbnail_nif<'a>(env: Env<'a>, path: String) -> Term<'a> {
    let result = thumbnail_inner(env, path);
    match result {
        Ok(term) => (atoms::ok(), term).encode(env),
        Err(e) => encode_error(env, e),
    }
}

fn thumbnail_inner<'a>(env: Env<'a>, path: String) -> Result<Term<'a>, LibRawError> {
    let handle = RawHandle::new()?;
    handle.open(&path)?;
    handle.unpack_thumb()?;

    let img = handle.make_mem_thumb()?;
    let nil = atom::nil().encode(env);

    // libraw leaves width/height/colors/bits at 0 on a JPEG preview; the
    // dimensions live on the thumbnail descriptor instead, and colors/bps
    // are meaningless until the JPEG is decoded.
    let (format, width, height, colors, bps) = if img.image_type() == IMAGE_JPEG {
        (
            atoms::jpeg().encode(env),
            nonzero_or_nil(env, handle.thumb_width()),
            nonzero_or_nil(env, handle.thumb_height()),
            nil,
            nil,
        )
    } else {
        (
            atoms::bitmap().encode(env),
            img.width().encode(env),
            img.height().encode(env),
            img.colors().encode(env),
            img.bits().encode(env),
        )
    };

    let map = map_new(env);
    let map = map.map_put(atoms::format().encode(env), format).unwrap();
    let map = map.map_put(atoms::data().encode(env),   to_binary(env, img.as_slice())).unwrap();
    let map = map.map_put(atoms::width().encode(env),  width).unwrap();
    let map = map.map_put(atoms::height().encode(env), height).unwrap();
    let map = map.map_put(atoms::colors().encode(env), colors).unwrap();
    let map = map.map_put(atoms::bps().encode(env),    bps).unwrap();

    Ok(map)
}

rustler::init!("Elixir.LibRaw.NIF");
