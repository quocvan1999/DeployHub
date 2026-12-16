// Kiểm tra SCM (Kudu) bằng credential của publish profile.
use serde::Serialize;
use std::time::Duration;

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ScmStatus {
    pub ok: bool,
    pub message: String,
}

pub async fn check(app_name: &str, user: &str, password: &str) -> Result<ScmStatus, String> {
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(15))
        .build()
        .map_err(|e| e.to_string())?;
    let url = format!("https://{}.scm.azurewebsites.net/api/settings", app_name);
    let res = client
        .get(&url)
        .basic_auth(user, Some(password))
        .send()
        .await
        .map_err(|e| format!("Không kết nối được: {}", e))?;

    Ok(match res.status().as_u16() {
        200 => ScmStatus { ok: true, message: "Kết nối OK, SCM đang bật".into() },
        401 | 403 => ScmStatus {
            ok: false,
            message: "SCM Basic Auth đang tắt hoặc credential không đúng (HTTP 401)".into(),
        },
        code => ScmStatus { ok: false, message: format!("Lỗi HTTP {}", code) },
    })
}
