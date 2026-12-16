// Danh sách kết nối (không chứa secret) lưu trong app data; credential lưu trong Keychain.
use serde::{Deserialize, Serialize};
use std::{fs, path::PathBuf};
use tauri::{AppHandle, Manager};

const SERVICE: &str = "com.deployhub.app";

#[derive(Serialize, Deserialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct Connection {
    pub id: String,
    pub name: String,
    pub app_name: String,
}

#[derive(Serialize, Deserialize)]
pub struct Secret {
    pub user: String,
    pub password: String,
}

fn file_path(app: &AppHandle) -> Result<PathBuf, String> {
    let dir = app.path().app_data_dir().map_err(|e| e.to_string())?;
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    Ok(dir.join("connections.json"))
}

pub fn load(app: &AppHandle) -> Result<Vec<Connection>, String> {
    let path = file_path(app)?;
    if !path.exists() {
        return Ok(Vec::new());
    }
    let text = fs::read_to_string(&path).map_err(|e| e.to_string())?;
    serde_json::from_str(&text).map_err(|e| e.to_string())
}

pub fn save(app: &AppHandle, list: &[Connection]) -> Result<(), String> {
    let text = serde_json::to_string_pretty(list).map_err(|e| e.to_string())?;
    fs::write(file_path(app)?, text).map_err(|e| e.to_string())
}

pub fn set_secret(id: &str, secret: &Secret) -> Result<(), String> {
    let entry = keyring::Entry::new(SERVICE, id).map_err(|e| e.to_string())?;
    let text = serde_json::to_string(secret).map_err(|e| e.to_string())?;
    entry.set_password(&text).map_err(|e| e.to_string())
}

pub fn get_secret(id: &str) -> Result<Secret, String> {
    let entry = keyring::Entry::new(SERVICE, id).map_err(|e| e.to_string())?;
    let text = entry.get_password().map_err(|e| e.to_string())?;
    serde_json::from_str(&text).map_err(|e| e.to_string())
}

pub fn delete_secret(id: &str) -> Result<(), String> {
    let entry = keyring::Entry::new(SERVICE, id).map_err(|e| e.to_string())?;
    match entry.delete_credential() {
        Ok(()) | Err(keyring::Error::NoEntry) => Ok(()),
        Err(e) => Err(e.to_string()),
    }
}
