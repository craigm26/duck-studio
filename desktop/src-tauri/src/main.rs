// Prevents an extra console window on Windows in release.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

fn main() {
    // WebKitGTK's DMA-BUF renderer draws the page as scrambled horizontal
    // stripes on the Raspberry Pi 5 (Wayland, V3D). Measured 2026-11-30 on the
    // robot Pi: garbage with it, the correct page without. Off by default on
    // Linux; set WEBKIT_DISABLE_DMABUF_RENDERER=0 to try it again.
    #[cfg(target_os = "linux")]
    if std::env::var_os("WEBKIT_DISABLE_DMABUF_RENDERER").is_none() {
        std::env::set_var("WEBKIT_DISABLE_DMABUF_RENDERER", "1");
    }
    microduck_studio_lib::run()
}
