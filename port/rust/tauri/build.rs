//! Tauri's build step: it reads `tauri.conf.json` and embeds `frontend/`.

/// Run it, again whenever the explanation pages change.
fn main() {
    println!("cargo:rerun-if-changed=../../gui/pages.json");
    println!("cargo:rerun-if-changed=../../gui/demos.json");
    tauri_build::build();
}
