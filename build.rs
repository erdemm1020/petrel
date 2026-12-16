// Compile la coque native (Objective-C++) et la lie à l'exécutable Rust.

use std::{env, fs};

fn main() {
    println!("cargo:rerun-if-changed=src/native");

    let mut native: Vec<_> = fs::read_dir("src/native")
        .expect("dossier src/native")
        .filter_map(Result::ok)
        .map(|entry| entry.path())
        .filter(|path| path.extension().is_some_and(|ext| ext == "mm"))
        .collect();
    native.sort();

    let mut build = cc::Build::new();
    build
        .cpp(true)
        .files(&native)
        .flag("-std=c++20")
        .flag("-fobjc-arc")
        .flag("-fvisibility=hidden")
        .flag("-Wall")
        .flag("-Wextra")
        .flag("-Wno-unused-parameter") // paramètres imposés par les callbacks Cocoa
        .warnings_into_errors(true);
    // Les builds de débogage acceptent un script d'automatisation (PETREL_SCRIPT).
    if env::var("PROFILE").is_ok_and(|profile| profile == "debug") {
        build.define("PETREL_DEBUG", "1");
    }
    build.compile("petrel_native");

    for framework in [
        "Cocoa",
        "WebKit",
        "QuartzCore",
        "UniformTypeIdentifiers",
        "Security",
    ] {
        println!("cargo:rustc-link-lib=framework={framework}");
    }
}
