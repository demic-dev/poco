//! Scripts & services (board HServices): what runs without a window, as systemd user units.
//! Scripts are `~/.config/poco/scripts/<name>.toml`, which pocod writes as
//! `poco-<name>.service` plus a `.timer` or `.path`; services are the user units you
//! installed (those under `~/.config/systemd/user`); login apps are the units systemd's
//! XDG autostart generator makes. pocod reads them with `systemctl --user` and `journalctl`,
//! and checks every 30 s for one that starts or stops failing.

use crate::{Events, Shared, now, post, run};
use pocod::notifications::Notification;
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    path::{Path, PathBuf},
    time::Duration,
};
use tokio::process::Command;

/// How often pocod looks for a unit that failed or recovered.
const POLL: Duration = Duration::from_secs(30);
/// Written into every unit pocod makes, so it only ever removes its own.
const MARK: &str = "# Managed by poco from ~/.config/poco/scripts";
/// systemd's journal message ids for a unit that finished well and one that failed.
const MSG_SUCCESS: &str = "7ad2d189f7e94e70a38c781354912448";
const MSG_FAILURE: &str = "d9b373ed55a64feb8242e02dbe79a49c";
/// User units that are poco's own or the session's, kept out of "your" services.
const OWN: &[&str] = &["poco", "pocod", "niri"];

#[derive(Default)]
pub struct Services {
    /// Unit → its state at the last poll: "failed", "restarting" or "".
    seen: HashMap<String, String>,
    /// The list the shell last got, to send it only when it changes.
    pub last: Value,
}

fn home() -> PathBuf {
    PathBuf::from(std::env::var_os("HOME").unwrap_or_default())
}

fn config_home() -> PathBuf {
    std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| home().join(".config"))
}

async fn systemctl(args: &[&str]) -> Result<String, String> {
    let out = Command::new("systemctl")
        .arg("--user")
        .args(args)
        .output()
        .await
        .map_err(|e| format!("systemctl: {e}"))?;
    if out.status.success() {
        Ok(String::from_utf8_lossy(&out.stdout).to_string())
    } else {
        Err(String::from_utf8_lossy(&out.stderr).trim().to_string())
    }
}

/// A script's file, read from TOML.
#[derive(Debug, PartialEq)]
pub struct Script {
    pub name: String,
    pub run: String,
    pub when: String,
    pub catch_up: bool,
    pub keep_awake: bool,
    pub ac_power: bool,
}

pub fn parse_script(name: &str, text: &str) -> Result<Script, String> {
    let v: Value = toml_edit::de::from_str(text).map_err(|e| e.to_string())?;
    let s = |k: &str| v[k].as_str().unwrap_or_default().to_string();
    let run = s("run");
    if run.is_empty() {
        return Err("run is missing".into());
    }
    Ok(Script {
        name: v["name"].as_str().unwrap_or(name).to_string(),
        run,
        when: s("when"),
        catch_up: v["catch_up"].as_bool().unwrap_or(true),
        keep_awake: v["keep_awake"].as_bool().unwrap_or(false),
        ac_power: v["only_if"]
            .as_array()
            .is_some_and(|a| a.iter().any(|c| c == "ac-power")),
    })
}

/// `~/x` as systemd writes the home directory in a unit.
fn unit_path(p: &str) -> String {
    match p.strip_prefix("~/") {
        Some(rest) => format!("%h/{rest}"),
        None => p.to_string(),
    }
}

/// A script's service, and its trigger's unit as (suffix, text).
pub type Units = (String, Option<(&'static str, String)>);

/// The units for a script: the service, then the trigger's unit as (suffix, text), if any.
/// `when` is `daily HH:MM`, `every <n>m` or `every <n>h`, `login`, or `path:<dir>`.
pub fn render(s: &Script) -> Result<Units, String> {
    let exec = if s.keep_awake {
        format!(
            "systemd-inhibit --what=sleep --why={} {}",
            s.name,
            unit_path(&s.run)
        )
    } else {
        unit_path(&s.run)
    };
    let condition = if s.ac_power {
        "ConditionACPower=true\n"
    } else {
        ""
    };
    let install = if s.when == "login" {
        "\n[Install]\nWantedBy=default.target\n"
    } else {
        ""
    };
    let service = format!(
        "{MARK}/{name}.toml\n[Unit]\nDescription={name}\n{condition}\n[Service]\nType=oneshot\nExecStart={exec}\n{install}",
        name = s.name
    );
    let words: Vec<&str> = s.when.split_whitespace().collect();
    let trigger = match words.as_slice() {
        ["login"] => None,
        ["daily", time] if time.len() == 5 && time.as_bytes()[2] == b':' => Some((
            "timer",
            format!(
                "{MARK}/{n}.toml\n[Timer]\nOnCalendar=*-*-* {time}:00\nPersistent={p}\n\n[Install]\nWantedBy=timers.target\n",
                n = s.name,
                p = s.catch_up
            ),
        )),
        ["every", every] => {
            let (n, unit) = every.split_at(every.len().saturating_sub(1));
            let unit = match unit {
                "m" => "min",
                "h" => "h",
                _ => {
                    return Err(format!(
                        "when: {every}: expected minutes (10m) or hours (2h)"
                    ));
                }
            };
            n.parse::<u32>()
                .map_err(|_| format!("when: {every}: not a number"))?;
            Some((
                "timer",
                format!(
                    "{MARK}/{s}.toml\n[Timer]\nOnBootSec={n}{unit}\nOnUnitActiveSec={n}{unit}\n\n[Install]\nWantedBy=timers.target\n",
                    s = s.name
                ),
            ))
        }
        [path] if path.starts_with("path:") => Some((
            "path",
            format!(
                "{MARK}/{n}.toml\n[Path]\nPathChanged={dir}\n\n[Install]\nWantedBy=default.target\n",
                n = s.name,
                dir = unit_path(&path[5..])
            ),
        )),
        _ => {
            return Err(format!(
                "when: {:?}: expected daily HH:MM, every 10m, login or path:<dir>",
                s.when
            ));
        }
    };
    Ok((service, trigger))
}

/// Writes each script's units, removes the units of scripts that are gone, and reloads
/// systemd when anything changed. Returns the scripts and the problems with their files.
async fn sync() -> (Vec<Script>, Vec<String>) {
    let dir = config_home().join("poco/scripts");
    let units = config_home().join("systemd/user");
    let mut scripts = Vec::new();
    let mut problems = Vec::new();
    let mut wanted: Vec<String> = Vec::new();
    let mut fresh: Vec<String> = Vec::new();
    let mut changed = false;
    // So Settings' "Open folder" has a folder to open.
    let _ = std::fs::create_dir_all(&dir);
    for entry in std::fs::read_dir(&dir).into_iter().flatten().flatten() {
        let path = entry.path();
        if path.extension().is_none_or(|e| e != "toml") {
            continue;
        }
        let stem = path
            .file_stem()
            .unwrap_or_default()
            .to_string_lossy()
            .to_string();
        let parsed = std::fs::read_to_string(&path)
            .map_err(|e| e.to_string())
            .and_then(|t| parse_script(&stem, &t))
            .and_then(|s| render(&s).map(|units| (s, units)));
        let (script, (service, trigger)) = match parsed {
            Ok(x) => x,
            Err(e) => {
                problems.push(format!("scripts/{stem}.toml: {e}"));
                continue;
            }
        };
        let base = format!("poco-{}", script.name);
        let mut files = vec![(format!("{base}.service"), service)];
        if let Some((suffix, text)) = trigger {
            files.push((format!("{base}.{suffix}"), text));
        }
        for (file, text) in files {
            let target = units.join(&file);
            if std::fs::read_to_string(&target).ok().as_deref() != Some(text.as_str()) {
                let _ = std::fs::create_dir_all(&units);
                if let Err(e) = std::fs::write(&target, &text) {
                    problems.push(format!("{}: {e}", target.display()));
                    continue;
                }
                changed = true;
                if !file.ends_with(".service") || script.when == "login" {
                    fresh.push(file.clone());
                }
            }
            wanted.push(file);
        }
        scripts.push(script);
    }
    // Units of scripts whose file went away.
    let mut gone = Vec::new();
    for entry in std::fs::read_dir(&units).into_iter().flatten().flatten() {
        let name = entry.file_name().to_string_lossy().to_string();
        let ours = std::fs::read_to_string(entry.path()).is_ok_and(|t| t.starts_with(MARK));
        if ours && !wanted.contains(&name) {
            gone.push(name);
        }
    }
    if !gone.is_empty() {
        let mut args = vec!["disable", "--now"];
        args.extend(gone.iter().map(String::as_str));
        let _ = systemctl(&args).await;
        for name in &gone {
            let _ = std::fs::remove_file(units.join(name));
        }
        changed = true;
    }
    if changed {
        let _ = systemctl(&["daemon-reload"]).await;
    }
    if !fresh.is_empty() {
        let mut args = vec!["enable", "--now"];
        args.extend(fresh.iter().map(String::as_str));
        if let Err(e) = systemctl(&args).await {
            problems.push(e);
        }
    }
    (scripts, problems)
}

/// `systemctl show` for several units: one map of properties per unit, in order.
async fn show(units: &[String], props: &str) -> Vec<HashMap<String, String>> {
    if units.is_empty() {
        return Vec::new();
    }
    let mut args = vec!["show", "--timestamp=unix", "-p", props];
    args.extend(units.iter().map(String::as_str));
    systemctl(&args)
        .await
        .unwrap_or_default()
        .split("\n\n")
        .map(|block| {
            block
                .lines()
                .filter_map(|l| l.split_once('='))
                .map(|(k, v)| (k.to_string(), v.to_string()))
                .collect()
        })
        .filter(|m: &HashMap<String, String>| m.contains_key("Id"))
        .collect()
}

fn stamp(v: Option<&String>) -> u64 {
    v.and_then(|s| s.strip_prefix('@'))
        .and_then(|s| s.parse().ok())
        .unwrap_or(0)
}

/// The program a unit runs, from `ExecStart={ path=… ; argv[]=… ; … }`.
fn exec_argv(v: Option<&String>) -> String {
    v.and_then(|s| s.split(" ; ").find_map(|p| p.strip_prefix("argv[]=")))
        .unwrap_or_default()
        .to_string()
}

/// A unit's state in words, as the list shows it, and its colour's name.
pub fn status(p: &HashMap<String, String>, t: u64) -> (String, &'static str) {
    let get = |k: &str| p.get(k).map(String::as_str).unwrap_or_default();
    let restarts: u32 = get("NRestarts").parse().unwrap_or(0);
    match (get("ActiveState"), get("SubState")) {
        ("failed", _) => ("failed".into(), "fail"),
        (_, "auto-restart") | ("activating", _) if restarts > 0 => {
            (format!("restarting, try {}", restarts + 1), "restart")
        }
        ("active", "running") => (
            format!("running {}", ago(t, stamp(p.get("ActiveEnterTimestamp")))),
            "ok",
        ),
        ("active", _) => ("ok".into(), "ok"),
        _ => match stamp(p.get("ExecMainExitTimestamp")) {
            0 => ("stopped".into(), "idle"),
            at if get("Result") == "success" => (format!("ok {}", ago(t, at)), "ok"),
            _ => ("failed".into(), "fail"),
        },
    }
}

fn ago(now: u64, at: u64) -> String {
    let s = now.saturating_sub(at);
    match s {
        0..60 => "now".into(),
        60..3600 => format!("{} min ago", s / 60),
        3600..86400 => format!("{} h ago", s / 3600),
        _ => format!("{} d", s / 86400),
    }
}

/// The schedule in words: `daily 02:00` becomes "daily 02:00", `path:~/Downloads` "new file in Downloads".
pub fn when_words(when: &str) -> String {
    match when.strip_prefix("path:") {
        Some(dir) => format!(
            "new file in {}",
            Path::new(dir)
                .file_name()
                .map_or(dir.into(), |n| n.to_string_lossy())
        ),
        None if when == "login" => "at login".into(),
        None => when.to_string(),
    }
}

/// Everything the palette and Settings list.
async fn list() -> Value {
    let (scripts, problems) = sync().await;
    let t = now();
    let user_dir = config_home()
        .join("systemd/user")
        .to_string_lossy()
        .to_string();
    let files: Vec<Value> = serde_json::from_str(
        &systemctl(&[
            "list-unit-files",
            "--type=service",
            "--output=json",
            "--no-pager",
        ])
        .await
        .unwrap_or_default(),
    )
    .unwrap_or_default();
    let names: Vec<String> = files
        .iter()
        .filter_map(|f| f["unit_file"].as_str())
        .filter(|n| !n.ends_with("@.service"))
        .map(String::from)
        .collect();
    let props = show(
        &names,
        "Id,Description,FragmentPath,SourcePath,ActiveState,SubState,Result,NRestarts,ExecMainStatus,ExecMainExitTimestamp,ActiveEnterTimestamp,UnitFileState,ExecStart",
    )
    .await;
    let timers = show(
        &scripts
            .iter()
            .map(|s| format!("poco-{}.timer", s.name))
            .chain(scripts.iter().map(|s| format!("poco-{}.path", s.name)))
            .collect::<Vec<_>>(),
        "Id,ActiveState,LoadState",
    )
    .await;
    let trigger_on = |name: &str| {
        timers.iter().any(|p| {
            p.get("LoadState").is_some_and(|s| s == "loaded")
                && p["Id"].starts_with(&format!("poco-{name}."))
                && p.get("ActiveState").is_some_and(|s| s == "active")
        })
    };
    let mut items = Vec::new();
    let mut system = 0;
    for p in &props {
        let id = p["Id"].clone();
        let (st, state) = status(p, t);
        let get = |k: &str| p.get(k).cloned().unwrap_or_default();
        let enabled = matches!(
            get("UnitFileState").as_str(),
            "enabled" | "generated" | "linked"
        );
        let mut item = json!({
            "unit": id,
            "name": get("Description"),
            "status": st,
            "state": state,
            "enabled": enabled,
            "exec": exec_argv(p.get("ExecStart")),
            "exit": get("ExecMainStatus").parse::<i64>().unwrap_or(0),
        });
        if let Some(script) = scripts
            .iter()
            .find(|s| id == format!("poco-{}.service", s.name))
        {
            item["kind"] = "script".into();
            item["name"] = script.name.clone().into();
            item["exec"] = script.run.clone().into();
            item["when"] = when_words(&script.when).into();
            item["trigger"] = if script.when.starts_with("path:") {
                "folder"
            } else if script.when == "login" {
                "logout"
            } else {
                "timer"
            }
            .into();
            item["enabled"] =
                (script.when == "login" && enabled || trigger_on(&script.name)).into();
            item["file"] = config_home()
                .join(format!("poco/scripts/{}.toml", script.name))
                .to_string_lossy()
                .to_string()
                .into();
        } else if id.starts_with("app-") && id.ends_with("@autostart.service") {
            item["kind"] = "login".into();
            item["when"] = "at login".into();
            item["trigger"] = "logout".into();
            item["file"] = get("SourcePath").into();
            item["status"] = if get("ActiveState") == "active" {
                "open"
            } else {
                "closed"
            }
            .into();
            item["state"] = if get("ActiveState") == "active" {
                "ok"
            } else {
                "idle"
            }
            .into();
            // A login app the user hid has Hidden=true in its own copy, which the generator skips.
            item["enabled"] = true.into();
        } else if get("FragmentPath").starts_with(&user_dir)
            && !OWN.iter().any(|o| id.starts_with(o))
        {
            item["kind"] = "service".into();
            item["file"] = get("FragmentPath").into();
            item["when"] = if enabled { "always" } else { "on demand" }.into();
            item["trigger"] = if enabled { "power" } else { "bolt" }.into();
        } else {
            system += 1;
            continue;
        }
        items.push(item);
    }
    items.extend(hidden_login_apps(&items));
    json!({ "items": items, "system": system, "problems": problems })
}

/// Login apps you switched off: their copy in ~/.config/autostart says Hidden=true, so the
/// generator makes no unit for them.
fn hidden_login_apps(items: &[Value]) -> Vec<Value> {
    let dir = config_home().join("autostart");
    std::fs::read_dir(&dir)
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|e| {
            let text = std::fs::read_to_string(e.path()).ok()?;
            if !text.lines().any(|l| l.trim() == "Hidden=true") {
                return None;
            }
            let name = text.lines().find_map(|l| l.strip_prefix("Name="))?.to_string();
            let file = e.path().to_string_lossy().to_string();
            if items.iter().any(|i| i["file"] == file.as_str()) {
                return None;
            }
            Some(json!({ "unit": "", "kind": "login", "name": name, "when": "at login", "trigger": "logout", "status": "off", "state": "idle", "enabled": false, "file": file }))
        })
        .collect()
}

/// Turns a login app on or off with its own copy in ~/.config/autostart.
fn set_login(file: &str, on: bool) -> Result<(), String> {
    let source = Path::new(file);
    let name = source.file_name().ok_or("no file name")?;
    let dir = config_home().join("autostart");
    let copy = dir.join(name);
    let text = std::fs::read_to_string(if copy.exists() { &copy } else { source })
        .map_err(|e| e.to_string())?;
    let mut lines: Vec<String> = text
        .lines()
        .filter(|l| !l.starts_with("Hidden="))
        .map(String::from)
        .collect();
    if !on {
        let at = lines
            .iter()
            .position(|l| l.trim() == "[Desktop Entry]")
            .map_or(lines.len(), |i| i + 1);
        lines.insert(at, "Hidden=true".into());
    }
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    std::fs::write(&copy, lines.join("\n") + "\n").map_err(|e| format!("{}: {e}", copy.display()))
}

async fn journal(args: &[&str]) -> Vec<Value> {
    let out = Command::new("journalctl")
        .args(["--user", "-o", "json", "--no-pager"])
        .args(args)
        .output()
        .await;
    out.map(|o| {
        String::from_utf8_lossy(&o.stdout)
            .lines()
            .filter_map(|l| serde_json::from_str(l).ok())
            .collect()
    })
    .unwrap_or_default()
}

/// The last 12 runs, oldest first (true for a good one), and the last run's output.
async fn detail(unit: &str, lines: usize) -> Value {
    let filter = format!("USER_UNIT={unit}");
    let (ok, bad) = (
        format!("MESSAGE_ID={MSG_SUCCESS}"),
        format!("MESSAGE_ID={MSG_FAILURE}"),
    );
    let runs: Vec<bool> = journal(&[&filter, &ok, &bad, "-n", "12"])
        .await
        .iter()
        .map(|e| e["MESSAGE_ID"] == MSG_SUCCESS)
        .collect();
    let invocation = show(&[unit.to_string()], "Id,InvocationID").await;
    let id = invocation
        .first()
        .and_then(|p| p.get("InvocationID"))
        .cloned()
        .unwrap_or_default();
    let n = lines.to_string();
    let by_run = format!("_SYSTEMD_INVOCATION_ID={id}");
    let mut log = if id.is_empty() {
        Vec::new()
    } else {
        journal(&[&by_run, "-n", &n]).await
    };
    if log.is_empty() {
        log = journal(&["-u", unit, "-n", &n]).await;
    }
    let log: Vec<Value> = log
        .iter()
        .map(|e| {
            let us: u64 = e["__REALTIME_TIMESTAMP"]
                .as_str()
                .and_then(|s| s.parse().ok())
                .unwrap_or(0);
            let priority: u8 = e["PRIORITY"]
                .as_str()
                .and_then(|s| s.parse().ok())
                .unwrap_or(6);
            // A message that isn't valid UTF-8 comes as an array of bytes.
            let message = match &e["MESSAGE"] {
                Value::String(s) => s.clone(),
                Value::Array(bytes) => String::from_utf8_lossy(
                    &bytes
                        .iter()
                        .filter_map(|b| b.as_u64().map(|b| b as u8))
                        .collect::<Vec<_>>(),
                )
                .to_string(),
                _ => String::new(),
            };
            json!({ "t": us / 1_000_000, "m": message, "warn": priority <= 4 })
        })
        .collect();
    json!({ "runs": runs, "log": log })
}

fn unit_of(req: &Value) -> Result<String, String> {
    match req["unit"].as_str() {
        Some(u) if u.ends_with(".service") && !u.contains('/') => Ok(u.to_string()),
        _ => Err("needs unit, a .service".into()),
    }
}

/// Runs a script now or restarts a service; pauses or resumes; starts with the session or not.
async fn act(op: &str, req: &Value) -> Result<(), String> {
    let kind = req["kind"].as_str().unwrap_or_default();
    if kind == "login" && op == "services.enable" {
        return set_login(
            req["file"].as_str().unwrap_or_default(),
            req["on"].as_bool().unwrap_or(true),
        );
    }
    let unit = unit_of(req)?;
    let trigger = |suffix: &str| unit.replace(".service", suffix);
    match op {
        "services.run" => systemctl(&[
            if kind == "script" { "start" } else { "restart" },
            "--no-block",
            &unit,
        ])
        .await
        .map(drop),
        "services.pause" | "services.enable" => {
            let on = match op {
                "services.enable" => req["on"].as_bool().unwrap_or(true),
                _ => req["enabled"] == false,
            };
            if kind == "script" {
                let path = config_home().join("systemd/user").join(trigger(".path"));
                let t = if path.exists() {
                    trigger(".path")
                } else {
                    trigger(".timer")
                };
                systemctl(&[if on { "enable" } else { "disable" }, "--now", &t])
                    .await
                    .map(drop)
            } else if op == "services.pause" {
                systemctl(&[if on { "start" } else { "stop" }, &unit])
                    .await
                    .map(drop)
            } else {
                systemctl(&[if on { "enable" } else { "disable" }, &unit])
                    .await
                    .map(drop)
            }
        }
        _ => Err(format!("unknown op {op}")),
    }
}

pub async fn handle(op: &str, req: &Value, state: &Shared, events: &Events) -> Option<Value> {
    Some(match op {
        "services.list" => {
            let l = list().await;
            publish(state, events, l.clone()).await;
            l
        }
        "services.detail" => match unit_of(req) {
            Ok(u) => detail(&u, req["lines"].as_u64().unwrap_or(8) as usize).await,
            Err(e) => json!({ "error": e }),
        },
        "services.edit" => {
            let file = req["file"].as_str().unwrap_or_default();
            let file = file
                .strip_prefix("~/")
                .map_or(PathBuf::from(file), |r| home().join(r));
            match run::launch(&["xdg-open".into(), file.to_string_lossy().to_string()]).await {
                Ok(()) => json!({ "ok": true }),
                Err(e) => json!({ "error": e }),
            }
        }
        "services.run" | "services.pause" | "services.enable" => {
            let reply = match act(op, req).await {
                Ok(()) => json!({ "ok": true }),
                Err(e) => json!({ "error": e }),
            };
            let (state, events) = (state.clone(), events.clone());
            tokio::spawn(async move {
                tokio::time::sleep(Duration::from_millis(500)).await;
                publish(&state, &events, list().await).await;
            });
            reply
        }
        _ => return None,
    })
}

/// Sends the list to the shell when it changed.
async fn publish(state: &Shared, events: &Events, l: Value) {
    let mut st = state.lock().await;
    if st.services.last == l {
        return;
    }
    st.services.last = l.clone();
    let _ = events.send(json!({ "event": "services", "items": l["items"], "system": l["system"], "problems": l["problems"] }).to_string());
}

/// A notification's Show log (opens the palette on the unit) or Pause.
pub async fn action(key: &str, state: &Shared, events: &Events) {
    let Some((what, unit)) = key
        .strip_prefix("services.")
        .and_then(|k| k.split_once(':'))
    else {
        return;
    };
    if what == "log" {
        let _ = events.send(
            json!({ "event": "ui", "surface": "palette", "mode": "services", "unit": unit })
                .to_string(),
        );
    } else if what == "pause" {
        let item = state.lock().await.services.last["items"]
            .as_array()
            .and_then(|a| a.iter().find(|i| i["unit"] == unit).cloned());
        if let Some(mut item) = item {
            item["enabled"] = true.into();
            let _ = act("services.pause", &item).await;
        }
    }
}

/// Every 30 s: one notification when a unit starts failing, one when it works again.
pub async fn watch(state: Shared, events: Events) {
    let mut tick = tokio::time::interval(POLL);
    let mut first = true;
    loop {
        tick.tick().await;
        let l = list().await;
        publish(&state, &events, l.clone()).await;
        let mut st = state.lock().await;
        let mut notes = Vec::new();
        for item in l["items"].as_array().into_iter().flatten() {
            let unit = item["unit"].as_str().unwrap_or_default().to_string();
            if unit.is_empty() || item["kind"] == "login" {
                continue;
            }
            let now_state = item["state"].as_str().unwrap_or_default();
            let failing = if now_state == "fail" { "failed" } else { "" }.to_string();
            let before = st
                .services
                .seen
                .insert(unit.clone(), failing.clone())
                .unwrap_or_default();
            if first || before == failing {
                continue;
            }
            notes.push((unit, item.clone(), failing.is_empty()));
        }
        first = false;
        for (unit, item, recovered) in notes {
            let name = item["name"].as_str().unwrap_or_default().to_string();
            let mut n = Notification {
                app: "poco".into(),
                icon: "alert".into(),
                summary: if recovered {
                    format!("{name} works again")
                } else {
                    format!("{name} failed")
                },
                urgency: 1,
                time: now(),
                unread: true,
                ..Default::default()
            };
            if !recovered {
                drop(st);
                let d = detail(&unit, 4).await;
                st = state.lock().await;
                n.body = d["log"]
                    .as_array()
                    .and_then(|l| {
                        l.iter()
                            .rev()
                            .find(|e| e["m"].as_str().is_some_and(|m| !m.is_empty()))
                    })
                    .and_then(|e| e["m"].as_str())
                    .unwrap_or("It stopped with an error.")
                    .to_string();
                n.actions = vec![
                    [format!("services.log:{unit}"), "Show log".into()],
                    [format!("services.pause:{unit}"), "Pause".into()],
                ];
            }
            post(&mut st, &events, n);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn script(when: &str) -> Script {
        Script {
            name: "backup-photos".into(),
            run: "~/bin/backup-photos.sh".into(),
            when: when.into(),
            catch_up: true,
            keep_awake: true,
            ac_power: true,
        }
    }

    #[test]
    fn a_daily_script_gets_a_persistent_timer() {
        let (service, trigger) = render(&script("daily 02:00")).unwrap();
        assert!(service.contains(
            "ExecStart=systemd-inhibit --what=sleep --why=backup-photos %h/bin/backup-photos.sh"
        ));
        assert!(service.contains("ConditionACPower=true"));
        let (suffix, timer) = trigger.unwrap();
        assert_eq!(suffix, "timer");
        assert!(timer.contains("OnCalendar=*-*-* 02:00:00\nPersistent=true"));
    }

    #[test]
    fn every_ten_minutes_repeats_from_the_last_run() {
        let (_, trigger) = render(&script("every 10m")).unwrap();
        assert!(trigger.unwrap().1.contains("OnUnitActiveSec=10min"));
        assert!(render(&script("every 10s")).is_err());
    }

    #[test]
    fn a_folder_trigger_watches_the_folder_and_login_needs_no_trigger() {
        let (_, trigger) = render(&script("path:~/Downloads")).unwrap();
        assert!(trigger.unwrap().1.contains("PathChanged=%h/Downloads"));
        let (service, trigger) = render(&script("login")).unwrap();
        assert!(trigger.is_none());
        assert!(service.contains("WantedBy=default.target"));
    }

    #[test]
    fn every_unit_carries_the_mark_that_lets_pocod_remove_it() {
        let (service, trigger) = render(&script("daily 02:00")).unwrap();
        assert!(service.starts_with(MARK));
        assert!(trigger.unwrap().1.starts_with(MARK));
    }

    #[test]
    fn a_script_needs_something_to_run() {
        assert!(parse_script("x", "when = \"login\"").is_err());
        assert_eq!(
            parse_script("x", "run = \"a.sh\"\nwhen = \"login\"")
                .unwrap()
                .name,
            "x"
        );
    }

    #[test]
    fn status_says_restarting_with_the_try() {
        let p: HashMap<String, String> = [
            ("ActiveState", "activating"),
            ("SubState", "auto-restart"),
            ("NRestarts", "2"),
        ]
        .into_iter()
        .map(|(k, v)| (k.into(), v.into()))
        .collect();
        assert_eq!(status(&p, 0), ("restarting, try 3".into(), "restart"));
    }

    #[test]
    fn schedules_read_as_words() {
        assert_eq!(when_words("path:~/Downloads"), "new file in Downloads");
        assert_eq!(when_words("daily 02:00"), "daily 02:00");
    }
}
