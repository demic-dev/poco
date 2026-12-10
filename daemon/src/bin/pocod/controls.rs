//! The control center's ops, Espresso and night light (board HControl).

use crate::{Events, Shared, State, agent, now, post, sound, system};
use pocod::notifications::Notification;
use serde_json::{Value, json};
use std::collections::{BTreeSet, HashSet};
use std::path::Path;
use std::process::Stdio;
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, BufReader};
use tokio::process::{Child, ChildStderr, Command};
use zbus::zvariant::OwnedFd;

/// One wpctl at a time, so a slider's values land in the order they were sent.
static AUDIO: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

/// Battery floor and heat limit for Espresso, from the board.
const LOW_BATTERY_PERCENT: u32 = 15;
const HOT_CELSIUS: u32 = 85;
/// A headset warns once at this charge (board HHeadphones).
const HEADSET_LOW_PERCENT: u8 = 10;

#[derive(Default)]
pub struct Controls {
    /// 0 off, 1 Espresso, 2 Double espresso.
    espresso: u8,
    /// "forever", "1h", "3h" or "plugged".
    until: String,
    /// The mode space turns back on.
    last: u8,
    ends: Option<u64>,
    inhibitor: Option<OwnedFd>,
    warned: bool,
    /// Night light as the user set it; a preview runs wlsunset without turning it on.
    nightlight: bool,
    wlsunset: Option<Child>,
    /// The warmth and tint shown while a Settings slider moves, until `PREVIEW` after the last move.
    preview: Option<(u32, Option<f64>)>,
    preview_serial: u64,
    /// The arguments wlsunset runs with, to restart it when the settings change them.
    nightlight_args: Vec<String>,
    /// Counts the wlsunsets started, so a reader of an old one's stderr knows it is stale.
    nightlight_serial: u64,
    /// The temperature wlsunset last set, in kelvin.
    kelvin: Option<u32>,
    /// The outputs wlsunset can't reach (no gamma table), which the shell tints instead. Kept
    /// while night light is off, so Settings knows to offer the tint's strength.
    tint: BTreeSet<String>,
    plugged: Option<bool>,
    screen: Option<u32>,
    keyboard: Option<u32>,
    /// The screen's level before it dimmed, and the level it dimmed to.
    dimmed: Option<(u32, u32)>,
    /// The charge limit last written, and why it couldn't be: "" when it went through,
    /// "none" when this battery has no limit.
    limit: Option<bool>,
    limit_problem: String,
    /// Headsets already warned about, until they charge above the floor again.
    headsets_warned: HashSet<String>,
    /// The programs holding a camera open.
    camera: Vec<String>,
    /// Where `bt.answer` sends the reply to the pairing agent's open question.
    pub bt_answer: Option<tokio::sync::oneshot::Sender<bool>>,
}

pub fn event(st: &State) -> Value {
    let c = &st.controls;
    json!({
        "event": "controls",
        "espresso": { "mode": c.espresso, "until": if c.until.is_empty() { "forever" } else { &c.until }, "last": c.last.max(1) },
        "nightlight": c.nightlight,
        "kelvin": c.kelvin,
        "preview": c.preview.map(|(kelvin, tint)| json!({ "kelvin": kelvin, "tint": tint })),
        "tint": c.tint,
        "screen": c.screen,
        "keyboard": c.keyboard,
        "camera": c.camera,
        "limit": c.limit_problem,
    })
}

fn system_bus(st: &State) -> Result<zbus::Connection, String> {
    st.system.clone().ok_or_else(|| "no system bus".into())
}

async fn set_espresso(st: &mut State, mode: u8, until: &str) -> Result<(), String> {
    let ends = match until {
        "1h" => Some(now() + 3600),
        "3h" => Some(now() + 3 * 3600),
        _ => None,
    };
    turn_espresso(st, mode, until, ends).await
}

/// Espresso in `mode` until `ends`, saved so that a restart of pocod (an update, `dev`)
/// keeps it on: the inhibitor goes with the process that held it.
async fn turn_espresso(
    st: &mut State,
    mode: u8,
    until: &str,
    ends: Option<u64>,
) -> Result<(), String> {
    let c = &mut st.controls;
    c.inhibitor = None;
    c.espresso = 0;
    let done = match (mode, st.system.clone()) {
        (0, _) => Ok(()),
        (_, None) => Err("no system bus".to_string()),
        (_, Some(bus)) => system::inhibit(&bus, mode == 2).await.map(|fd| {
            let c = &mut st.controls;
            c.inhibitor = Some(fd);
            c.espresso = mode;
            c.last = mode;
            c.until = until.to_string();
            c.ends = ends;
            c.warned = false;
        }),
    };
    let c = &st.controls;
    let saved = json!({ "mode": c.espresso, "until": c.until, "ends": c.ends }).to_string();
    if let Err(e) = std::fs::write(&st.espresso_path, saved) {
        eprintln!("pocod: {}: {e}", st.espresso_path.display());
    }
    done
}

/// The Espresso to turn back on from what `turn_espresso` saved: none when it was off or
/// its time ran out while pocod was down.
fn saved_espresso(text: &str, now: u64) -> Option<(u8, String, Option<u64>)> {
    let saved: Value = serde_json::from_str(text).ok()?;
    let mode = saved["mode"].as_u64().filter(|m| (1..=2).contains(m))? as u8;
    let ends = saved["ends"].as_u64();
    if ends.is_some_and(|end| now >= end) {
        return None;
    }
    let until = saved["until"].as_str().unwrap_or("forever").to_string();
    Some((mode, until, ends))
}

/// Turns Espresso back on as pocod starts, as it was when pocod stopped.
pub async fn restore_espresso(st: &mut State) {
    let text = std::fs::read_to_string(&st.espresso_path).unwrap_or_default();
    if let Some((mode, until, ends)) = saved_espresso(&text, now())
        && let Err(e) = turn_espresso(st, mode, &until, ends).await
    {
        eprintln!("pocod: Espresso: {e}");
    }
}

fn backlight(st: &mut State, events: &Events, subsystem: &str, level: u32, osd: bool) {
    if subsystem == "backlight" {
        st.controls.screen = Some(level);
    } else {
        st.controls.keyboard = Some(level);
    }
    if osd {
        let icon = if subsystem == "backlight" {
            "sun"
        } else {
            "keyboard"
        };
        let _ = events.send(json!({ "event": "osd", "icon": icon, "level": level }).to_string());
    }
    let _ = events.send(event(st).to_string());
}

/// Handles a control op, or returns None when `op` isn't one.
pub async fn handle(op: &str, req: &Value, state: &Shared, events: &Events) -> Option<Value> {
    if matches!(
        op,
        "volume.set" | "volume.step" | "volume.mute" | "audio.default"
    ) {
        let _audio = AUDIO.lock().await;
        let node = if req["input"] == true {
            "@DEFAULT_AUDIO_SOURCE@"
        } else {
            "@DEFAULT_AUDIO_SINK@"
        };
        // "Allow above 100%" lifts the sink's ceiling to 150%; the microphone keeps 100%.
        let limit = if req["input"] != true && state.lock().await.config["sound"]["over"] == true {
            1.5
        } else {
            1.0
        };
        let done = match op {
            "volume.set" => {
                let value = req["value"].as_f64().unwrap_or(0.0).clamp(0.0, limit);
                system::wpctl(&["set-volume", node, &format!("{value:.2}")]).await
            }
            "volume.step" => {
                let by = req["by"].as_i64().unwrap_or(5);
                let step = format!("{}%{}", by.abs(), if by < 0 { "-" } else { "+" });
                if req["input"] != true {
                    sound::play(&*state.lock().await, "audio-volume-change");
                }
                system::wpctl(&["set-volume", "-l", &format!("{limit:.1}"), node, &step]).await
            }
            // wpctl's toggle flips the mute the node reports, and a second toggle sent before
            // the node reports the first sets the same state again. The shell sends `on`.
            "volume.mute" => {
                let to = match req["on"].as_bool() {
                    Some(true) => "1",
                    Some(false) => "0",
                    None => "toggle",
                };
                system::wpctl(&["set-mute", node, to]).await
            }
            _ => {
                system::wpctl(&[
                    "set-default",
                    &req["node"].as_u64().unwrap_or_default().to_string(),
                ])
                .await
            }
        };
        // The mic's keys show the OSD from here: apps change the mic's level on their own (a
        // browser's gain control during a call), so the shell doesn't follow it as it does the
        // sink's. A mute without `on` is the key's toggle; the shell always sends `on`.
        if req["input"] == true
            && done.is_ok()
            && (op == "volume.step" || op == "volume.mute" && req["on"].is_null())
            && let Ok(out) = system::wpctl(&["get-volume", node]).await
            && let Some((level, muted)) = system::volume_level(&out)
        {
            let icon = if muted { "micoff" } else { "mic" };
            let _ = events.send(
                json!({ "event": "osd", "icon": icon, "level": level, "muted": muted }).to_string(),
            );
        }
        return Some(match done {
            Ok(_) => json!({ "ok": true }),
            Err(e) => json!({ "error": e }),
        });
    }
    let str_arg = |k: &str| req[k].as_str().unwrap_or_default().to_string();
    let on = req["on"].as_bool().unwrap_or(true);
    let mut st = state.lock().await;
    let result: Result<Value, String> = match op {
        "wifi.enable" => match system_bus(&st) {
            Ok(bus) => system::wifi_enable(&bus, on)
                .await
                .map(|()| json!({ "ok": true })),
            Err(e) => Err(e),
        },
        "bt.answer" => {
            if let Some(answer) = st.controls.bt_answer.take() {
                let _ = answer.send(req["accept"] == true);
            }
            Ok(json!({ "ok": true }))
        }
        "wifi.scan" | "wifi.saved" | "wifi.details" | "wifi.set" | "wifi.autojoin"
        | "wifi.connect" | "wifi.forget" | "bt.power" | "bt.connect" | "bt.forget"
        | "bt.discover" | "bt.discoverable" | "bt.pair" | "power.set" => {
            let bus = match system_bus(&st) {
                Ok(bus) => bus,
                Err(e) => return Some(json!({ "error": e })),
            };
            // These can take seconds; others may use the state meanwhile.
            drop(st);
            let done = match op {
                "wifi.saved" => {
                    return Some(match system::wifi_saved(&bus).await {
                        Ok(items) => json!({ "items": items }),
                        Err(e) => json!({ "error": e }),
                    });
                }
                "wifi.details" => {
                    return Some(match system::wifi_details(&bus, &str_arg("ssid")).await {
                        Ok(details) => details,
                        Err(e) => json!({ "error": e }),
                    });
                }
                "wifi.set" => {
                    let empty = serde_json::Map::new();
                    let set = req["set"].as_object().unwrap_or(&empty);
                    system::wifi_set(&bus, &str_arg("ssid"), set).await
                }
                "wifi.scan" => system::wifi_scan(&bus).await,
                "wifi.autojoin" => system::wifi_autojoin(&bus, &str_arg("ssid"), on).await,
                "wifi.connect" => {
                    let join = system::Join {
                        psk: req["psk"].as_str(),
                        hidden: req["hidden"] == true,
                        security: req["security"].as_str().unwrap_or_default(),
                        eap: req.get("eap").filter(|e| e.is_object()),
                    };
                    system::wifi_connect(&bus, &str_arg("ssid"), &join).await
                }
                "wifi.forget" => system::wifi_forget(&bus, &str_arg("ssid")).await,
                "bt.power" => system::bt_power(&bus, &str_arg("adapter"), on).await,
                "bt.connect" => system::bt_connect(&bus, &str_arg("device"), on).await,
                "bt.forget" => system::bt_forget(&bus, &str_arg("device")).await,
                "bt.discover" => system::bt_discover(&bus, &str_arg("adapter")).await,
                "bt.discoverable" => system::bt_discoverable(&bus, &str_arg("adapter"), on).await,
                "bt.pair" => {
                    let done = system::bt_pair(&bus, &str_arg("device")).await;
                    agent::done(events);
                    done
                }
                _ => system::power_profile(&bus, &str_arg("profile")).await,
            };
            return Some(match done {
                Ok(()) => json!({ "ok": true }),
                Err(e) => json!({ "error": e }),
            });
        }
        "brightness.set" | "brightness.step" | "kbd.set" | "kbd.step" => {
            let subsystem = if op.starts_with("kbd") {
                "leds"
            } else {
                "backlight"
            };
            match (system::backlight(subsystem), system_bus(&st)) {
                (Some(device), Ok(bus)) => {
                    let current = system::backlight_level(&device).unwrap_or(0);
                    let target = match req["by"].as_i64() {
                        Some(by) if op.ends_with("step") => {
                            (i64::from(current) + by).clamp(0, 100) as u32
                        }
                        _ => req["value"].as_u64().unwrap_or(u64::from(current)).min(100) as u32,
                    };
                    match system::set_backlight(&bus, subsystem, &device, target).await {
                        Ok(level) => {
                            backlight(&mut st, events, subsystem, level, op.ends_with("step"));
                            Ok(json!({ "level": level }))
                        }
                        Err(e) => Err(e),
                    }
                }
                (None, _) => Err(format!("no {subsystem} device")),
                (_, Err(e)) => Err(e),
            }
        }
        // The idle monitor in the shell: the screen dims when the machine idles and comes
        // back when you do.
        "brightness.dim" if system::in_session() => {
            let Some(device) = system::backlight("backlight") else {
                return Some(json!({ "ok": true }));
            };
            let current = system::backlight_level(&device).unwrap_or(0);
            let target = if req["on"].as_bool() == Some(true) {
                if st.controls.dimmed.is_some() || current == 0 {
                    return Some(json!({ "ok": true }));
                }
                let to = dim_level(current);
                st.controls.dimmed = Some((current, to));
                Some(to)
            } else {
                undim_level(st.controls.dimmed.take(), current)
            };
            match (target, system_bus(&st)) {
                (Some(level), Ok(bus)) => system::set_backlight(&bus, "backlight", &device, level)
                    .await
                    .map(|level| {
                        backlight(&mut st, events, "backlight", level, false);
                        json!({ "ok": true })
                    }),
                (_, Err(e)) => Err(e),
                (None, _) => Ok(json!({ "ok": true })),
            }
        }
        "brightness.dim" => Ok(json!({ "ok": true })),
        "nightlight.set" | "nightlight.toggle" => {
            let was = st.controls.nightlight;
            st.controls.nightlight = if op == "nightlight.toggle" { !was } else { on };
            if let Err(e) = run_nightlight(&mut st, state, events) {
                st.controls.nightlight = was;
                return Some(json!({ "error": format!("wlsunset: {e}") }));
            }
            let _ = events.send(event(&st).to_string());
            Ok(json!({ "ok": true }))
        }
        "nightlight.preview" => {
            let warmth = req["warmth"]
                .as_u64()
                .or_else(|| st.config["nightlight"]["warmth"].as_u64())
                .unwrap_or(4000)
                .clamp(1000, 6500) as u32;
            st.controls.preview = Some((warmth, req["tint"].as_f64()));
            st.controls.preview_serial += 1;
            let serial = st.controls.preview_serial;
            if let Err(e) = run_nightlight(&mut st, state, events) {
                st.controls.preview = None;
                return Some(json!({ "error": format!("wlsunset: {e}") }));
            }
            // The tint follows at once; wlsunset says the same a moment later.
            st.controls.kelvin = Some(warmth);
            let _ = events.send(event(&st).to_string());
            let (state, events) = (state.clone(), events.clone());
            tokio::spawn(async move {
                tokio::time::sleep(PREVIEW).await;
                let mut st = state.lock().await;
                if st.controls.preview_serial != serial {
                    return;
                }
                st.controls.preview = None;
                if let Err(e) = run_nightlight(&mut st, &state, &events) {
                    eprintln!("pocod: wlsunset: {e}");
                }
                let _ = events.send(event(&st).to_string());
            });
            Ok(json!({ "ok": true }))
        }
        "espresso.set" | "espresso.toggle" => {
            let (mode, until) = if op == "espresso.toggle" {
                (
                    if st.controls.espresso > 0 {
                        0
                    } else {
                        st.controls.last.max(1)
                    },
                    st.controls.until.clone(),
                )
            } else {
                (
                    req["mode"].as_u64().unwrap_or(0).min(2) as u8,
                    req["until"]
                        .as_str()
                        .map(String::from)
                        .unwrap_or_else(|| st.controls.until.clone()),
                )
            };
            let until = if until.is_empty() {
                "forever".to_string()
            } else {
                until
            };
            match set_espresso(&mut st, mode, &until).await {
                Ok(()) => {
                    let _ = events.send(event(&st).to_string());
                    Ok(json!({ "ok": true }))
                }
                Err(e) => Err(e),
            }
        }
        _ => return None,
    };
    Some(result.unwrap_or_else(|e| json!({ "error": e })))
}

/// How long a preview stays after the slider's last move.
const PREVIEW: Duration = Duration::from_secs(3);

fn spawn_nightlight(
    args: &[String],
    state: &Shared,
    events: &Events,
    serial: u64,
) -> std::io::Result<Child> {
    let mut child = Command::new("wlsunset")
        .args(args)
        .stderr(Stdio::piped())
        .kill_on_drop(true)
        .spawn()?;
    if let Some(stderr) = child.stderr.take() {
        tokio::spawn(follow_nightlight(
            stderr,
            state.clone(),
            events.clone(),
            serial,
        ));
    }
    Ok(child)
}

enum Said {
    Kelvin(u32),
    NoGamma(String),
    Gone(String),
}

/// What a line of wlsunset's stderr means for the tint: "setting temperature to 4000 K",
/// "gamma control of output eDP-1 (56) failed", "registry: removing output eDP-1 (56)".
fn said(line: &str) -> Option<Said> {
    let output = |rest: &str| rest.rsplit_once(" (").map(|(name, _)| name.to_string());
    if let Some(k) = line.strip_prefix("setting temperature to ") {
        return k.strip_suffix(" K")?.parse().ok().map(Said::Kelvin);
    }
    if let Some(rest) = line.strip_prefix("gamma control of output ") {
        return output(rest.strip_suffix(" failed")?).map(Said::NoGamma);
    }
    output(line.strip_prefix("registry: removing output ")?).map(Said::Gone)
}

/// Follows wlsunset's stderr for the temperature it sets and the outputs it can't reach, until
/// it exits or a newer wlsunset (or off) replaces it.
async fn follow_nightlight(stderr: ChildStderr, state: Shared, events: Events, serial: u64) {
    let mut lines = BufReader::new(stderr).lines();
    let mut last = String::new();
    while let Ok(Some(line)) = lines.next_line().await {
        let mut st = state.lock().await;
        if st.controls.nightlight_serial != serial {
            return;
        }
        let c = &mut st.controls;
        let changed = match said(&line) {
            Some(Said::Kelvin(k)) => c.kelvin.replace(k) != Some(k),
            Some(Said::NoGamma(name)) => c.tint.insert(name),
            Some(Said::Gone(name)) => c.tint.remove(&name),
            None => false,
        };
        if changed {
            let _ = events.send(event(&st).to_string());
        }
        last = line;
    }
    let mut st = state.lock().await;
    if st.controls.nightlight_serial != serial {
        return;
    }
    eprintln!("pocod: wlsunset: {last}");
    st.controls.nightlight = false;
    st.controls.preview = None;
    st.controls.wlsunset = None;
    st.controls.nightlight_args.clear();
    st.controls.kelvin = None;
    let _ = events.send(event(&st).to_string());
}

/// wlsunset's arguments for `[nightlight]`: "sun" follows the sun at the time zone's
/// coordinates, and the hours from/to are used when the zone has none, or for "custom".
fn nightlight_args(config: &Value, coordinates: Option<(f64, f64)>) -> Vec<String> {
    let c = &config["nightlight"];
    let text = |key: &str| c[key].as_str().unwrap_or_default().to_string();
    let warmth = c["warmth"].as_u64().unwrap_or(4000);
    // wlsunset refuses a day temperature that isn't above the night's; one kelvin above holds
    // the night's all day.
    let day = if c["schedule"] == "always" {
        warmth + 1
    } else {
        6500.max(warmth + 1)
    };
    let mut args = vec![
        "-t".to_string(),
        warmth.to_string(),
        "-T".into(),
        day.to_string(),
    ];
    match coordinates.filter(|_| c["schedule"] == "sun") {
        Some((lat, lon)) => {
            args.extend(["-l".into(), lat.to_string(), "-L".into(), lon.to_string()])
        }
        None => args.extend(["-S".into(), text("to"), "-s".into(), text("from")]),
    }
    args
}

/// The screen's level while dimmed: 30% of what it was, and never off.
fn dim_level(percent: u32) -> u32 {
    (percent * 30 / 100).max(1).min(percent)
}

/// The level to put back after dimming, unless the screen was changed meanwhile.
fn undim_level(dimmed: Option<(u32, u32)>, now: u32) -> Option<u32> {
    dimmed.filter(|&(_, to)| to == now).map(|(from, _)| from)
}

/// Writes the charge limit the config asks for, when it changed.
fn apply_charge_limit(st: &mut State, events: &Events) {
    if !system::in_session() {
        return;
    }
    let want = st.config["power"]["limit"] == true;
    if st.controls.limit == Some(want) {
        return;
    }
    st.controls.limit = Some(want);
    let problem = match system::charge_limit_file(Path::new("/sys/class/power_supply")) {
        None => "none".to_string(),
        Some(file) => std::fs::write(&file, if want { "80" } else { "100" })
            .err()
            .map(|e| {
                if e.kind() == std::io::ErrorKind::PermissionDenied {
                    "Not allowed to write the charge limit".to_string()
                } else {
                    e.to_string()
                }
            })
            .unwrap_or_default(),
    };
    if problem != st.controls.limit_problem {
        st.controls.limit_problem = problem;
        let _ = events.send(event(st).to_string());
    }
}

/// Applies the settings that reach the system or a running helper: the charge limit, and the
/// night light, restarted when a changed config gives it other arguments.
pub fn apply_config(st: &mut State, state: &Shared, events: &Events) {
    apply_charge_limit(st, events);
    if let Err(e) = run_nightlight(st, state, events) {
        eprintln!("pocod: wlsunset: {e}");
    }
}

/// Runs wlsunset as the preview, or else night light, asks, restarting it only when its
/// arguments change, and stops it when neither wants it.
fn run_nightlight(st: &mut State, state: &Shared, events: &Events) -> std::io::Result<()> {
    let c = &st.controls;
    let args = match c.preview {
        Some((warmth, _)) => {
            let mut config = st.config.clone();
            config["nightlight"]["schedule"] = "always".into();
            config["nightlight"]["warmth"] = warmth.into();
            Some(nightlight_args(&config, None))
        }
        None if c.nightlight => Some(nightlight_args(&st.config, time_zone_coordinates())),
        None => None,
    };
    let Some(args) = args else {
        st.controls.wlsunset = None;
        st.controls.nightlight_args.clear();
        st.controls.kelvin = None;
        return Ok(());
    };
    if st.controls.wlsunset.is_some() && args == st.controls.nightlight_args {
        return Ok(());
    }
    st.controls.nightlight_serial += 1;
    let child = spawn_nightlight(&args, state, events, st.controls.nightlight_serial)?;
    st.controls.wlsunset = Some(child);
    st.controls.nightlight_args = args;
    Ok(())
}

/// Latitude and longitude of the system's time zone, from tzdata's zone.tab (zone1970.tab
/// leaves out zones such as Europe/Copenhagen that it links to another).
fn time_zone_coordinates() -> Option<(f64, f64)> {
    let link = std::fs::read_link("/etc/localtime").ok()?;
    let zone = link.to_str()?.split_once("zoneinfo/")?.1;
    zone_coordinates(
        &std::fs::read_to_string("/etc/zoneinfo/zone.tab").ok()?,
        zone,
    )
}

/// `zone`'s coordinates in zone.tab, whose column 2 is ISO 6709: `+5540+01235` or
/// `+554000+0123500`.
fn zone_coordinates(tab: &str, zone: &str) -> Option<(f64, f64)> {
    let line = tab
        .lines()
        .find(|l| !l.starts_with('#') && l.split('\t').nth(2) == Some(zone))?;
    let place = line.split('\t').nth(1)?;
    let at = place[1..].find(['+', '-'])? + 1;
    Some((degrees(&place[..at], 2)?, degrees(&place[at..], 3)?))
}

/// A signed `DDMM[SS]` (`DDDMM[SS]` for a longitude) in decimal degrees.
fn degrees(s: &str, degree_digits: usize) -> Option<f64> {
    let sign = match s.as_bytes().first()? {
        b'+' => 1.0,
        b'-' => -1.0,
        _ => return None,
    };
    let digits = s.get(1..)?;
    if !digits.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let number = |from: usize, to: usize| digits.get(from..to)?.parse::<f64>().ok();
    let minutes = number(degree_digits, degree_digits + 2)?;
    let seconds = match digits.len() - degree_digits - 2 {
        0 => 0.0,
        2 => number(degree_digits + 2, degree_digits + 4)?,
        _ => return None,
    };
    Some(sign * (number(0, degree_digits)? + minutes / 60.0 + seconds / 3600.0))
}

/// What an action on poco's own notification does.
pub async fn action(key: &str, st: &mut State, events: &Events) {
    if key == "espresso.single" && set_espresso(st, 1, "forever").await.is_ok() {
        let _ = events.send(event(st).to_string());
    }
}

/// Every 2 s: notices backlight changes made elsewhere and apps opening a camera, and keeps
/// Espresso to its limits.
pub async fn watch(state: Shared, events: Events) {
    let mut tick = tokio::time::interval(Duration::from_secs(2));
    loop {
        tick.tick().await;
        let mut st = state.lock().await;
        for subsystem in ["backlight", "leds"] {
            let level = system::backlight(subsystem).and_then(|d| system::backlight_level(&d));
            let known = if subsystem == "backlight" {
                st.controls.screen
            } else {
                st.controls.keyboard
            };
            if let (Some(level), true) = (level, level != known) {
                backlight(&mut st, &events, subsystem, level, false);
            }
        }
        let (charge, plugged) = system::power();
        if st.controls.plugged.is_some_and(|was| was != plugged) {
            sound::play(
                &st,
                if plugged {
                    "power-plug"
                } else {
                    "power-unplug"
                },
            );
        }
        st.controls.plugged = Some(plugged);
        let camera = system::camera_users();
        if camera != st.controls.camera {
            st.controls.camera = camera;
            let _ = events.send(event(&st).to_string());
        }
        if st.controls.espresso == 0 {
            continue;
        }
        let low = st.config["espresso"]["low_battery"].as_bool() == Some(true)
            && !plugged
            && charge.is_some_and(|c| c <= LOW_BATTERY_PERCENT);
        let hot = st.config["espresso"]["heat"].as_bool() == Some(true)
            && system::hottest().is_some_and(|t| t > HOT_CELSIUS);
        let expired = st.controls.ends.is_some_and(|end| now() >= end);
        let changed = if low || hot || expired {
            set_espresso(&mut st, 0, "forever").await.is_ok()
        } else if st.controls.espresso == 2 && !plugged && st.controls.until == "plugged" {
            // "While plugged in" just switches itself back to Espresso.
            set_espresso(&mut st, 1, "plugged").await.is_ok()
        } else if st.controls.espresso == 2 && !plugged && !st.controls.warned {
            st.controls.warned = true;
            announce_unplugged(&mut st, &events, charge);
            false
        } else {
            false
        };
        if plugged {
            st.controls.warned = false;
        }
        if changed {
            let _ = events.send(event(&st).to_string());
        }
    }
}

/// The headsets to warn about now: each one once as it reaches the floor, again only after
/// it has charged above it.
fn newly_low(headsets: &[(String, String, u8)], warned: &mut HashSet<String>) -> Vec<(String, u8)> {
    warned.retain(|path| {
        !headsets
            .iter()
            .any(|(p, _, percent)| p == path && *percent > HEADSET_LOW_PERCENT)
    });
    headsets
        .iter()
        .filter(|(path, _, percent)| *percent <= HEADSET_LOW_PERCENT && warned.insert(path.clone()))
        .map(|(_, name, percent)| (name.clone(), *percent))
        .collect()
}

/// Every minute: one notification when a headset's battery reaches 10%, or one AirPod's,
/// through Tether, which then stands for BlueZ's single figure for them.
pub async fn watch_headsets(state: Shared, events: Events) {
    let mut tick = tokio::time::interval(Duration::from_secs(60));
    loop {
        tick.tick().await;
        let Some(bus) = state.lock().await.system.clone() else {
            return;
        };
        let Ok(mut headsets) = system::headset_batteries(&bus).await else {
            continue;
        };
        let mut st = state.lock().await;
        let buds = st.phone.buds();
        headsets.retain(|(_, name, _)| !buds.iter().any(|(_, bud, _)| bud.starts_with(name)));
        headsets.extend(buds);
        for (name, percent) in newly_low(&headsets, &mut st.controls.headsets_warned) {
            let n = Notification {
                app: "poco".into(),
                icon: "battery".into(),
                summary: format!("{name} at {percent}%"),
                urgency: 1,
                time: now(),
                unread: true,
                ..Default::default()
            };
            post(&mut st, &events, n);
        }
    }
}

/// One notification asks when the charger comes out on Double espresso.
fn announce_unplugged(st: &mut State, events: &Events, charge: Option<u32>) {
    let n = Notification {
        app: "poco".into(),
        icon: "battery".into(),
        summary: "Unplugged on Double espresso".into(),
        body: format!(
            "Battery {}%. Closing the lid won’t put the laptop to sleep.",
            charge.unwrap_or(0)
        ),
        actions: vec![
            ["espresso.single".into(), "Allow lid sleep".into()],
            ["espresso.keep".into(), "Keep it on".into()],
        ],
        urgency: 1,
        time: now(),
        unread: true,
        ..Default::default()
    };
    post(st, events, n);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dimming_goes_to_30_percent_and_never_to_black() {
        assert_eq!(dim_level(80), 24);
        assert_eq!(dim_level(2), 1);
        assert_eq!(dim_level(1), 1);
    }

    #[test]
    fn the_screen_comes_back_only_if_nobody_changed_it_meanwhile() {
        assert_eq!(undim_level(Some((80, 24)), 24), Some(80));
        assert_eq!(undim_level(Some((80, 24)), 50), None);
        assert_eq!(undim_level(None, 24), None);
    }

    #[test]
    fn espresso_comes_back_after_a_restart_until_its_time_runs_out() {
        let on = r#"{"mode":2,"until":"1h","ends":1000}"#;
        assert_eq!(saved_espresso(on, 999), Some((2, "1h".into(), Some(1000))));
        assert_eq!(saved_espresso(on, 1000), None);
        let forever = r#"{"mode":1,"until":"forever","ends":null}"#;
        assert_eq!(
            saved_espresso(forever, 5000),
            Some((1, "forever".into(), None))
        );
        assert_eq!(
            saved_espresso(r#"{"mode":0,"until":"forever","ends":null}"#, 0),
            None
        );
        assert_eq!(saved_espresso("", 0), None);
    }

    const TAB: &str = "# comment\nDK\t+5540+01235\tEurope/Copenhagen\nAQ\t-720041+0023206\tAntarctica/Troll\tTroll\n";

    #[test]
    fn copenhagen_has_coordinates() {
        let (lat, lon) = zone_coordinates(TAB, "Europe/Copenhagen").unwrap();
        assert!((lat - 55.6667).abs() < 1e-3 && (lon - 12.5833).abs() < 1e-3);
    }

    #[test]
    fn seconds_form_parses() {
        let (lat, lon) = zone_coordinates(TAB, "Antarctica/Troll").unwrap();
        assert!((lat + 72.0114).abs() < 1e-3 && (lon - 2.5350).abs() < 1e-3);
    }

    #[test]
    fn unknown_zone_is_none() {
        assert_eq!(zone_coordinates(TAB, "Europe/Atlantis"), None);
    }

    #[test]
    fn night_light_follows_the_sun_only_where_the_zone_has_coordinates() {
        let config = pocod::config::load("").unwrap();
        assert_eq!(
            nightlight_args(&config, Some((55.5, 12.5))),
            ["-t", "4000", "-T", "6500", "-l", "55.5", "-L", "12.5"]
        );
        assert_eq!(
            nightlight_args(&config, None),
            ["-t", "4000", "-T", "6500", "-S", "07:00", "-s", "19:30"]
        );
        let custom =
            pocod::config::load("[nightlight]\nschedule = \"custom\"\nfrom = \"21:00\"\n").unwrap();
        assert_eq!(
            nightlight_args(&custom, Some((55.5, 12.5)))[4..],
            ["-S", "07:00", "-s", "21:00"]
        );
    }

    #[test]
    fn night_light_always_holds_the_warmth() {
        let config =
            pocod::config::load("[nightlight]\nschedule = \"always\"\nwarmth = 3400\n").unwrap();
        assert_eq!(
            nightlight_args(&config, Some((55.5, 12.5))),
            ["-t", "3400", "-T", "3401", "-S", "07:00", "-s", "19:30"]
        );
    }

    #[test]
    fn night_light_at_6500_still_starts() {
        let config = pocod::config::load("[nightlight]\nwarmth = 6500\n").unwrap();
        assert_eq!(
            nightlight_args(&config, None)[..4],
            ["-t", "6500", "-T", "6501"]
        );
    }

    #[test]
    fn wlsunset_lines_say_kelvin_and_failed_outputs() {
        assert!(matches!(
            said("setting temperature to 4000 K"),
            Some(Said::Kelvin(4000))
        ));
        assert!(matches!(
            said("gamma control of output eDP-1 (56) failed"),
            Some(Said::NoGamma(n)) if n == "eDP-1"
        ));
        assert!(matches!(
            said("registry: removing output eDP-1 (56)"),
            Some(Said::Gone(n)) if n == "eDP-1"
        ));
        assert!(said("calculated sun trajectory: 1 2 3").is_none());
    }

    #[test]
    fn a_low_headset_warns_once_until_it_charges() {
        let mut warned = HashSet::new();
        let at = |p: u8| vec![("/bt/a".to_string(), "Buds".to_string(), p)];
        assert!(newly_low(&at(40), &mut warned).is_empty());
        assert_eq!(
            newly_low(&at(10), &mut warned),
            vec![("Buds".to_string(), 10)]
        );
        assert!(newly_low(&at(8), &mut warned).is_empty());
        assert!(newly_low(&[], &mut warned).is_empty());
        assert!(newly_low(&at(7), &mut warned).is_empty());
        assert!(newly_low(&at(60), &mut warned).is_empty());
        assert_eq!(newly_low(&at(9), &mut warned).len(), 1);
    }
}
