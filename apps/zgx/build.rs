fn main() {
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("macos") {
        use std::{path::PathBuf, process::Command};
        let source = "native/dictation_permission.m";
        println!("cargo:rerun-if-changed={source}");
        let out = PathBuf::from(std::env::var_os("OUT_DIR").unwrap());
        let object = out.join("dictation-permission.o");
        assert!(
            Command::new("clang")
                .arg("-target")
                .arg(std::env::var("TARGET").unwrap())
                .args(["-fobjc-arc", "-c", source, "-o"])
                .arg(&object)
                .status()
                .unwrap()
                .success()
        );
        assert!(
            Command::new("ar")
                .arg("crus")
                .arg(out.join("libdictation-permission.a"))
                .arg(object)
                .status()
                .unwrap()
                .success()
        );
        println!("cargo:rustc-link-search=native={}", out.display());
        println!("cargo:rustc-link-lib=static=dictation-permission");
        println!("cargo:rustc-link-lib=framework=AVFoundation");
        // The Intel SDK links CoreMedia's Swift overlay via @rpath.
        if std::env::var("CARGO_CFG_TARGET_ARCH").as_deref() == Ok("x86_64") {
            println!("cargo:rustc-link-arg-bin=kcode-zgx=-Wl,-rpath,/usr/lib/swift");
        }
    }

    let dir = std::env::var("CARGO_MANIFEST_DIR").expect("cargo sets CARGO_MANIFEST_DIR");
    let manifest = std::path::Path::new(&dir).join("../../Cargo.toml");
    println!("cargo:rerun-if-changed={}", manifest.display());
    println!("cargo:rerun-if-env-changed=KCODE_BETA_VERSION");
    let text = std::fs::read_to_string(&manifest).unwrap_or_default();
    let version = workspace_version(&text).unwrap_or_default();
    let app = std::env::var("KCODE_BETA_VERSION")
        .ok()
        .map(|v| v.trim().to_owned())
        .filter(|v| !v.is_empty())
        .unwrap_or_else(|| version.clone());
    println!("cargo:rustc-env=KCODE_VERSION={version}");
    println!("cargo:rustc-env=KCODE_APP_VERSION={app}");

    println!("cargo:rerun-if-changed=../../dist/windows/kcode.rc");
    println!("cargo:rerun-if-changed=../../dist/windows/kcode.ico");
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") {
        embed_resource::compile_for(
            "../../dist/windows/kcode.rc",
            &["kcode-zgx"],
            embed_resource::NONE,
        )
        .manifest_required()
        .expect("Windows app icon resource compilation failed");
    }
}

fn workspace_version(toml: &str) -> Option<String> {
    let mut inside = false;
    for line in toml.lines() {
        let line = line.trim();
        if line.starts_with('[') {
            inside = line == "[workspace.package]";
        } else if inside && let Some(rest) = line.strip_prefix("version") {
            let value = rest.trim_start().strip_prefix('=')?.trim();
            return Some(value.trim_matches('"').to_string());
        }
    }
    None
}
