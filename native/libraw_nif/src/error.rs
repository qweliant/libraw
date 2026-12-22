use rustler::{Encoder, Env, Term};

mod atoms {
    rustler::atoms! {
        libraw_error,
        invalid_path,
        unspecified_error,
        unsupported_format,
        nonexistent_image,
        out_of_order_call,
        no_thumbnail,
        unsupported_thumbnail,
        input_closed,
        not_implemented,
        out_of_memory,
        data_error,
        io_error,
        cancelled,
        bad_crop,
        too_big,
        mempool_overflow,
    }
}

// LibRaw_errors from libraw_const.h.
pub const UNSPECIFIED_ERROR: i32 = -1;
pub const UNSUFFICIENT_MEMORY: i32 = -100007;

/// Errors returned to Elixir as `{:error, reason}`.
#[derive(Debug)]
pub enum LibRawError {
    /// libraw returned a non-zero error code
    LibRaw(i32),
    /// Path contains a null byte and cannot be passed to C
    InvalidPath,
}

/// Helper to turn a libraw integer result into a Rust Result.
pub fn check(code: i32) -> Result<(), LibRawError> {
    if code == 0 {
        Ok(())
    } else {
        Err(LibRawError::LibRaw(code))
    }
}

/// Encode a `LibRawError` as `{:error, reason}`.
///
/// Known libraw codes become atoms. Anything else (a code added in a later
/// libraw, or a positive errno that libraw passes through) becomes
/// `{:libraw_error, code}` so it is never silently collapsed into another
/// reason.
pub fn encode_error<'a>(env: Env<'a>, err: LibRawError) -> Term<'a> {
    let reason = match err {
        LibRawError::InvalidPath => atoms::invalid_path().encode(env),
        LibRawError::LibRaw(code) => {
            let atom = match code {
                -1 => Some(atoms::unspecified_error()),
                -2 => Some(atoms::unsupported_format()),
                -3 => Some(atoms::nonexistent_image()),
                -4 => Some(atoms::out_of_order_call()),
                // -5 LIBRAW_NO_THUMBNAIL and -9 REQUEST_FOR_NONEXISTENT_THUMBNAIL
                // mean the same thing to a caller: there is no preview to give.
                -5 | -9 => Some(atoms::no_thumbnail()),
                -6 => Some(atoms::unsupported_thumbnail()),
                -7 => Some(atoms::input_closed()),
                -8 => Some(atoms::not_implemented()),
                -100007 => Some(atoms::out_of_memory()),
                -100008 => Some(atoms::data_error()),
                -100009 => Some(atoms::io_error()),
                -100010 => Some(atoms::cancelled()),
                -100011 => Some(atoms::bad_crop()),
                -100012 => Some(atoms::too_big()),
                -100013 => Some(atoms::mempool_overflow()),
                _ => None,
            };
            match atom {
                Some(a) => a.encode(env),
                None => (atoms::libraw_error(), code).encode(env),
            }
        }
    };
    (rustler::types::atom::error(), reason).encode(env)
}
