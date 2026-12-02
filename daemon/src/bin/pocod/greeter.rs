//! The login screen's side of pocod (board HLogin). With POCO_GREETER set, pocod runs for
//! poco-greeter under greetd: no session exists, so it serves only the theme, the people
//! and modes to pick from, the last choices, and restart and shut down. In a session it
//! copies the look (skin, theme, accent, wallpaper) to the greeter's folder, since the
//! greeter can't read anyone's home.

use serde_json::{Value, json};
use std::path::{Path, PathBuf};

/// /var/lib/poco/greeter, or $POCO_GREETER_DIR: the shared look and the last choices.
pub fn dir() -> PathBuf {
    std::env::var_os("POCO_GREETER_DIR")
        .map_or_else(|| PathBuf::from("/var/lib/poco/greeter"), PathBuf::from)
}

pub fn active() -> bool {
    std::env::var_os("POCO_GREETER").is_some()
}

/// Copies the session's look to the greeter's folder, if there is one this user may write.
pub fn share(config: &Value) {
    let d = dir();
    if active() || !d.is_dir() {
        return;
    }
    let a = &config["appearance"];
    let wallpaper = a["wallpaper"].as_str().unwrap_or_default();
    let shared = if wallpaper.is_empty() {
        String::new()
    } else {
        let src = pocod::providers::expand(wallpaper);
        let dst = d.join("wallpaper");
        let stale = |s: &Path, d: &Path| -> bool {
            let (Ok(a), Ok(b)) = (s.metadata(), d.metadata()) else {
                return true;
            };
            a.len() != b.len() || a.modified().ok() > b.modified().ok()
        };
        if stale(&src, &dst) && std::fs::copy(&src, &dst).is_err() {
            return;
        }
        dst.to_string_lossy().into_owned()
    };
    let mut text = String::new();
    for (key, v) in [
        ("skin", a["skin"].clone()),
        ("theme", a["theme"].clone()),
        ("accent", a["accent"].clone()),
        ("motion", a["motion"].clone()),
        ("keys", a["keys"].clone()),
        ("wallpaper", json!(shared)),
    ] {
        text = pocod::config::edit(&text, &format!("appearance.{key}"), &v).unwrap_or(text);
    }
    let file = d.join("config.toml");
    if std::fs::read_to_string(&file).is_ok_and(|old| old == text) {
        return;
    }
    let _ = std::fs::write(file, text);
}

/// Accounts people log in with: a uid from 1000, a real shell.
fn users(passwd: &str) -> Vec<Value> {
    passwd
        .lines()
        .filter_map(|l| {
            let f: Vec<&str> = l.split(':').collect();
            let uid: u32 = f.get(2)?.parse().ok()?;
            let shell = f.get(6)?;
            let real = (1000..60000).contains(&uid)
                && !shell.ends_with("nologin")
                && !shell.ends_with("false");
            real.then(|| {
                let name = f
                    .get(4)
                    .and_then(|g| g.split(',').next())
                    .filter(|n| !n.is_empty())
                    .unwrap_or(f[0]);
                json!({ "user": f[0], "name": name })
            })
        })
        .collect()
}

/// The modes to start: /etc/poco/modes.toml if there is one, else every Wayland session file.
fn sessions() -> Vec<Value> {
    if let Ok(text) = std::fs::read_to_string("/etc/poco/modes.toml")
        && let Ok(doc) = toml_edit::de::from_str::<Value>(&text)
    {
        let modes = doc["mode"].as_array().cloned().unwrap_or_default();
        let files = desktop_sessions();
        return modes
            .iter()
            .filter_map(|m| {
                let name = m["name"].as_str()?;
                let id = m["session"].as_str()?;
                let exec = files.iter().find(|f| f["id"] == id).map(|f| f["exec"].clone()).unwrap_or(json!(id));
                Some(json!({ "name": name, "exec": exec, "account": m["account"].as_str().unwrap_or("self"), "id": id }))
            })
            .collect();
    }
    desktop_sessions()
}

fn desktop_sessions() -> Vec<Value> {
    let dirs = std::env::var("XDG_DATA_DIRS").unwrap_or_default();
    let mut out: Vec<Value> = Vec::new();
    for d in dirs
        .split(':')
        .chain(["/run/current-system/sw/share", "/usr/share"])
    {
        for e in std::fs::read_dir(PathBuf::from(d).join("wayland-sessions"))
            .into_iter()
            .flatten()
            .flatten()
        {
            let id = e
                .path()
                .file_stem()
                .map(|s| s.to_string_lossy().into_owned())
                .unwrap_or_default();
            if out.iter().any(|o| o["id"] == id.as_str()) {
                continue;
            }
            let text = std::fs::read_to_string(e.path()).unwrap_or_default();
            let get = |k: &str| {
                text.lines()
                    .find_map(|l| l.strip_prefix(&format!("{k}=")))
                    .map(String::from)
            };
            if let (Some(name), Some(exec)) = (get("Name"), get("Exec")) {
                out.push(json!({ "name": name, "exec": exec, "account": "self", "id": id }));
            }
        }
    }
    out
}

fn last_file() -> PathBuf {
    dir().join("last.json")
}

pub fn handle(op: &str, req: &Value) -> Option<Value> {
    Some(match op {
        "greeter.state" => {
            let last: Value = std::fs::read_to_string(last_file())
                .ok()
                .and_then(|t| serde_json::from_str(&t).ok())
                .unwrap_or(json!({}));
            let options: Value = std::fs::read_to_string("/etc/poco/greeter.toml")
                .ok()
                .and_then(|t| toml_edit::de::from_str(&t).ok())
                .unwrap_or(json!({}));
            let mut people = users(&std::fs::read_to_string("/etc/passwd").unwrap_or_default());
            // The last person first.
            if let Some(i) = people.iter().position(|p| p["user"] == last["user"]) {
                let p = people.remove(i);
                people.insert(0, p);
            }
            let host = std::fs::read_to_string("/proc/sys/kernel/hostname")
                .unwrap_or_default()
                .trim()
                .to_string();
            json!({ "users": people, "sessions": sessions(), "last": last, "options": options, "host": host })
        }
        // The person and the mode that logged in, and each person's own mode for next time.
        "greeter.remember" => {
            let mut last: Value = std::fs::read_to_string(last_file())
                .ok()
                .and_then(|t| serde_json::from_str(&t).ok())
                .unwrap_or(json!({}));
            let user = req["user"].as_str().unwrap_or_default();
            last["user"] = user.into();
            last["session"][user] = req["session"].clone();
            match std::fs::write(last_file(), last.to_string()) {
                Ok(()) => json!({ "ok": true }),
                Err(e) => json!({ "error": e.to_string() }),
            }
        }
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_people_with_a_shell_are_offered() {
        let passwd = "root:x:0:0:root:/root:/bin/sh\nduck:x:1000:100:Duck,,,:/home/duck:/run/current-system/sw/bin/fish\nnix:x:30001:30000::/var/empty:/run/current-system/sw/bin/nologin\nana:x:1001:100::/home/ana:/bin/bash\n";
        let u = users(passwd);
        assert_eq!(
            u,
            vec![
                json!({ "user": "duck", "name": "Duck" }),
                json!({ "user": "ana", "name": "ana" })
            ]
        );
    }
}
