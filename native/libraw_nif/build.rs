use std::path::{Path, PathBuf};

fn main() {
    // `cc` emits `rerun-if-env-changed` lines, and once a build script emits
    // any `rerun-if-*` directive Cargo stops rerunning it on source changes.
    // Without these, edits to wrapper.c are silently ignored: the stale object
    // still links (a cdylib may leave symbols undefined) and the NIF then
    // fails to load with "undefined symbol".
    println!("cargo:rerun-if-changed=src/wrapper.c");
    println!("cargo:rerun-if-changed=src/bundled.cpp");
    println!("cargo:rerun-if-changed=build.rs");
    println!("cargo:rerun-if-env-changed=LIBRAW_SRC");

    if cfg!(feature = "bundled") {
        link_bundled();
    } else {
        link_system();
    }

    // BEAM resolves the enif_* symbols at NIF load time, not link time.
    if target_os() == "macos" {
        println!("cargo:rustc-cdylib-link-arg=-undefined");
        println!("cargo:rustc-cdylib-link-arg=dynamic_lookup");
    }
}

fn target_os() -> String {
    std::env::var("CARGO_CFG_TARGET_OS").unwrap_or_default()
}

/// Compile libraw itself into the NIF, so the machine running it needs no
/// libraw. The precompiled NIFs are built this way.
fn link_bundled() {
    let src = PathBuf::from(std::env::var("LIBRAW_SRC").expect(
        "the `bundled` feature needs LIBRAW_SRC, the path of an unpacked libraw \
         source release. scripts/fetch_libraw.sh downloads one.",
    ));

    // wrapper.c first: static archives are searched in order, and it is the
    // one that needs symbols from libraw.
    wrapper().include(&src).define("LIBRAW_NODLL", None).compile("libraw_wrapper");

    let mut build = cc::Build::new();
    build
        .cpp(true)
        .include(&src)
        .files(sources(&src.join("src")))
        .file("src/bundled.cpp")
        // LIBRAW_NOTHREADS stays undefined: that is what makes this the
        // thread-safe libraw_r. See link_system.
        .define("LIBRAW_NODLL", None)
        // Lossy-compressed and deflated DNGs.
        .define("USE_ZLIB", None)
        .define("USE_JPEG", None)
        .define("USE_JPEG8", None)
        .flag_if_supported("-std=c++11")
        .warnings(false);

    // Set by libz-sys and mozjpeg-sys. More than one path is `PATH`-separated.
    for var in ["DEP_Z_INCLUDE", "DEP_JPEG_INCLUDE"] {
        let paths = std::env::var_os(var).unwrap_or_else(|| panic!("{var} is not set"));
        build.includes(std::env::split_paths(&paths));
    }

    if std::env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("msvc") {
        build
            .flag("/EHsc")
            .define("_CRT_SECURE_NO_WARNINGS", None)
            .define("NOMINMAX", None)
            // Leaves out rpcndr.h, whose one-byte `boolean` clashes with
            // libjpeg's int. Don't silence that with HAVE_BOOLEAN: libjpeg's
            // structs would then differ from the ones mozjpeg-sys compiled.
            .define("WIN32_LEAN_AND_MEAN", None);
        println!("cargo:rustc-link-lib=ws2_32"); // ntohs and friends
    }

    build.compile("raw_bundled");
}

/// Every .cpp under `dir` except the `_ph` placeholders, which are stand-ins
/// for features left out of a build.
fn sources(dir: &Path) -> Vec<PathBuf> {
    let mut found = Vec::new();
    let entries = std::fs::read_dir(dir).unwrap_or_else(|e| panic!("{}: {e}", dir.display()));
    for entry in entries {
        let path = entry.unwrap().path();
        let name = path.file_name().unwrap().to_string_lossy().into_owned();
        if path.is_dir() {
            found.extend(sources(&path));
        } else if name.ends_with(".cpp") && !name.ends_with("_ph.cpp") {
            found.push(path);
        }
    }
    found.sort();
    found
}

fn wrapper() -> cc::Build {
    let mut build = cc::Build::new();
    build.file("src/wrapper.c");
    build
}

/// Link the libraw installed on this machine.
fn link_system() {
    // We disable pkg-config's auto-emitted cargo metadata so we can rewrite
    // the link-libs ourselves: homebrew's libraw.pc declares `-lstdc++`, but
    // macOS toolchains link the C++ stdlib as `c++`, not `stdc++`.
    // Link libraw_r, not libraw. The BEAM runs NIF calls on several dirty
    // schedulers at once, each with its own LibRaw object. Per libraw's API
    // notes, plain libraw keeps intermediate unpacker state in globals and is
    // only safe when exactly one LibRaw object exists in the process;
    // libraw_r keeps that state per object. Both ship in the same distro and
    // Homebrew packages.
    let libraw = pkg_config::Config::new()
        .atleast_version("0.20")
        .cargo_metadata(false)
        .probe("libraw_r")
        .expect(
            "libraw_r >= 0.20 (the thread-safe libraw) not found.\n\
             Install with:\n\
             \t macOS:          brew install libraw\n\
             \t Debian/Ubuntu:  apt install libraw-dev\n\
             or set LIBRAW_SRC to compile it in (see scripts/fetch_libraw.sh).",
        );

    wrapper().includes(&libraw.include_paths).compile("libraw_wrapper");

    for path in &libraw.link_paths {
        println!("cargo:rustc-link-search=native={}", path.display());
    }
    for path in &libraw.framework_paths {
        println!("cargo:rustc-link-search=framework={}", path.display());
    }

    let is_macos = target_os() == "macos";
    for lib in &libraw.libs {
        let name = if is_macos && lib == "stdc++" { "c++" } else { lib.as_str() };
        println!("cargo:rustc-link-lib={}", name);
    }
    for fw in &libraw.frameworks {
        println!("cargo:rustc-link-lib=framework={}", fw);
    }
}
