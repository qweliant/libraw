use std::ffi::{CStr, CString};
use std::os::raw::{c_char, c_double, c_float, c_int, c_uchar, c_uint, c_ushort};

use crate::error::{check, LibRawError, UNSPECIFIED_ERROR, UNSUFFICIENT_MEMORY};

/// `LibRaw_image_formats::LIBRAW_IMAGE_JPEG`.
pub const IMAGE_JPEG: i32 = 1;

// --- FFI declarations for libraw C API ---

#[repr(C)]
pub struct LibRawDataT {
    _opaque: [u8; 0],
}

#[repr(C)]
pub struct LibRawProcessedImageT {
    _opaque: [u8; 0],
}

extern "C" {
    // lifecycle
    #[cfg(not(feature = "bundled"))]
    fn libraw_init(flags: c_uint) -> *mut LibRawDataT;
    // bundled.cpp: the same, with multithreaded demosaicing.
    #[cfg(feature = "bundled")]
    fn lrnif_init() -> *mut LibRawDataT;
    fn libraw_close(lr: *mut LibRawDataT);
    fn libraw_recycle(lr: *mut LibRawDataT);

    // I/O
    fn lrnif_open(lr: *mut LibRawDataT, path: *const c_char) -> c_int;

    // processing
    fn libraw_unpack(lr: *mut LibRawDataT) -> c_int;
    fn libraw_dcraw_process(lr: *mut LibRawDataT) -> c_int;
    fn libraw_dcraw_make_mem_image(
        lr: *mut LibRawDataT,
        errc: *mut c_int,
    ) -> *mut LibRawProcessedImageT;
    fn libraw_dcraw_clear_mem(img: *mut LibRawProcessedImageT);

    // embedded preview
    fn libraw_unpack_thumb(lr: *mut LibRawDataT) -> c_int;
    fn libraw_dcraw_make_mem_thumb(
        lr: *mut LibRawDataT,
        errc: *mut c_int,
    ) -> *mut LibRawProcessedImageT;

    // --- wrapper.c shims: param setters ---
    fn lrnif_set_half_size(lr: *mut LibRawDataT, v: c_int);
    fn lrnif_set_output_bps(lr: *mut LibRawDataT, bps: c_int);
    fn lrnif_set_use_camera_wb(lr: *mut LibRawDataT, v: c_int);
    fn lrnif_set_no_auto_bright(lr: *mut LibRawDataT, v: c_int);
    fn lrnif_set_gamm(lr: *mut LibRawDataT, g0: c_double, g1: c_double);

    // --- wrapper.c shims: metadata getters ---
    fn lrnif_get_make(lr: *mut LibRawDataT) -> *const c_char;
    fn lrnif_get_model(lr: *mut LibRawDataT) -> *const c_char;
    fn lrnif_get_local_time(lr: *mut LibRawDataT, out: *mut c_int) -> c_int;
    fn lrnif_get_iso(lr: *mut LibRawDataT) -> c_float;
    fn lrnif_get_shutter(lr: *mut LibRawDataT) -> c_float;
    fn lrnif_get_aperture(lr: *mut LibRawDataT) -> c_float;
    fn lrnif_get_flip(lr: *mut LibRawDataT) -> c_int;
    fn lrnif_get_thumb_width(lr: *mut LibRawDataT) -> c_ushort;
    fn lrnif_get_thumb_height(lr: *mut LibRawDataT) -> c_ushort;

    // --- wrapper.c shims: processed image accessors ---
    fn lrnif_image_type(img: *mut LibRawProcessedImageT) -> c_int;
    fn lrnif_image_height(img: *mut LibRawProcessedImageT) -> c_ushort;
    fn lrnif_image_width(img: *mut LibRawProcessedImageT) -> c_ushort;
    fn lrnif_image_colors(img: *mut LibRawProcessedImageT) -> c_ushort;
    fn lrnif_image_bits(img: *mut LibRawProcessedImageT) -> c_ushort;
    fn lrnif_image_data_size(img: *mut LibRawProcessedImageT) -> c_uint;
    fn lrnif_image_data(img: *mut LibRawProcessedImageT) -> *mut c_uchar;
}

/// RAII guard that calls `libraw_recycle` + `libraw_close` on drop.
pub struct RawHandle {
    ptr: *mut LibRawDataT,
}


impl RawHandle {
    /// Allocate a new libraw handle.
    pub fn new() -> Result<Self, LibRawError> {
        #[cfg(not(feature = "bundled"))]
        let ptr = unsafe { libraw_init(0) };
        #[cfg(feature = "bundled")]
        let ptr = unsafe { lrnif_init() };
        if ptr.is_null() {
            // Both only return NULL when the allocation fails.
            Err(LibRawError::LibRaw(UNSUFFICIENT_MEMORY))
        } else {
            Ok(RawHandle { ptr })
        }
    }

    /// Open a file by path.
    pub fn open(&self, path: &str) -> Result<(), LibRawError> {
        let cpath = CString::new(path).map_err(|_| LibRawError::InvalidPath)?;
        check(unsafe { lrnif_open(self.ptr, cpath.as_ptr()) })
    }

    /// Apply decode parameters.
    pub fn set_params(
        &self,
        use_camera_wb: i32,
        no_auto_bright: i32,
        output_bps: i32,
        g0: f64,
        g1: f64,
        half_size: i32,
    ) {
        unsafe {
            lrnif_set_half_size(self.ptr, half_size);
            lrnif_set_use_camera_wb(self.ptr, use_camera_wb);
            lrnif_set_no_auto_bright(self.ptr, no_auto_bright);
            lrnif_set_output_bps(self.ptr, output_bps);
            lrnif_set_gamm(self.ptr, g0, g1);
        }
    }

    /// Unpack the raw data from the file.
    pub fn unpack(&self) -> Result<(), LibRawError> {
        check(unsafe { libraw_unpack(self.ptr) })
    }

    /// Run dcraw processing pipeline.
    pub fn dcraw_process(&self) -> Result<(), LibRawError> {
        check(unsafe { libraw_dcraw_process(self.ptr) })
    }

    /// Convert to an in-memory bitmap and return a `ProcessedImage` guard.
    pub fn make_mem_image(&self) -> Result<ProcessedImage, LibRawError> {
        let mut errc: c_int = 0;
        let img = unsafe { libraw_dcraw_make_mem_image(self.ptr, &mut errc) };
        ProcessedImage::from_raw(img, errc)
    }

    /// Locate and read the embedded preview (usually a camera JPEG).
    pub fn unpack_thumb(&self) -> Result<(), LibRawError> {
        check(unsafe { libraw_unpack_thumb(self.ptr) })
    }

    /// Copy the unpacked preview into memory. Call after `unpack_thumb`.
    pub fn make_mem_thumb(&self) -> Result<ProcessedImage, LibRawError> {
        let mut errc: c_int = 0;
        let img = unsafe { libraw_dcraw_make_mem_thumb(self.ptr, &mut errc) };
        ProcessedImage::from_raw(img, errc)
    }

    pub fn thumb_width(&self) -> u32 {
        unsafe { lrnif_get_thumb_width(self.ptr) as u32 }
    }

    pub fn thumb_height(&self) -> u32 {
        unsafe { lrnif_get_thumb_height(self.ptr) as u32 }
    }

    // --- metadata accessors (safe wrappers around the C shims) ---

    pub fn make(&self) -> String {
        unsafe { cstr_to_string(lrnif_get_make(self.ptr)) }
    }

    pub fn model(&self) -> String {
        unsafe { cstr_to_string(lrnif_get_model(self.ptr)) }
    }

    /// Camera wall-clock capture time as `[year, month, day, hour, minute,
    /// second]`, or `None` if the file has no timestamp. See
    /// `lrnif_get_local_time` in wrapper.c for why this is not a UTC instant.
    pub fn local_time(&self) -> Option<[i32; 6]> {
        let mut out = [0 as c_int; 6];
        let found = unsafe { lrnif_get_local_time(self.ptr, out.as_mut_ptr()) };
        if found == 1 {
            Some(out)
        } else {
            None
        }
    }

    pub fn iso(&self) -> f64 {
        unsafe { lrnif_get_iso(self.ptr) as f64 }
    }

    pub fn shutter(&self) -> f64 {
        unsafe { lrnif_get_shutter(self.ptr) as f64 }
    }

    pub fn aperture(&self) -> f64 {
        unsafe { lrnif_get_aperture(self.ptr) as f64 }
    }

    pub fn flip(&self) -> i32 {
        unsafe { lrnif_get_flip(self.ptr) as i32 }
    }
}

impl Drop for RawHandle {
    fn drop(&mut self) {
        unsafe {
            libraw_recycle(self.ptr);
            libraw_close(self.ptr);
        }
    }
}

/// RAII guard for a `libraw_processed_image_t` allocated by libraw.
pub struct ProcessedImage {
    ptr: *mut LibRawProcessedImageT,
}

impl ProcessedImage {
    fn from_raw(img: *mut LibRawProcessedImageT, errc: c_int) -> Result<Self, LibRawError> {
        if img.is_null() {
            Err(LibRawError::LibRaw(if errc != 0 { errc } else { UNSPECIFIED_ERROR }))
        } else {
            Ok(ProcessedImage { ptr: img })
        }
    }

    /// `IMAGE_JPEG` for a JPEG preview; anything else is a bitmap.
    pub fn image_type(&self) -> i32 {
        unsafe { lrnif_image_type(self.ptr) as i32 }
    }

    pub fn height(&self) -> u32 {
        unsafe { lrnif_image_height(self.ptr) as u32 }
    }

    pub fn width(&self) -> u32 {
        unsafe { lrnif_image_width(self.ptr) as u32 }
    }

    pub fn colors(&self) -> u32 {
        unsafe { lrnif_image_colors(self.ptr) as u32 }
    }

    pub fn bits(&self) -> u32 {
        unsafe { lrnif_image_bits(self.ptr) as u32 }
    }

    /// Borrow the pixel data owned by libraw. Valid until the `ProcessedImage`
    /// is dropped (which calls `libraw_dcraw_clear_mem`).
    pub fn as_slice(&self) -> &[u8] {
        let size = unsafe { lrnif_image_data_size(self.ptr) } as usize;
        let data_ptr = unsafe { lrnif_image_data(self.ptr) };
        unsafe { std::slice::from_raw_parts(data_ptr, size) }
    }
}

impl Drop for ProcessedImage {
    fn drop(&mut self) {
        unsafe { libraw_dcraw_clear_mem(self.ptr) }
    }
}

// --- helpers ---

unsafe fn cstr_to_string(ptr: *const c_char) -> String {
    if ptr.is_null() {
        return String::new();
    }
    CStr::from_ptr(ptr)
        .to_str()
        .unwrap_or("")
        .trim_end_matches('\0')
        .to_owned()
}
