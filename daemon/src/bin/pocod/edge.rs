//! When things go wrong (board HEdge): one notification per problem, which updates in place
//! and goes away by itself when the problem does. Every 10 s pocod checks the battery, the
//! network's sign-in page and the free disk; it follows the journal for apps that crash, and
//! hears from the config loader and the shell (a headset dropping) directly.

use crate::{Events, Shared, State, now, publish, run};
use pocod::notifications::Notification;
use serde_json::{Value, json};
use std::{collections::HashMap, path::PathBuf, time::Duration};
use tokio::io::{AsyncBufReadExt, BufReader};

const TICK: Duration = Duration::from_secs(10);
/// Battery levels that notify, the last of which hibernates; the first is `power.warn`.
const BATTERY_LOW: u32 = 5;
const BATTERY_HIBERNATE: u32 = 3;
/// "Saver below 20%" acts at this charge.
const BATTERY_SAVER: u32 = 20;
/// Free space on / that notifies, in bytes, and the level that clears it again.
const DISK_WARN: u64 = 10_000_000_000;
const DISK_LOW: u64 = 4_000_000_000;
const DISK_CLEAR: u64 = 12_000_000_000;
/// The address a captive portal intercepts: plain HTTP, so the portal can redirect it.
const PORTAL_PROBE: &str = "http://neverssl.com/";
/// systemd-coredump's journal message.
const MSG_COREDUMP: &str = "fc2e22bc6ee647b6b90729ab34a250b1";

#[derive(Default)]
pub struct Edge {
    /// Problem → the notification that tells it.
    ids: HashMap<String, u32>,
    battery_tier: u32,
    /// The profile "Saver below 20%" replaced, to put back once the charger is in.
    saver: Option<String>,
    hibernated: bool,
    disk_tier: u64,
    portal: bool,
    /// The last config.toml that loaded, for "Undo the change".
    pub good_config: Option<String>,
    /// Notification id → what its action needs (an argv, a device).
    pub args: HashMap<u32, Value>,
}

fn note(
    icon: &str,
    summary: String,
    body: String,
    actions: &[(&str, &str)],
    urgency: u8,
) -> Notification {
    Notification {
        app: "poco".into(),
        icon: icon.into(),
        summary,
        body,
        actions: actions
            .iter()
            .map(|(k, l)| [k.to_string(), l.to_string()])
            .collect(),
        urgency,
        time: now(),
        unread: true,
        ..Default::default()
    }
}

/// Shows the problem's notification, or updates the one already there.
fn tell(st: &mut State, events: &Events, problem: &str, n: Notification) -> u32 {
    let replaces = st.edge.ids.get(problem).copied().unwrap_or(0);
    let id = st.notifications.add(n.clone(), replaces);
    st.edge.ids.insert(problem.into(), id);
    let _ = events.send(
        json!({ "event": "notification", "n": Notification { id, ..n }, "toast": true })
            .to_string(),
    );
    publish(st, events);
    id
}

/// The problem went away: so does its notification.
fn clear(st: &mut State, events: &Events, problem: &str) {
    if let Some(id) = st.edge.ids.remove(problem) {
        st.notifications.remove(id);
        st.edge.args.remove(&id);
        let _ = events.send(json!({ "event": "closed", "n": id }).to_string());
        publish(st, events);
    }
}

/// The tier a battery level is in, or 0 above the first, which is `warn`.
pub fn battery_tier(charge: u32, warn: u32) -> u32 {
    [BATTERY_HIBERNATE, BATTERY_LOW, warn]
        .into_iter()
        .find(|t| charge <= *t)
        .unwrap_or(0)
}

/// The tier a free space is in, or 0 above the first.
pub fn disk_tier(free: u64) -> u64 {
    [DISK_LOW, DISK_WARN]
        .into_iter()
        .find(|t| free <= *t)
        .unwrap_or(0)
}

/// `TOML parse error at line 42, column 1` → 42.
pub fn error_line(problem: &str) -> Option<u32> {
    let rest = &problem[problem.find("line ")? + 5..];
    rest.split(|c: char| !c.is_ascii_digit())
        .next()?
        .parse()
        .ok()
}

fn gb(bytes: u64) -> String {
    format!("{:.0} GB", bytes as f64 / 1e9)
}

fn trash() -> PathBuf {
    std::env::var_os("XDG_DATA_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".local/share")
        })
        .join("Trash")
}

fn size_of(path: &std::path::Path) -> u64 {
    let Ok(meta) = std::fs::symlink_metadata(path) else {
        return 0;
    };
    if !meta.is_dir() {
        return meta.len();
    }
    std::fs::read_dir(path)
        .into_iter()
        .flatten()
        .flatten()
        .map(|e| size_of(&e.path()))
        .sum()
}

fn free_on_root() -> Option<u64> {
    let mut s: libc::statvfs = unsafe { std::mem::zeroed() };
    (unsafe { libc::statvfs(c"/".as_ptr(), &mut s) } == 0).then(|| s.f_bavail * s.f_frsize)
}

async fn logind(st: &State, method: &str) -> Result<(), String> {
    let bus = st.system.clone().ok_or("no system bus")?;
    let proxy = zbus::Proxy::new(
        &bus,
        "org.freedesktop.login1",
        "/org/freedesktop/login1",
        "org.freedesktop.login1.Manager",
    )
    .await
    .map_err(|e| e.to_string())?;
    proxy
        .call::<_, _, ()>(method, &(false,))
        .await
        .map_err(|e| e.to_string())
}

async fn can_hibernate(st: &State) -> bool {
    let Some(bus) = st.system.clone() else {
        return false;
    };
    let Ok(proxy) = zbus::Proxy::new(
        &bus,
        "org.freedesktop.login1",
        "/org/freedesktop/login1",
        "org.freedesktop.login1.Manager",
    )
    .await
    else {
        return false;
    };
    proxy
        .call::<_, _, String>("CanHibernate", &())
        .await
        .is_ok_and(|a| a == "yes")
}

/// NetworkManager's connectivity (2 is a sign-in page) and the active connection's name.
/// The name of the connection in use (a Wi-Fi network's is its SSID, unless renamed).
pub async fn connection(st: &State) -> Option<String> {
    connectivity(st).await.map(|(_, name)| name)
}

async fn connectivity(st: &State) -> Option<(u32, String)> {
    let bus = st.system.clone()?;
    let nm = zbus::Proxy::new(
        &bus,
        "org.freedesktop.NetworkManager",
        "/org/freedesktop/NetworkManager",
        "org.freedesktop.NetworkManager",
    )
    .await
    .ok()?;
    let state: u32 = nm.get_property("Connectivity").await.ok()?;
    let primary: zbus::zvariant::OwnedObjectPath =
        nm.get_property("PrimaryConnection").await.ok()?;
    let name = match zbus::Proxy::new(
        &bus,
        "org.freedesktop.NetworkManager",
        primary,
        "org.freedesktop.NetworkManager.Connection.Active",
    )
    .await
    {
        Ok(active) => active
            .get_property::<String>("Id")
            .await
            .unwrap_or_default(),
        Err(_) => String::new(),
    };
    Some((state, name))
}

pub async fn watch(state: Shared, events: Events) {
    tokio::spawn(crashes(state.clone(), events.clone()));
    let mut tick = tokio::time::interval(TICK);
    loop {
        tick.tick().await;
        battery(&state, &events).await;
        portal(&state, &events).await;
        disk(&state, &events).await;
        crate::run::expire(&mut *state.lock().await);
    }
}

/// `power.saver_below`: Power saver while on battery at 20% or less, and the profile it
/// replaced once the charger is in.
async fn saver(st: &mut State, events: &Events, charge: Option<u32>, plugged: bool) {
    let Some(bus) = st.system.clone() else { return };
    if plugged {
        if let Some(profile) = st.edge.saver.take() {
            let _ = crate::system::power_profile(&bus, &profile).await;
            clear(st, events, "saver");
        }
        return;
    }
    if st.config["power"]["saver_below"] != true
        || st.edge.saver.is_some()
        || !charge.is_some_and(|c| c <= BATTERY_SAVER)
    {
        return;
    }
    let Ok(active) = crate::system::active_profile(&bus).await else {
        return;
    };
    if active == "power-saver" {
        return;
    }
    if let Err(e) = crate::system::power_profile(&bus, "power-saver").await {
        return eprintln!("pocod: power saver: {e}");
    }
    st.edge.saver = Some(active);
    let n = note(
        "battery",
        format!("Battery at {BATTERY_SAVER}%"),
        "Power saver is on until you plug in".into(),
        &[],
        1,
    );
    tell(st, events, "saver", n);
}

async fn battery(state: &Shared, events: &Events) {
    // Only for the session pocod serves: the headless checks share this laptop's battery,
    // backlight and logind, and must never dim or hibernate it.
    if std::env::var_os("NIRI_SOCKET").is_none() {
        return;
    }
    let (charge, plugged) = crate::system::power();
    let mut st = state.lock().await;
    saver(&mut st, events, charge, plugged).await;
    let warn = st.config["power"]["warn"].as_u64().unwrap_or(10) as u32;
    let tier = match charge {
        Some(c) if !plugged => battery_tier(c, warn),
        _ => 0,
    };
    if tier == 0 {
        st.edge.battery_tier = 0;
        st.edge.hibernated = false;
        clear(&mut st, events, "battery");
        return;
    }
    if tier == st.edge.battery_tier || (st.edge.battery_tier != 0 && tier > st.edge.battery_tier) {
        return;
    }
    let first = st.edge.battery_tier == 0;
    st.edge.battery_tier = tier;
    let c = charge.unwrap_or(0);
    if tier == BATTERY_HIBERNATE {
        if st.edge.hibernated {
            return;
        }
        st.edge.hibernated = true;
        // Hibernating keeps every window as it was; without it, suspend still saves the session.
        let method = if can_hibernate(&st).await {
            "Hibernate"
        } else {
            "Suspend"
        };
        let n = note(
            "battery",
            format!("Battery at {c}%"),
            format!(
                "poco is saving everything and going to sleep ({}).",
                method.to_lowercase()
            ),
            &[],
            2,
        );
        tell(&mut st, events, "battery", n);
        if let Err(e) = logind(&st, method).await {
            eprintln!("pocod: {method}: {e}");
        }
        return;
    }
    // A step dimmer, once, as the battery reaches the first floor.
    if first {
        drop(st);
        let _ =
            crate::controls::handle("brightness.step", &json!({ "by": -10 }), state, events).await;
        st = state.lock().await;
    }
    let n = note(
        "battery",
        if tier == BATTERY_LOW {
            format!("Battery at {c}%: plug in now")
        } else {
            format!("Battery at {c}%: plug in soon")
        },
        format!("At {BATTERY_HIBERNATE}% poco saves everything and goes to sleep."),
        &[("edge.saver", "Battery saver"), ("edge.dismiss", "Dismiss")],
        if tier == BATTERY_LOW { 2 } else { 1 },
    );
    tell(&mut st, events, "battery", n);
}

async fn portal(state: &Shared, events: &Events) {
    let mut st = state.lock().await;
    let Some((connectivity, name)) = connectivity(&st).await else {
        return;
    };
    let portal = connectivity == 2;
    if portal == st.edge.portal {
        return;
    }
    st.edge.portal = portal;
    if !portal {
        clear(&mut st, events, "portal");
        return;
    }
    let network = if name.is_empty() {
        "This network".to_string()
    } else {
        name
    };
    let n = note(
        "wifi",
        format!("{network} wants you to sign in"),
        "Connected, but the internet is blocked until you accept its page.".into(),
        &[
            ("edge.portal", "Open sign-in page"),
            ("edge.dismiss", "Later"),
        ],
        1,
    );
    tell(&mut st, events, "portal", n);
}

async fn disk(state: &Shared, events: &Events) {
    let Some(free) = free_on_root() else { return };
    let mut st = state.lock().await;
    if free > DISK_CLEAR {
        st.edge.disk_tier = 0;
        clear(&mut st, events, "disk");
        return;
    }
    let tier = disk_tier(free);
    if tier == 0 || (st.edge.disk_tier != 0 && tier >= st.edge.disk_tier) {
        return;
    }
    st.edge.disk_tier = tier;
    let in_trash = size_of(&trash().join("files"));
    let mut actions = vec![("edge.big", "See what's big".to_string())];
    if in_trash > 0 {
        actions.push((
            "edge.trash",
            format!("Empty trash ({:.1} GB)", in_trash as f64 / 1e9),
        ));
    }
    let actions: Vec<(&str, &str)> = actions.iter().map(|(k, l)| (*k, l.as_str())).collect();
    let n = note(
        "drive",
        format!("Only {} left on this computer", gb(free)),
        "Updates and downloads may fail below 2 GB.".into(),
        &actions,
        if tier == DISK_LOW { 2 } else { 1 },
    );
    tell(&mut st, events, "disk", n);
}

/// After every load of config.toml: a broken file gets one notification, a good one clears it.
pub fn config(st: &mut State, events: &Events, text: Option<&str>) {
    let Some(problem) = st.problems.first().cloned() else {
        if let Some(text) = text {
            st.edge.good_config = Some(text.to_string());
        }
        clear(st, events, "config");
        return;
    };
    let line = error_line(&problem);
    let summary = match line {
        Some(l) => format!("config.toml has an error on line {l}"),
        None => "config.toml has an error".to_string(),
    };
    let reason = problem
        .lines()
        .last()
        .unwrap_or(&problem)
        .trim()
        .to_string();
    let open = match line {
        Some(l) => format!("Open at line {l}"),
        None => "Open config.toml".into(),
    };
    let mut actions = vec![("edge.config", open.as_str())];
    if st.edge.good_config.is_some() {
        actions.push(("edge.config-undo", "Undo the change"));
    }
    let n = note(
        "code",
        summary,
        format!("{reason}. poco is still using the last version that worked."),
        &actions,
        1,
    );
    let id = tell(st, events, "config", n);
    st.edge.args.insert(id, json!({ "line": line }));
}

/// The shell saw a headset go while something played, and paused it.
pub fn headset(st: &mut State, events: &Events, req: &Value) {
    let name = req["name"].as_str().unwrap_or("Headphones");
    let title = req["title"].as_str().unwrap_or_default();
    let body = if title.is_empty() {
        "Playback stopped instead of moving to the speakers.".to_string()
    } else {
        format!("{title} stopped instead of playing out of the speakers.")
    };
    let n = note(
        "headphones",
        format!("{name} disconnected"),
        body,
        &[
            ("edge.play", "Play on speakers"),
            ("edge.reconnect", "Reconnect"),
        ],
        1,
    );
    let id = tell(st, events, "headset", n);
    st.edge.args.insert(id, json!({ "device": req["device"] }));
}

/// A notification's action.
pub async fn action(key: &str, id: u32, state: &Shared, events: &Events) {
    let args = state
        .lock()
        .await
        .edge
        .args
        .get(&id)
        .cloned()
        .unwrap_or(Value::Null);
    let launch = |argv: Vec<String>| async move {
        if let Err(e) = run::launch(&argv).await {
            eprintln!("pocod: {e}");
        }
    };
    match key {
        "edge.saver" => {
            let _ = crate::controls::handle(
                "power.set",
                &json!({ "profile": "power-saver" }),
                state,
                events,
            )
            .await;
        }
        "edge.portal" => launch(vec!["xdg-open".into(), PORTAL_PROBE.into()]).await,
        "edge.big" => {
            launch(vec![
                "xdg-open".into(),
                std::env::var("HOME").unwrap_or_default(),
            ])
            .await
        }
        "edge.trash" => {
            for dir in ["files", "info"] {
                let _ = std::fs::remove_dir_all(trash().join(dir));
                let _ = std::fs::create_dir_all(trash().join(dir));
            }
        }
        "edge.config" => {
            let path = state.lock().await.config_path.to_string_lossy().to_string();
            let editor = std::env::var("VISUAL")
                .or_else(|_| std::env::var("EDITOR"))
                .ok();
            match (editor, args["line"].as_u64()) {
                (Some(editor), Some(line)) => {
                    launch(vec![
                        "xdg-terminal-exec".into(),
                        editor,
                        format!("+{line}"),
                        path,
                    ])
                    .await
                }
                _ => launch(vec!["xdg-open".into(), path]).await,
            }
        }
        "edge.config-undo" => {
            let st = state.lock().await;
            if let Some(text) = &st.edge.good_config
                && let Err(e) = std::fs::write(&st.config_path, text)
            {
                eprintln!("pocod: {}: {e}", st.config_path.display());
            }
        }
        "edge.play" => {
            let _ = events
                .send(json!({ "event": "ui", "surface": "media", "do": "toggle" }).to_string());
        }
        "edge.reconnect" => {
            let device = args["device"].as_str().unwrap_or_default();
            let _ = crate::controls::handle(
                "bt.connect",
                &json!({ "device": device, "on": true }),
                state,
                events,
            )
            .await;
        }
        "edge.reopen" => {
            launch(
                args["argv"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|a| a.as_str().map(String::from))
                    .collect(),
            )
            .await
        }
        "edge.crashlog" => {
            let pid = args["pid"].as_str().unwrap_or_default().to_string();
            launch(vec![
                "xdg-terminal-exec".into(),
                "coredumpctl".into(),
                "info".into(),
                pid,
            ])
            .await;
        }
        _ => {}
    }
    state.lock().await.edge.args.remove(&id);
}

/// Follows the journal for systemd-coredump's message about one of this user's programs.
async fn crashes(state: Shared, events: Events) {
    let me = unsafe { libc::getuid() }.to_string();
    let Ok(mut child) = tokio::process::Command::new("journalctl")
        .args([
            "-f",
            "-n",
            "0",
            "-o",
            "json",
            &format!("MESSAGE_ID={MSG_COREDUMP}"),
        ])
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::null())
        .kill_on_drop(true)
        .spawn()
    else {
        return;
    };
    let Some(out) = child.stdout.take() else {
        return;
    };
    let mut lines = BufReader::new(out).lines();
    while let Ok(Some(line)) = lines.next_line().await {
        let Ok(e) = serde_json::from_str::<Value>(&line) else {
            continue;
        };
        if e["COREDUMP_UID"].as_str() != Some(me.as_str()) {
            continue;
        }
        let comm = crate::activity::clean(e["COREDUMP_COMM"].as_str().unwrap_or("An app"));
        let argv: Vec<String> = e["COREDUMP_CMDLINE"]
            .as_str()
            .unwrap_or_default()
            .split(' ')
            .filter(|w| !w.is_empty())
            .map(String::from)
            .collect();
        let mut st = state.lock().await;
        let mut actions = vec![("edge.crashlog", "Details")];
        if !argv.is_empty() {
            actions.insert(0, ("edge.reopen", "Reopen"));
        }
        let n = note(
            "alert",
            format!("{comm} quit unexpectedly"),
            "systemd kept its crash log and the last lines it printed.".into(),
            &actions,
            1,
        );
        let id = tell(&mut st, &events, &format!("crash:{comm}"), n);
        st.edge
            .args
            .insert(id, json!({ "argv": argv, "pid": e["COREDUMP_PID"] }));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn battery_tiers_step_down_to_hibernate() {
        assert_eq!(battery_tier(40, 10), 0);
        assert_eq!(battery_tier(10, 10), 10);
        assert_eq!(battery_tier(5, 10), BATTERY_LOW);
        assert_eq!(battery_tier(2, 10), BATTERY_HIBERNATE);
    }

    #[test]
    fn first_warning_follows_the_setting() {
        assert_eq!(battery_tier(15, 10), 0);
        assert_eq!(battery_tier(15, 15), 15);
        assert_eq!(battery_tier(20, 20), 20);
        assert_eq!(battery_tier(8, 15), 15);
    }

    #[test]
    fn disk_tiers_warn_at_ten_then_four_gigabytes() {
        assert_eq!(disk_tier(20_000_000_000), 0);
        assert_eq!(disk_tier(9_000_000_000), DISK_WARN);
        assert_eq!(disk_tier(3_000_000_000), DISK_LOW);
    }

    #[test]
    fn a_toml_error_names_its_line() {
        assert_eq!(
            error_line("TOML parse error at line 42, column 1\n  |\n42 | gap_inner = 4"),
            Some(42)
        );
        assert_eq!(error_line("appearance.skin: expected calm or glass"), None);
    }
}
