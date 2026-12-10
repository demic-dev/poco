//! Lock, suspend and the rest of the session menu (boards HLockGlassAlt, HLogin), and
//! locking before sleep.

use crate::{Events, Shared};
use futures_util::StreamExt;
use serde_json::{Value, json};
use std::time::Duration;
use tokio::sync::Notify;
use zbus::{Connection, Proxy, zvariant::OwnedFd};

/// How long sleep waits for the lock screen before going ahead anyway.
const LOCK_BEFORE_SLEEP: Duration = Duration::from_secs(2);

/// Blocks for logind while poco is the one that answers the power key and the lid. Held only
/// in a niri session, like every writer here, so the headless checks never take them.
#[derive(Default)]
pub struct Inhibitors {
    key: Option<OwnedFd>,
    lid: Option<OwnedFd>,
}

/// The lid is left to logind only when it should suspend, which logind does by itself.
fn lid_inhibit(setting: &str) -> bool {
    setting != "suspend"
}

/// Takes and drops the inhibitors the config asks for.
pub async fn apply_config(st: &mut crate::State) {
    if !crate::system::in_session() {
        return;
    }
    let Some(bus) = st.system.clone() else {
        return;
    };
    let Ok(manager) = logind(&bus).await else {
        return;
    };
    let hold = |what: &'static str| {
        let manager = manager.clone();
        async move {
            manager
                .call::<_, _, OwnedFd>("Inhibit", &(what, "poco", "poco answers it", "block"))
                .await
                .ok()
        }
    };
    if st.inhibitors.key.is_none() {
        st.inhibitors.key = hold("handle-power-key").await;
    }
    let lid = lid_inhibit(st.config["power"]["lid"].as_str().unwrap_or("suspend"));
    match (lid, st.inhibitors.lid.is_some()) {
        (true, false) => st.inhibitors.lid = hold("handle-lid-switch").await,
        (false, true) => st.inhibitors.lid = None,
        _ => {}
    }
}

async fn logind(bus: &Connection) -> zbus::Result<Proxy<'static>> {
    Proxy::new(
        bus,
        "org.freedesktop.login1",
        "/org/freedesktop/login1",
        "org.freedesktop.login1.Manager",
    )
    .await
}

/// The keyboard layout's short name and whether Caps Lock is on, for the lock screen.
async fn keyboard() -> Value {
    let layout = crate::niri::ask("KeyboardLayouts")
        .await
        .ok()
        .and_then(|reply| {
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

async fn power(bus: Option<Connection>, method: &str, interactive: bool) -> Result<Value, String> {
    let manager = logind(&bus.ok_or("no system bus")?)
        .await
        .map_err(|e| e.to_string())?;
    manager
        .call::<_, _, ()>(method, &(interactive,))
        .await
        .map(|()| json!({ "ok": true }))
        .map_err(|e| e.to_string())
}

/// On a dock or an external screen the lid closes without meaning "leave".
async fn docked(bus: Option<Connection>) -> bool {
    let Some(bus) = bus else {
        return false;
    };
    match logind(&bus).await {
        Ok(manager) => manager.get_property("Docked").await.unwrap_or(false),
        Err(_) => false,
    }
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
        "session.suspend" | "session.reboot" | "session.poweroff" => {
            let method = match op {
                "session.suspend" => "Suspend",
                "session.reboot" => "Reboot",
                _ => "PowerOff",
            };
            power(bus, method, false).await
        }
        // niri's XF86PowerOff bind. What it does is the Power button setting.
        "power.button" if crate::system::in_session() => {
            let button = state.lock().await.config["power"]["button"]
                .as_str()
                .unwrap_or("session")
                .to_string();
            match button.as_str() {
                "session" => {
                    let _ = events.send(json!({ "event": "ui", "surface": "session" }).to_string());
                    Ok(json!({ "ok": true }))
                }
                "suspend" => power(bus, "Suspend", false).await,
                "off" => power(bus, "PowerOff", true).await,
                _ => Ok(json!({ "ok": true })),
            }
        }
        // niri's lid-close switch event. logind suspends by itself unless poco holds the lid.
        "lid.close" if crate::system::in_session() => {
            let lock = state.lock().await.config["power"]["lid"] == "lock";
            if lock && !docked(bus).await {
                let _ = events.send(json!({ "event": "ui", "surface": "lock" }).to_string());
            }
            Ok(json!({ "ok": true }))
        }
        "power.button" | "lid.close" => Ok(json!({ "ok": true })),
        "session.logout" => crate::niri::action(json!({ "Quit": { "skip_confirmation": true } }))
            .await
            .map(|()| json!({ "ok": true })),
        "display.off" => crate::niri::action(json!({ "PowerOffMonitors": {} }))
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
                if state.lock().await.config["lock"]["on_suspend"] != false {
                    let _ = events.send(json!({ "event": "ui", "surface": "lock" }).to_string());
                    let _ = tokio::time::timeout(LOCK_BEFORE_SLEEP, locked.notified()).await;
                }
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_suspend_leaves_the_lid_to_logind() {
        assert!(!lid_inhibit("suspend"));
        assert!(lid_inhibit("lock"));
        assert!(lid_inhibit("nothing"));
    }
}
