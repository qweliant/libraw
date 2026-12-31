#include <time.h>
#include <libraw/libraw.h>

#ifdef _WIN32
#include <stdlib.h>
#include <windows.h>
#endif

/* Open a file by UTF-8 path. On Windows libraw_open_file takes the legacy
 * code page, which can't express every file name, so convert to UTF-16. */
int lrnif_open(libraw_data_t *lr, const char *path) {
#ifdef _WIN32
    int rc, len = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, NULL, 0);
    wchar_t *wide;

    if (len == 0)
        return LIBRAW_IO_ERROR;
    wide = malloc(len * sizeof(wchar_t));
    if (wide == NULL)
        return LIBRAW_UNSUFFICIENT_MEMORY;
    MultiByteToWideChar(CP_UTF8, 0, path, -1, wide, len);
    rc = libraw_open_wfile(lr, wide);
    free(wide);
    return rc;
#else
    return libraw_open_file(lr, path);
#endif
}

/* ---------- parameter setters ---------- */

void lrnif_set_half_size(libraw_data_t *lr, int v) {
    lr->params.half_size = v;
}

void lrnif_set_output_bps(libraw_data_t *lr, int bps) {
    lr->params.output_bps = bps;
}

void lrnif_set_use_camera_wb(libraw_data_t *lr, int v) {
    lr->params.use_camera_wb = v;
}

void lrnif_set_no_auto_bright(libraw_data_t *lr, int v) {
    lr->params.no_auto_bright = v;
}

void lrnif_set_gamm(libraw_data_t *lr, double g0, double g1) {
    lr->params.gamm[0] = g0;
    lr->params.gamm[1] = g1;
}

/* ---------- metadata getters ---------- */

const char *lrnif_get_make(libraw_data_t *lr) {
    return lr->idata.make;
}

const char *lrnif_get_model(libraw_data_t *lr) {
    return lr->idata.model;
}

/*
 * Recover the camera's wall-clock capture time.
 *
 * EXIF timestamps carry no timezone. libraw parses "YYYY:MM:DD HH:MM:SS" and
 * passes it to mktime(), which interprets it in the *host's* local timezone,
 * so `other.timestamp` is not a meaningful UTC instant: the same file yields
 * different values on machines in different zones. localtime_r() is the exact
 * inverse of that mktime() call in the same process, so it hands back the
 * fields the camera wrote. The one exception is a time inside a DST
 * "spring forward" gap on a host that observes DST, which mktime() has already
 * normalized forward by an hour.
 *
 * Writes {year, month, day, hour, minute, second} into `out` and returns 1,
 * or returns 0 when libraw found no timestamp (0) or the conversion failed.
 */
int lrnif_get_local_time(libraw_data_t *lr, int *out) {
    time_t t = lr->other.timestamp;
    struct tm tm;

    if (t == 0)
        return 0;
#ifdef _WIN32
    _tzset();
    if (localtime_s(&tm, &t) != 0)
        return 0;
#else
    tzset();
    if (localtime_r(&t, &tm) == NULL)
        return 0;
#endif

    out[0] = tm.tm_year + 1900;
    out[1] = tm.tm_mon + 1;
    out[2] = tm.tm_mday;
    out[3] = tm.tm_hour;
    out[4] = tm.tm_min;
    out[5] = tm.tm_sec;
    return 1;
}

float lrnif_get_iso(libraw_data_t *lr) {
    return lr->other.iso_speed;
}

float lrnif_get_shutter(libraw_data_t *lr) {
    return lr->other.shutter;
}

float lrnif_get_aperture(libraw_data_t *lr) {
    return lr->other.aperture;
}

int lrnif_get_flip(libraw_data_t *lr) {
    return lr->sizes.flip;
}

/* Embedded-preview dimensions. libraw reports 0x0 on the processed image for
 * JPEG previews, so read them from the thumbnail descriptor instead. */
unsigned short lrnif_get_thumb_width(libraw_data_t *lr) {
    return lr->thumbnail.twidth;
}

unsigned short lrnif_get_thumb_height(libraw_data_t *lr) {
    return lr->thumbnail.theight;
}

/* ---------- processed image accessors ---------- */

/* LIBRAW_IMAGE_JPEG (1) or LIBRAW_IMAGE_BITMAP (2). */
int lrnif_image_type(libraw_processed_image_t *img) {
    return (int)img->type;
}

unsigned short lrnif_image_height(libraw_processed_image_t *img) {
    return img->height;
}

unsigned short lrnif_image_width(libraw_processed_image_t *img) {
    return img->width;
}

unsigned short lrnif_image_colors(libraw_processed_image_t *img) {
    return img->colors;
}

unsigned short lrnif_image_bits(libraw_processed_image_t *img) {
    return img->bits;
}

unsigned int lrnif_image_data_size(libraw_processed_image_t *img) {
    return img->data_size;
}

unsigned char *lrnif_image_data(libraw_processed_image_t *img) {
    return img->data;
}
