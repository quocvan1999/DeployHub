// Đọc publish profile của Azure App Service. Không ghi file ra đĩa.
pub struct Profile {
    pub app_name: String,
    pub user: String,
    pub password: String,
}

pub fn parse(xml: &str) -> Result<Profile, String> {
    let doc = roxmltree::Document::parse(xml)
        .map_err(|_| "File không phải publish profile hợp lệ".to_string())?;
    let node = doc
        .descendants()
        .find(|n| n.has_tag_name("publishProfile") && n.attribute("publishMethod") == Some("MSDeploy"))
        .ok_or("Không tìm thấy block MSDeploy trong profile")?;

    let user = node.attribute("userName").unwrap_or("").trim().to_string();
    let password = node.attribute("userPWD").unwrap_or("").to_string();
    // userName có dạng "$<tên-app>"
    let app_name = user.trim_start_matches('$').to_string();

    if app_name.is_empty() || password.is_empty() {
        return Err("Profile thiếu userName hoặc userPWD".into());
    }
    Ok(Profile { app_name, user, password })
}

#[cfg(test)]
mod tests {
    use super::parse;

    const SAMPLE: &str = r#"<?xml version="1.0" encoding="utf-8"?>
<publishData>
  <publishProfile profileName="demo-app - Web Deploy" publishMethod="MSDeploy" userName="$demo-app" userPWD="secret-pass" />
  <publishProfile profileName="demo-app - FTP" publishMethod="FTP" userName="demo-app\\demo-app" userPWD="ftp-pass" />
</publishData>"#;

    #[test]
    fn lấy_đúng_block_msdeploy() {
        let p = parse(SAMPLE).unwrap();
        assert_eq!(p.app_name, "demo-app");
        assert_eq!(p.user, "$demo-app");
        assert_eq!(p.password, "secret-pass");
    }

    #[test]
    fn từ_chối_file_không_hợp_lệ() {
        assert!(parse("không phải xml").is_err());
    }
}
