fn main() {
    println!("cargo:rerun-if-env-changed=GITZ_VERSION");

    // Version comes only from GITZ_VERSION (the release workflow sets it to the tag of the new release).
    // Everything else is "dev", and a "dev" build refuses to --update.
    let version = match std::env::var("GITZ_VERSION") {
        Ok(val) if !val.trim().is_empty() => val.trim().to_string(),
        _ => "dev".to_string(),
    };

    println!("cargo:rustc-env=GITZ_BUILD_VERSION={version}");
}
