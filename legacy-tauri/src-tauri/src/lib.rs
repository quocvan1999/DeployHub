mod profile;
mod scm;
mod store;

use store::{Connection, Secret};
use tauri::AppHandle;

fn new_id() -> String {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis().to_string())
        .unwrap_or_default()
}

#[tauri::command]
fn list_connections(app: AppHandle) -> Result<Vec<Connection>, String> {
    store::load(&app)
}

#[tauri::command]
fn create_connection(app: AppHandle, name: String, profile_xml: String) -> Result<Connection, String> {
    let name = name.trim().to_string();
    if name.is_empty() {
        return Err("Nhập tên thư mục".into());
    }
    let p = profile::parse(&profile_xml)?;
    let id = new_id();
    store::set_secret(&id, &Secret { user: p.user, password: p.password })?;
    let conn = Connection { id, name, app_name: p.app_name };
    let mut list = store::load(&app)?;
    list.push(conn.clone());
    store::save(&app, &list)?;
    Ok(conn)
}

#[tauri::command]
fn rename_connection(app: AppHandle, id: String, name: String) -> Result<(), String> {
    let name = name.trim().to_string();
    if name.is_empty() {
        return Err("Nhập tên thư mục".into());
    }
    let mut list = store::load(&app)?;
    let conn = list.iter_mut().find(|c| c.id == id).ok_or("Không tìm thấy kết nối")?;
    conn.name = name;
    store::save(&app, &list)
}

#[tauri::command]
fn delete_connection(app: AppHandle, id: String) -> Result<(), String> {
    let mut list = store::load(&app)?;
    list.retain(|c| c.id != id);
    store::delete_secret(&id)?;
    store::save(&app, &list)
}

#[tauri::command]
async fn check_connection(app: AppHandle, id: String) -> Result<scm::ScmStatus, String> {
    let list = store::load(&app)?;
    let conn = list.iter().find(|c| c.id == id).ok_or("Không tìm thấy kết nối")?;
    let secret = store::get_secret(&id)?;
    scm::check(&conn.app_name, &secret.user, &secret.password).await
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .invoke_handler(tauri::generate_handler![
            list_connections,
            create_connection,
            rename_connection,
            delete_connection,
            check_connection
        ])
        .run(tauri::generate_context!())
        .expect("lỗi khi chạy DeployHub");
}
