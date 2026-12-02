use hbb_common::{config, log};
use std::collections::HashMap;

const CONFIG: &str = include_str!("../dexdesk/config.json");

#[derive(serde::Deserialize, Default)]
#[serde(default)]
struct DexConfig {
    #[serde(rename = "app-name")]
    app_name: String,
    #[serde(rename = "default-settings")]
    default_settings: HashMap<String, String>,
    #[serde(rename = "default-local-settings")]
    default_local_settings: HashMap<String, String>,
    #[serde(rename = "default-display-settings")]
    default_display_settings: HashMap<String, String>,
}

pub fn apply() {
    let cfg: DexConfig = match serde_json::from_str(CONFIG) {
        Ok(c) => c,
        Err(e) => {
            log::error!("Invalid DexDesk config: {e}");
            return;
        }
    };
    if !cfg.app_name.is_empty() {
        *config::APP_NAME.write().unwrap() = cfg.app_name;
    }
    let non_empty = |m: HashMap<String, String>| m.into_iter().filter(|(_, v)| !v.is_empty());
    config::DEFAULT_SETTINGS
        .write()
        .unwrap()
        .extend(non_empty(cfg.default_settings));
    config::DEFAULT_LOCAL_SETTINGS
        .write()
        .unwrap()
        .extend(non_empty(cfg.default_local_settings));
    config::DEFAULT_DISPLAY_SETTINGS
        .write()
        .unwrap()
        .extend(non_empty(cfg.default_display_settings));
}
