fn main() {
    // `cc` emits `rerun-if-env-changed` lines, and once a build script emits
    // any `rerun-if-*` directive Cargo stops rerunning it on source changes.
    // Without these, edits to wrapper.c are silently ignored: the stale object
    // still links (a cdylib may leave symbols undefined) and the NIF then
    // fails to load with "undefined symbol".
    println!("cargo:rerun-if-changed=src/wrapper.c");
    println!("cargo:rerun-if-changed=build.rs");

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
             \t Debian/Ubuntu:  apt install libraw-dev",
        );

    cc::Build::new()
        .file("src/wrapper.c")
        .includes(&libraw.include_paths)
        .compile("libraw_wrapper");

    for path in &libraw.link_paths {
        println!("cargo:rustc-link-search=native={}", path.display());
    }
    for path in &libraw.framework_paths {
        println!("cargo:rustc-link-search=framework={}", path.display());
    }

    let is_macos = std::env::var("CARGO_CFG_TARGET_OS")
        .map(|s| s == "macos")
        .unwrap_or(false);

    for lib in &libraw.libs {
        let name = if is_macos && lib == "stdc++" { "c++" } else { lib.as_str() };
        println!("cargo:rustc-link-lib={}", name);
    }
    for fw in &libraw.frameworks {
        println!("cargo:rustc-link-lib=framework={}", fw);
    }

    // BEAM resolves the enif_* symbols at NIF load time, not link time.
    if is_macos {
        println!("cargo:rustc-cdylib-link-arg=-undefined");
        println!("cargo:rustc-cdylib-link-arg=dynamic_lookup");
    }
}
