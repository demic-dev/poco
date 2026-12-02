//! Lock, suspend and the rest of the session menu (boards HLockGlassAlt, HLogin), and
//! locking before sleep.

use crate::{Events, Shared};
use futures_util::StreamExt;
use serde_json::{Value, json};
use std::time::Duration;
use tokio::{io::AsyncWriteExt, net::UnixStream, sync::Notify};
use zbus::{Connection, Proxy, zvariant::OwnedFd};

/// How long sleep waits for the lock screen before going ahead anyway.
const LOCK_BEFORE_SLEEP: Duration = Duration::from_secs(2);

async fn logind(bus: &Connection) -> zbus::Result<Proxy<'static>> {
    Proxy::new(
        bus,
        "org.freedesktop.login1",
        "/org/freedesktop/login1",
        "org.freedesktop.login1.Manager",
    )
    .await
}

/// One action to niri over its socket, e.g. `{"Quit":{"skip_confirmation":true}}`.
async fn niri(action: Value) -> Result<(), String> {
    let sock = std::env::var_os("NIRI_SOCKET").ok_or("niri isn't running")?;
    let mut stream = UnixStream::connect(sock)
        .await
        .map_err(|e| format!("niri: {e}"))?;
    stream
        .write_all(format!("{}\n", json!({ "Action": action })).as_bytes())
        .await
        .map_err(|e| format!("niri: {e}"))
}

/// A request to niri and its reply, e.g. `"KeyboardLayouts"`.
async fn niri_ask(request: &str) -> Result<Value, String> {
    use tokio::io::{AsyncBufReadExt, BufReader};
    let sock = std::env::var_os("NIRI_SOCKET").ok_or("niri isn't running")?;
    let stream = UnixStream::connect(sock)
        .await
        .map_err(|e| format!("niri: {e}"))?;
    let (read, mut write) = stream.into_split();
    write
        .write_all(format!("\"{request}\"\n").as_bytes())
        .await
        .map_err(|e| format!("niri: {e}"))?;
    let mut line = String::new();
    BufReader::new(read)
        .read_line(&mut line)
        .await
        .map_err(|e| format!("niri: {e}"))?;
    serde_json::from_str(&line).map_err(|e| format!("niri: {e}"))
}

/// The keyboard layout's short name and whether Caps Lock is on, for the lock screen.
async fn keyboard() -> Value {
    let layout = niri_ask("KeyboardLayouts").await.ok().and_then(|reply| {
        let layouts = &reply["Ok"]["KeyboardLayouts"];
        let name = layouts["names"]
            .get(layouts["current_idx"].as_u64()? as usize)?
            .as_str()?
            .to_string();
        Some(name)
    });
    let caps = std::fs::read_dir("/sys/class/leds")
        .ok()
        .is_some_and(|entries| {
            entries.flatten().any(|e| {
                e.file_name().to_string_lossy().ends_with("::capslock")
                    && std::fs::read_to_string(e.path().join("brightness"))
                        .is_ok_and(|b| b.trim() != "0")
            })
        });
    json!({ "layout": layout.map(|l| l.chars().take(2).collect::<String>().to_uppercase()), "caps": caps })
}

/// Handles a session op, or returns None when `op` isn't one.
pub async fn handle(
    op: &str,
    req: &Value,
    state: &Shared,
    events: &Events,
    locked: &Notify,
) -> Option<Value> {
    let bus = state.lock().await.system.clone();
    let result: Result<Value, String> = match op {
        "session.lock" => {
            let _ = events.send(json!({ "event": "ui", "surface": "lock" }).to_string());
            Ok(json!({ "ok": true }))
        }
        // The shell says the lock screen is up, so a pending sleep can go ahead.
        "session.locked" => {
            let is_locked = req["locked"].as_bool() == Some(true);
            state.lock().await.is_locked = is_locked;
            if is_locked {
                locked.notify_waiters();
            }
            Ok(json!({ "ok": true }))
        }
        "session.suspend" | "session.reboot" | "session.poweroff" => match bus {
            Some(bus) => {
                let method = match op {
                    "session.suspend" => "Suspend",
                    "session.reboot" => "Reboot",
                    _ => "PowerOff",
                };
                match logind(&bus).await {
                    Ok(manager) => manager
                        .call::<_, _, ()>(method, &(false,))
                        .await
                        .map(|()| json!({ "ok": true }))
                        .map_err(|e| e.to_string()),
                    Err(e) => Err(e.to_string()),
                }
            }
            None => Err("no system bus".into()),
        },
        "session.logout" => niri(json!({ "Quit": { "skip_confirmation": true } }))
            .await
            .map(|()| json!({ "ok": true })),
        "display.off" => niri(json!({ "PowerOffMonitors": {} }))
            .await
            .map(|()| json!({ "ok": true })),
        "keyboard.state" => Ok(keyboard().await),
        _ => return None,
    };
    Some(result.unwrap_or_else(|e| json!({ "error": e })))
}

/// Locks on logind's Lock signal (`loginctl lock-session`), and before sleep: holds a
/// delay inhibitor, and on PrepareForSleep shows the lock and lets go once it's up.
pub async fn watch(state: Shared, events: Events, locked: std::sync::Arc<Notify>) {
    let Some(bus) = state.lock().await.system.clone() else {
        return;
    };
    let Ok(manager) = logind(&bus).await else {
        return;
    };
    let lock = async {
        // Lock is emitted on the session's own path, which "auto" names.
        let session = Proxy::new(
            &bus,
            "org.freedesktop.login1",
            "/org/freedesktop/login1/session/auto",
            "org.freedesktop.login1.Session",
        )
        .await
        .ok()?;
        let id: String = session.get_property("Id").await.ok()?;
        let path: zbus::zvariant::OwnedObjectPath =
            manager.call("GetSession", &(id,)).await.ok()?;
        let real = Proxy::new(
            &bus,
            "org.freedesktop.login1",
            path,
            "org.freedesktop.login1.Session",
        )
        .await
        .ok()?;
        let mut signals = real.receive_signal("Lock").await.ok()?;
        while signals.next().await.is_some() {
            let _ = events.send(json!({ "event": "ui", "surface": "lock" }).to_string());
        }
        Some(())
    };
    let sleep = async {
        let take = || async {
            manager
                .call::<_, _, OwnedFd>(
                    "Inhibit",
                    &("sleep", "poco", "Lock the screen first", "delay"),
                )
                .await
                .ok()
        };
        let mut inhibitor = take().await;
        let mut signals = manager.receive_signal("PrepareForSleep").await.ok()?;
        while let Some(signal) = signals.next().await {
            let going: bool = signal.body().deserialize().unwrap_or(false);
            if going {
                let _ = events.send(json!({ "event": "ui", "surface": "lock" }).to_string());
                let _ = tokio::time::timeout(LOCK_BEFORE_SLEEP, locked.notified()).await;
                inhibitor = None;
            } else {
                // The shell's clocks wait on timers that stood still during sleep.
                let _ = events.send(json!({ "event": "resumed" }).to_string());
                if inhibitor.is_none() {
                    inhibitor = take().await;
                }
            }
        }
        Some(())
    };
    tokio::join!(lock, sleep);
}
