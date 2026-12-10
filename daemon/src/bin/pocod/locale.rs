//! Region settings that live outside config.toml: the keyboard layouts xkb knows and the
//! system time zone (timedated).

use crate::Shared;
use serde_json::{Value, json};
use zbus::Proxy;

/// The layouts of xkeyboard-config's `base.lst`: its `! layout` section, a code and a name per line.
fn layouts(base_lst: &str) -> Vec<(String, String)> {
    base_lst
        .lines()
        .skip_while(|l| l.trim() != "! layout")
        .skip(1)
        .take_while(|l| !l.starts_with('!'))
        .filter_map(|l| {
            let (code, name) = l.trim().split_once(char::is_whitespace)?;
            Some((code.to_string(), name.trim().to_string()))
        })
        .collect()
}

async fn timedate(state: &Shared) -> Result<Proxy<'static>, String> {
    let bus = state.lock().await.system.clone().ok_or("no system bus")?;
    Proxy::new(
        &bus,
        "org.freedesktop.timedate1",
        "/org/freedesktop/timedate1",
        "org.freedesktop.timedate1",
    )
    .await
    .map_err(|e| e.to_string())
}

pub async fn handle(op: &str, req: &Value, state: &Shared) -> Option<Value> {
    let result: Result<Value, String> = match op {
        "xkb.layouts" => {
            let file = std::env::var_os("POCO_XKB").ok_or_else(|| "POCO_XKB isn't set".to_string());
            file.and_then(|f| std::fs::read_to_string(f).map_err(|e| e.to_string()))
                .map(|text| {
                    let items: Vec<Value> = layouts(&text)
                        .into_iter()
                        .map(|(code, name)| json!({ "code": code, "name": name }))
                        .collect();
                    json!({ "items": items })
                })
        }
        "time.zones" => {
            async {
                let proxy = timedate(state).await?;
                let current: String = proxy
                    .get_property("Timezone")
                    .await
                    .map_err(|e| e.to_string())?;
                let zones: Vec<String> = proxy
                    .call("ListTimezones", &())
                    .await
                    .map_err(|e| e.to_string())?;
                Ok(json!({ "current": current, "zones": zones }))
            }
            .await
        }
        "time.zone" => {
            async {
                let zone = req["zone"].as_str().ok_or("time.zone needs a zone")?;
                timedate(state)
                    .await?
                    .call::<_, _, ()>("SetTimezone", &(zone, true))
                    .await
                    .map(|()| json!({ "ok": true }))
                    .map_err(|e| e.to_string())
            }
            .await
        }
        _ => return None,
    };
    Some(result.unwrap_or_else(|e| json!({ "error": e })))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn base_lst_layout_section_parses() {
        let text = "! model\n  pc86  Generic 86-key PC\n\n! layout\n  us              English (US)\n  it              Italian\n\n! variant\n  intl     us: English (US, intl., with dead keys)\n";
        assert_eq!(
            layouts(text),
            vec![
                ("us".to_string(), "English (US)".to_string()),
                ("it".to_string(), "Italian".to_string())
            ]
        );
    }
}
