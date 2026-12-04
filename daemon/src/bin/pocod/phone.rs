//! The phone and AirPods (boards HContinuity, HHeadphones), through Tether. pocod follows
//! tetherd's socket ($XDG_RUNTIME_DIR/tether/tetherd.sock: JSON lines, Tether's
//! docs/PROTOCOL.md) and folds what it says into the `phones` event. tetherd posts its own
//! notifications, which reach pocod's notification server like any app's, so Do not disturb
//! and the history apply to them. Without its tether-dialog helper, tetherd leaves pairing to
//! a local client: Pair.qml draws it from the `phone` events here.
//!
//! Tether follows one iPhone: the one paired over Bluetooth and the devices it trusts over
//! Wi-Fi are shown as one phone.

use crate::{Events, Notification, Shared, State, now, post, run};
use futures_util::StreamExt;
use serde_json::{Value, json};
use std::{collections::HashMap, path::PathBuf, time::Duration};
use tokio::{
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
    net::UnixStream,
    sync::mpsc,
};

/// How long pocod waits before looking for a tetherd that isn't running.
const RECONNECT: Duration = Duration::from_secs(5);
/// Echoed by tetherd in the events of a pairing or a file send that pocod started.
const OPERATION: &str = "poco";
const NOT_RUNNING: &str = "Tether isn't running";

#[derive(Default)]
pub struct Phone {
    /// Lines to tetherd, while it is connected.
    tx: Option<mpsc::UnboundedSender<String>>,
    /// `state_snapshot`: the devices trusted over Wi-Fi, pending requests, connected clients.
    snapshot: Value,
    /// `bt_status`: the Bluetooth phone's address and Tether's settings.
    status: Value,
    /// `bt_connection_changed`: the Bluetooth link, the battery and why something is down.
    link: Value,
    /// `bt_devices`: what BlueZ knows, paired or seen nearby.
    devices: Value,
    /// `bt_airpods`: per-bud battery, listening mode and where each bud is.
    airpods: Value,
    /// The last one-time code Tether found, and its id for `consume_otp`.
    otp: Option<(String, u64)>,
    /// What config.toml's phone.messages and phone.contacts last asked tetherd to hold.
    held: Option<(bool, bool)>,
    /// The last `phones` event sent, so an unchanged state isn't sent again.
    sent: String,
}

impl Phone {
    fn running(&self) -> bool {
        self.tx.is_some()
    }

    fn device_address(&self) -> &str {
        self.status["device_address"].as_str().unwrap_or_default()
    }

    fn bt_name(&self, address: &str) -> Option<&str> {
        self.devices.as_array()?.iter().find_map(|d| {
            (d["address"].as_str()?.eq_ignore_ascii_case(address))
                .then(|| d["name"].as_str())
                .flatten()
        })
    }

    fn wifi_paired(&self) -> &[Value] {
        self.snapshot["paired_devices"]
            .as_array()
            .map_or(&[], Vec::as_slice)
    }

    /// The phone Tether follows, if one is paired.
    fn phone(&self) -> Option<Value> {
        let bluetooth = self.link["device_paired"] == true;
        let wifi = self.wifi_paired();
        if !bluetooth && wifi.is_empty() {
            return None;
        }
        let name = (bluetooth
            .then(|| self.bt_name(self.device_address()))
            .flatten())
        .or_else(|| wifi.first().and_then(|d| d["device_name"].as_str()))
        .unwrap_or("iPhone");
        let wifi_connected = self.snapshot["connected_clients"]
            .as_array()
            .is_some_and(|c| c.iter().any(|c| c["paired"] == true));
        let bt_connected = self.link["classic_connected"] == true;
        // The links that are up, or while none is, the ways it's paired.
        let links = if bt_connected || wifi_connected {
            (bt_connected, wifi_connected)
        } else {
            (bluetooth, !wifi.is_empty())
        };
        let over = match links {
            (true, true) => "Wi-Fi and Bluetooth",
            (true, false) => "Bluetooth",
            _ => "Wi-Fi",
        };
        let reason = if bluetooth && !bt_connected {
            self.link["link_reason"].as_str().unwrap_or_default()
        } else {
            ""
        };
        let battery = self.link["battery"].as_i64().unwrap_or(-1);
        // Without BlueZ's battery for the phone, Tether falls back to the hands-free
        // indicator, 0 to 5, times 20: an iPhone at 68% shows 80.
        let steps = self.link["calls"]["battery"].as_i64().unwrap_or(0);
        Some(json!({
            "id": "tether",
            "name": name,
            "via": format!("iOS with Tether over {over}"),
            "connected": wifi_connected || bt_connected,
            // Files and the clipboard go over Wi-Fi only; messages and contacts over Bluetooth.
            "wifi": wifi_connected,
            "bluetooth_link": bt_connected,
            "battery": battery,
            "battery_step": steps > 0 && battery == steps * 20,
            "bluetooth": bluetooth,
            "reason": reason,
            "notifications": self.status["ancs_enabled"] != false,
            "clipboard": self.status["clipboard_auto_share"] != false,
        }))
    }

    /// Phones asking to pair over Wi-Fi, and iPhones BlueZ sees nearby.
    fn nearby(&self) -> Vec<Value> {
        let wifi = self.snapshot["pending_pairs"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|p| {
                Some(json!({
                    "id": format!("wifi:{}", p["fingerprint"].as_str()?),
                    "name": p["device_name"],
                    "via": "Tether over Wi-Fi",
                }))
            });
        let bluetooth = self
            .devices
            .as_array()
            .into_iter()
            .flatten()
            .filter(|d| {
                let name = d["name"].as_str().unwrap_or_default();
                d["paired"] != true
                    && named(name, d["address"].as_str().unwrap_or_default())
                    && (d["apple_nearby"] == true || d["iphone"] == true || name.contains("iPhone"))
            })
            .filter_map(|d| {
                Some(json!({
                    "id": format!("bt:{}", d["address"].as_str()?),
                    "name": d["name"],
                    "via": "Tether over Bluetooth",
                }))
            });
        wifi.chain(bluetooth).collect()
    }

    /// The AirPods' buds for the low battery warning: (key, name, percent), as BlueZ's
    /// headsets are. Empty while Tether reports none.
    pub fn buds(&self) -> Vec<(String, String, u8)> {
        let a = &self.airpods;
        let (Some(address), Some(name)) = (a["address"].as_str(), a["name"].as_str()) else {
            return Vec::new();
        };
        ["left", "right"]
            .into_iter()
            .filter_map(|side| {
                let percent = u8::try_from(a[side].as_i64()?).ok()?;
                Some((
                    format!("{address}/{side}"),
                    format!("{name} {side}"),
                    percent,
                ))
            })
            .collect()
    }

    pub fn event(&self) -> Value {
        json!({
            "event": "phones",
            "running": self.running(),
            "phones": self.phone().into_iter().collect::<Vec<_>>(),
            "nearby": self.nearby(),
            "airpods": airpods(&self.airpods, &self.status),
            // What a Copy Code notification copies, shown big on its toast.
            "code": self.otp.as_ref().map(|(code, _)| code),
        })
    }

    fn send(&self, cmd: Value) -> Result<(), String> {
        self.tx
            .as_ref()
            .and_then(|tx| tx.send(cmd.to_string()).ok())
            .ok_or_else(|| NOT_RUNNING.into())
    }
}

/// Whether a device told BlueZ its name. Tether sends BlueZ's alias, which is the address
/// with dashes ("18-90-67-8B-EB-18") until then. Apple devices nearby (Macs, watches, other
/// people's phones) mostly never do; an iPhone does once its Bluetooth settings are open,
/// which pairing needs anyway.
fn named(name: &str, address: &str) -> bool {
    !name.is_empty() && !name.replace('-', ":").eq_ignore_ascii_case(address)
}

/// The AirPods as the shell draws them: None while none are connected, or Tether's AirPods
/// support is off (`enabled` false: it is opt-in). A level of -1 isn't reporting.
fn airpods(a: &Value, status: &Value) -> Value {
    if status["airpods_enabled"] != true {
        return json!({ "enabled": false });
    }
    if a["address"].as_str().unwrap_or_default().is_empty() {
        return json!({ "enabled": true });
    }
    let level = |k: &str| a[k].as_i64().unwrap_or(-1);
    json!({
        "enabled": true,
        "address": a["address"],
        "name": a["name"],
        "left": level("left"),
        "right": level("right"),
        "case": level("case"),
        "mode": a["anc"],
        "in_ear": a["in_ear"].as_i64().unwrap_or(0),
        "ear_pause": status["airpods_pause"] != "never",
        "busy": if a["status"] == "busy" { a["reason"].clone() } else { Value::Null },
    })
}

fn socket() -> Option<PathBuf> {
    std::env::var_os("XDG_RUNTIME_DIR").map(|d| PathBuf::from(d).join("tether/tetherd.sock"))
}

/// Sends the `phones` event when what the shell shows changed.
fn publish(st: &mut State, events: &Events) {
    let ev = st.phone.event().to_string();
    if ev != st.phone.sent {
        st.phone.sent = ev.clone();
        let _ = events.send(ev);
    }
}

/// Holds or reclaims Messages and Contacts on this computer, as config.toml's phone.messages
/// and phone.contacts say. tetherd forgets a hold when it restarts, so it is sent again then.
pub fn apply_config(st: &mut State) {
    let on = |k: &str| st.config["phone"][k].as_bool().unwrap_or(true);
    let want = (on("messages"), on("contacts"));
    if !st.phone.running() || st.phone.held == Some(want) {
        return;
    }
    // A tetherd that just started holds nothing, and a reclaim makes it retry the session.
    let was = st.phone.held.unwrap_or((true, true));
    for (profile, on, was) in [("map", want.0, was.0), ("pbap", want.1, was.1)] {
        if on != was {
            let _ = st
                .phone
                .send(json!({ "command": "bt_hold", "profile": profile, "held": !on }));
        }
    }
    st.phone.held = Some(want);
}

pub async fn watch(state: Shared, events: Events) {
    loop {
        if let Some(stream) = match socket() {
            Some(path) => UnixStream::connect(path).await.ok(),
            None => None,
        } {
            follow(stream, &state, &events).await;
        }
        {
            let mut st = state.lock().await;
            st.phone = Phone {
                sent: std::mem::take(&mut st.phone.sent),
                ..Phone::default()
            };
            publish(&mut st, &events);
        }
        tokio::time::sleep(RECONNECT).await;
    }
}

async fn follow(stream: UnixStream, state: &Shared, events: &Events) {
    let (read, mut write) = stream.into_split();
    let (tx, mut outbox) = mpsc::unbounded_channel::<String>();
    for command in ["subscribe", "bt_status", "bt_list_devices", "bt_airpods"] {
        let _ = tx.send(json!({ "command": command }).to_string());
    }
    let writer = tokio::spawn(async move {
        while let Some(mut line) = outbox.recv().await {
            line.push('\n');
            if write.write_all(line.as_bytes()).await.is_err() {
                break;
            }
        }
    });
    {
        let mut st = state.lock().await;
        st.phone.tx = Some(tx);
        apply_config(&mut st);
    }
    let mut lines = BufReader::new(read).lines();
    while let Ok(Some(line)) = lines.next_line().await {
        // Many commands are answered with a bare "OK".
        if let Ok(msg) = serde_json::from_str::<Value>(&line) {
            on_message(msg, state, events).await;
        }
    }
    writer.abort();
}

async fn on_message(msg: Value, state: &Shared, events: &Events) {
    let mut st = state.lock().await;
    let ours = msg["operation_id"] == OPERATION;
    let step = |ev: Value| {
        let _ = events.send(ev.to_string());
    };
    match msg["command"].as_str().unwrap_or_default() {
        "state_snapshot" => st.phone.snapshot = msg,
        "bt_status" => {
            let moved = msg["device_address"] != st.phone.status["device_address"];
            st.phone.status = msg;
            if moved {
                let _ = st.phone.send(json!({ "command": "bt_list_devices" }));
            }
        }
        "bt_connection_changed" => st.phone.link = msg,
        "bt_devices" => st.phone.devices = msg["devices"].clone(),
        "bt_airpods" => st.phone.airpods = msg,
        "otp_available" => {
            st.phone.otp = msg["otp"]
                .as_str()
                .map(|code| (code.to_string(), msg["otp_id"].as_u64().unwrap_or(0)));
        }
        "pair_request_received"
        | "forget_device_result"
        | "pair_accepted"
        | "pair_rejected"
        | "client_connected"
        | "client_disconnected" => {
            let _ = st.phone.send(json!({ "command": "state_snapshot" }));
        }
        "accept_device_result" => {
            let _ = st.phone.send(json!({ "command": "state_snapshot" }));
            step(if msg["accepted"] == true {
                json!({ "event": "phone", "step": "paired" })
            } else {
                json!({ "event": "phone", "step": "failed", "why": "The phone's request is gone: ask again from Tether on the phone" })
            });
        }
        "bt_pair_confirm_request" if ours => {
            step(json!({ "event": "phone", "step": "verify", "code": code(&msg["code"]) }));
        }
        "bt_pair_result" if ours => {
            for command in ["bt_status", "bt_list_devices"] {
                let _ = st.phone.send(json!({ "command": command }));
            }
            step(if msg["success"] == true {
                json!({ "event": "phone", "step": "paired" })
            } else {
                json!({ "event": "phone", "step": "failed", "why": msg["message"] })
            });
        }
        "file_send_complete" if ours => {
            let n = Notification {
                app: "poco".into(),
                icon: "phone".into(),
                summary: msg["message"].as_str().unwrap_or_default().into(),
                urgency: if msg["success"] == true { 1 } else { 2 },
                time: now(),
                unread: true,
                transient: msg["success"] == true,
                ..Default::default()
            };
            post(&mut st, events, n);
        }
        _ => return,
    }
    publish(&mut st, events);
}

/// A six-digit pairing code in two halves, as both screens show it: "482 913".
fn code(v: &Value) -> String {
    let digits = match v {
        Value::Number(n) => format!("{:0>6}", n.to_string()),
        v => v.as_str().unwrap_or_default().to_string(),
    };
    match digits.len() {
        6 => format!("{} {}", &digits[..3], &digits[3..]),
        _ => digits,
    }
}

/// Copies Tether's last one-time code as a secret: clipboard history skips it and it clears
/// after a minute. Then tetherd stops offering it to the browser extension.
pub async fn copy_code(state: &Shared) {
    let Some((code, id)) = state.lock().await.phone.otp.clone() else {
        return;
    };
    if let Err(e) = run::copy_secret(state, &code).await {
        eprintln!("pocod: one-time code: {e}");
    }
    let _ = state
        .lock()
        .await
        .phone
        .send(json!({ "command": "consume_otp", "otp_id": id }));
}

pub async fn handle(op: &str, req: &Value, state: &Shared, events: &Events) -> Option<Value> {
    let send = |cmd: Value| {
        let state = state.clone();
        async move { state.lock().await.phone.send(cmd) }
    };
    let result = match op {
        "phone.status" => {
            let st = state.lock().await;
            return Some(if st.phone.running() {
                json!({})
            } else {
                json!({ "why": NOT_RUNNING })
            });
        }
        "phone.nearby" => {
            let st = state.lock().await;
            for command in ["bt_scan", "state_snapshot"] {
                let _ = st.phone.send(json!({ "command": command }));
            }
            return Some(if st.phone.running() {
                json!({ "phones": st.phone.nearby() })
            } else {
                json!({ "why": NOT_RUNNING })
            });
        }
        "phone.pair" => match req["id"].as_str().unwrap_or_default().split_once(':') {
            Some(("wifi", fp)) => send(json!({ "command": "accept_device", "fingerprint": fp })).await,
            Some(("bt", address)) => {
                send(json!({ "command": "bt_pair", "address": address, "operation_id": OPERATION }))
                    .await
            }
            _ => Err("phone.pair needs the id of a phone from phone.nearby".into()),
        },
        "phone.accept" | "phone.reject" => {
            send(json!({ "command": "bt_pair_confirm", "operation_id": OPERATION, "accept": op == "phone.accept" }))
                .await
        }
        "phone.set" => {
            let on = req["on"].as_bool().unwrap_or(true);
            match req["key"].as_str().unwrap_or_default() {
                "notifications" => send(json!({ "command": "bt_set_ancs", "enabled": on })).await,
                "clipboard" => {
                    send(json!({ "command": "set_clipboard_auto_share", "enabled": on })).await
                }
                k => Err(format!("phone.set: no switch {k:?}")),
            }
        }
        // The first-run choices: Notifications and Clipboard are Tether's settings, Messages
        // is config.toml's phone.messages. Files can't be turned off in Tether.
        "phone.share" => {
            for (key, cmd) in [
                ("notifications", "bt_set_ancs"),
                ("clipboard", "set_clipboard_auto_share"),
            ] {
                let on = req[key].as_bool().unwrap_or(true);
                let _ = send(json!({ "command": cmd, "enabled": on })).await;
            }
            let messages = req["messages"].as_bool().unwrap_or(true);
            let set = json!({ "op": "config.set", "key": "phone.messages", "value": messages });
            let reply = crate::set(&set, state, events).await;
            match reply["error"].as_str() {
                Some(e) => Err(e.into()),
                None => Ok(()),
            }
        }
        // Forgets the phone on both transports. The phone keeps its side until it is told
        // to forget too, in its own Bluetooth settings and the Tether app.
        "phone.unpair" => {
            let st = state.lock().await;
            for d in st.phone.wifi_paired() {
                let _ = st.phone.send(json!({ "command": "forget_device", "fingerprint": d["fingerprint"] }));
            }
            let address = st.phone.device_address().to_string();
            if !address.is_empty() {
                let _ = st.phone.send(json!({ "command": "bt_unpair", "address": address }));
            }
            Ok(())
        }
        "phone.clipboard" => send(json!({ "command": "clipboard_send" })).await,
        // Sends the files in `paths`, or the ones picked in a file chooser.
        "phone.send" => {
            let paths: Vec<String> = match req["paths"].as_array() {
                Some(p) => p.iter().filter_map(|p| p.as_str().map(String::from)).collect(),
                None => match choose_files().await {
                    Ok(p) => p,
                    Err(e) => return Some(json!({ "error": e })),
                },
            };
            let st = state.lock().await;
            paths.iter().try_for_each(|path| {
                st.phone.send(json!({ "command": "send_file", "path": path, "operation_id": OPERATION }))
            })
        }
        "headphones.mode" => {
            let mode = req["mode"].as_str().unwrap_or_default();
            send(json!({ "command": "bt_airpods_mode", "mode": mode })).await
        }
        // Ear detection: pause when a bud comes out, as Tether does it.
        "headphones.ear" => {
            let mode = if req["on"] == true { "one-removed" } else { "never" };
            send(json!({ "command": "bt_airpods_pause", "mode": mode })).await
        }
        "headphones.enable" => {
            send(json!({ "command": "bt_airpods_enable", "enabled": req["on"] == true })).await
        }
        _ => return None,
    };
    Some(match result {
        Ok(()) => json!({ "ok": true }),
        Err(e) => json!({ "error": e }),
    })
}

/// Asks the desktop portal for files to send, as an app would. Nothing chosen is no error.
async fn choose_files() -> Result<Vec<String>, String> {
    let fail = |e: zbus::Error| format!("file chooser: {e}");
    let bus = zbus::Connection::session().await.map_err(fail)?;
    let token = format!("poco{}", now());
    let sender = bus
        .unique_name()
        .map(|n| n.trim_start_matches(':').replace('.', "_"))
        .unwrap_or_default();
    let path = format!("/org/freedesktop/portal/desktop/request/{sender}/{token}");
    let request = zbus::Proxy::new(
        &bus,
        "org.freedesktop.portal.Desktop",
        path,
        "org.freedesktop.portal.Request",
    )
    .await
    .map_err(fail)?;
    // Subscribed before the call, so a quick answer isn't missed.
    let mut answers = request.receive_signal("Response").await.map_err(fail)?;
    let chooser = zbus::Proxy::new(
        &bus,
        "org.freedesktop.portal.Desktop",
        "/org/freedesktop/portal/desktop",
        "org.freedesktop.portal.FileChooser",
    )
    .await
    .map_err(fail)?;
    let options: HashMap<&str, zbus::zvariant::Value> = HashMap::from([
        ("handle_token", token.as_str().into()),
        ("multiple", true.into()),
    ]);
    chooser
        .call_method("OpenFile", &("", "Send to your phone", options))
        .await
        .map_err(fail)?;
    let Some(answer) = answers.next().await else {
        return Ok(Vec::new());
    };
    let (code, results): (u32, HashMap<String, zbus::zvariant::OwnedValue>) =
        answer.body().deserialize().map_err(fail)?;
    if code != 0 {
        return Ok(Vec::new());
    }
    let uris: Vec<String> = results
        .get("uris")
        .and_then(|v| Vec::<String>::try_from(v.try_clone().ok()?).ok())
        .unwrap_or_default();
    Ok(uris.iter().filter_map(|u| file_path(u)).collect())
}

/// The path of a `file://` URI, percent-decoded.
fn file_path(uri: &str) -> Option<String> {
    let rest = uri.strip_prefix("file://")?;
    let mut bytes = Vec::with_capacity(rest.len());
    let mut it = rest.bytes();
    while let Some(b) = it.next() {
        if b == b'%' {
            let hex = [it.next()?, it.next()?];
            bytes.push(u8::from_str_radix(std::str::from_utf8(&hex).ok()?, 16).ok()?);
        } else {
            bytes.push(b);
        }
    }
    String::from_utf8(bytes).ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn phone(status: Value, link: Value, snapshot: Value, devices: Value) -> Phone {
        Phone {
            status,
            link,
            snapshot,
            devices,
            ..Phone::default()
        }
    }

    #[test]
    fn a_phone_on_both_transports_is_one_phone_named_as_bluetooth_knows_it_and_says_which_link_is_up()
     {
        let p = phone(
            json!({ "device_address": "AA:BB", "ancs_enabled": true, "clipboard_auto_share": false }),
            json!({ "device_paired": true, "classic_connected": true, "battery": 80, "calls": { "battery": 4 } }),
            json!({ "paired_devices": [{ "fingerprint": "f1", "device_name": "Wi-Fi name" }] }),
            json!([{ "address": "aa:bb", "name": "iPhone 15", "paired": true }]),
        );
        let shown = p.phone().unwrap();
        assert_eq!(shown["name"], "iPhone 15");
        assert_eq!(shown["via"], "iOS with Tether over Bluetooth");
        assert_eq!(shown["battery"], 80);
        assert_eq!(shown["battery_step"], true);
        assert_eq!(shown["wifi"], false);
        assert_eq!(shown["clipboard"], false);
    }

    #[test]
    fn no_phone_until_one_is_paired_and_nearby_lists_requests_and_named_unpaired_iphones() {
        let p = phone(
            json!({}),
            json!({ "device_paired": false }),
            json!({ "paired_devices": [], "pending_pairs": [{ "fingerprint": "f2", "device_name": "iPhone" }] }),
            json!([
                { "address": "11:22", "name": "iPhone", "paired": false, "apple_nearby": true },
                { "address": "33:44", "name": "Keyboard", "paired": false },
                { "address": "55:66", "name": "iPhone 12", "paired": true },
                { "address": "77:88", "name": "77-88", "paired": false, "apple_nearby": true }
            ]),
        );
        assert!(p.phone().is_none());
        let ids: Vec<_> = p.nearby().iter().map(|n| n["id"].clone()).collect();
        assert_eq!(ids, [json!("wifi:f2"), json!("bt:11:22")]);
    }

    #[test]
    fn airpods_show_only_while_tether_has_them_on_and_connected() {
        let on = json!({ "airpods_enabled": true, "airpods_pause": "one-removed" });
        assert_eq!(airpods(&json!({}), &json!({})), json!({ "enabled": false }));
        assert_eq!(
            airpods(&json!({ "address": "" }), &on),
            json!({ "enabled": true })
        );
        let a = airpods(
            &json!({ "address": "AA", "name": "AirPods Pro", "left": 82, "right": -1, "case": 45, "anc": "adaptive" }),
            &on,
        );
        assert_eq!(a["right"], -1);
        assert_eq!(a["mode"], "adaptive");
        assert_eq!(a["ear_pause"], true);
    }

    #[test]
    fn a_pairing_code_shows_in_two_halves() {
        assert_eq!(code(&json!(482913)), "482 913");
        assert_eq!(code(&json!(1234)), "001 234");
        assert_eq!(code(&json!("482913")), "482 913");
    }

    #[test]
    fn a_file_uri_becomes_its_path() {
        assert_eq!(
            file_path("file:///home/me/My%20File.png").as_deref(),
            Some("/home/me/My File.png")
        );
        assert_eq!(file_path("https://example.org"), None);
    }
}
