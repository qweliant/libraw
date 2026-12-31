// SPDX-License-Identifier: CDDL-1.0 OR LGPL-2.1-only
//
// Unlike the rest of this package, this file is under LibRaw's own licenses:
// demosaic() follows the tile loop of LibRaw::ahd_interpolate().
//
// Only built with the `bundled` feature. libraw's own threading needs an
// OpenMP runtime, which users may not have, so this runs the slowest step of
// a normal decode (AHD demosaicing) on plain threads instead.

#include <algorithm>
#include <atomic>
#include <new>
#include <system_error>
#include <thread>
#include <vector>

// Declares the separate stages of the algorithm.
#define LIBRAW_LIBRARY_BUILD
#include "libraw/libraw.h"

namespace {

// Tiles overlap by 6 pixels. An enum because MSVC rejects local constants as
// array sizes in a lambda.
enum { tile = LIBRAW_AHD_TILE, step = tile - 6 };

// Decodes demosaicing right now. They share the CPU cores between them.
std::atomic<unsigned> active(0);

struct Active {
    unsigned count;
    Active() : count(++active) {}
    ~Active() { --active; }
};

class ThreadedLibRaw : public LibRaw {
public:
    ThreadedLibRaw() : LibRaw(0) { callbacks.pre_interpolate_cb = choose; }

private:
    // libraw calls interpolate_bayer_cb in place of whichever
    // algorithm it would have picked, so only install it when that is AHD.
    static void choose(void *self) {
        ThreadedLibRaw *lr = static_cast<ThreadedLibRaw *>(static_cast<LibRaw *>(self));
        lr->callbacks.interpolate_bayer_cb = lr->uses_ahd() ? run : NULL;
    }

    // The conditions in LibRaw::dcraw_process().
    bool uses_ahd() {
        const int quality = imgdata.params.user_qual;
        if (quality >= 0 ? quality != 3 : libraw_internal_data.internal_output_params.fuji_width != 0)
            return false;
        if (imgdata.idata.filters <= 1000 || imgdata.idata.colors != 3)
            return false;
        for (int r = 0; r < 4; r++)
            for (int c = 0; c < 8; c++)
                if (COLOR(r, c) > 2 || FC(r, c) == FC(r + 1, c) || FC(r, c) == FC(r, c + 1))
                    return false;
        return true;
    }

    static void run(void *self) {
        static_cast<ThreadedLibRaw *>(static_cast<LibRaw *>(self))->demosaic();
    }

    void demosaic() {
        const int rows = std::max(0, (imgdata.sizes.height - 7 + step - 1) / step);
        const int cols = std::max(0, (imgdata.sizes.width - 7 + step - 1) / step);
        const int tiles = rows * cols;

        cielab(0, 0); // fills this object's lookup tables; read-only after this
        border_interpolate(5);
        if (tiles == 0)
            return;

        Active decodes;
        unsigned workers = std::thread::hardware_concurrency() / decodes.count;
        workers = std::min(std::max(workers, 1u), unsigned(tiles));

        // Allocated here, so that running out of memory throws on the thread
        // that libraw catches it on. ushort for alignment; 26 bytes a pixel.
        const size_t size = size_t(13) * tile * tile;
        std::vector<ushort> buffers(size * workers);
        std::atomic<int> next(0);

        // Overlapping tiles do touch the same pixels, but a tile only reads
        // the colour the sensor recorded there, and writes that one back
        // unchanged. So the result doesn't depend on the order.
        auto work = [&](unsigned worker) {
            ushort *buffer = &buffers[size * worker];
            auto rgb = reinterpret_cast<ushort(*)[tile][tile][3]>(buffer);
            auto lab = reinterpret_cast<short(*)[tile][tile][3]>(buffer + 6 * tile * tile);
            auto homogeneity = reinterpret_cast<char(*)[tile][2]>(buffer + 12 * tile * tile);

            for (int i; (i = next++) < tiles;) {
                const int top = 2 + i / cols * step, left = 2 + i % cols * step;
                ahd_interpolate_green_h_and_v(top, left, rgb);
                ahd_interpolate_r_and_b_and_convert_to_cielab(top, left, rgb, lab);
                ahd_interpolate_build_homogeneity_map(top, left, lab, homogeneity);
                ahd_interpolate_combine_homogeneous_pixels(top, left, rgb, homogeneity);
            }
        };

        std::vector<std::thread> threads;
        threads.reserve(workers);
        try {
            for (unsigned i = 1; i < workers; i++)
                threads.emplace_back(work, i);
        } catch (const std::system_error &) {
            // Thread limit reached. The ones that started will do.
        }
        work(0);
        for (std::thread &t : threads)
            t.join();
    }
};

} // namespace

// Freed by libraw_close(), like the result of libraw_init().
extern "C" libraw_data_t *lrnif_init(void) {
    try {
        return &(new ThreadedLibRaw())->imgdata;
    } catch (const std::bad_alloc &) {
        return NULL;
    }
}
