//! Microduck Studio, desktop shell.
//!
//! The app is the web front end in `../src`; this side is deliberately thin in
//! 0.1. It owns the one thing a webview does badly on every platform: saving a
//! file where the person chooses. The real-duck link (LAN WebSocket to robotd,
//! and BLE) lands here later, because an https page cannot reach a LAN robot.
use tauri_plugin_dialog::DialogExt;

/// Ask where to save, then write `contents` there. Returns the path, or None if
/// the person cancelled.
#[tauri::command]
async fn save_file(app: tauri::AppHandle, name: String, contents: String) -> Result<Option<String>, String> {
    let ext = std::path::Path::new(&name)
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("json")
        .to_string();
    let picked = app
        .dialog()
        .file()
        .set_file_name(&name)
        .add_filter(ext.clone(), &[ext.as_str()])
        .blocking_save_file();
    let Some(path) = picked else { return Ok(None) };
    let path = path.into_path().map_err(|e| e.to_string())?;
    std::fs::write(&path, contents).map_err(|e| e.to_string())?;
    Ok(Some(path.display().to_string()))
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .invoke_handler(tauri::generate_handler![save_file])
        .run(tauri::generate_context!())
        .expect("error while running Microduck Studio");
}
