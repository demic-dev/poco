//! org.freedesktop.Notifications, spec 1.2.

use crate::{Events, Shared, now, publish, sound};
use pocod::notifications::{Notification, breaks_dnd, in_window, is_muted};
use serde_json::json;
use std::collections::HashMap;
use zbus::{interface, object_server::SignalEmitter, zvariant::OwnedValue};

const PATH: &str = "/org/freedesktop/Notifications";

/// Closed reasons from the spec.
const DISMISSED: u32 = 2;
const CLOSED_BY_APP: u32 = 3;

/// The hours of `notifications.schedule`: 22:00 to 07:00.
const SCHEDULE_FROM: u32 = 22 * 60;
const SCHEDULE_TO: u32 = 7 * 60;

struct Server {
    state: Shared,
    events: Events,
}

pub async fn serve(state: Shared, events: Events) -> zbus::Result<zbus::Connection> {
    zbus::connection::Builder::session()?
        .name("org.freedesktop.Notifications")?
        .serve_at(PATH, Server { state, events })?
        .build()
        .await
}

fn local_minute() -> u32 {
    let time = now() as libc::time_t;
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    unsafe { libc::localtime_r(&time, &mut tm) };
    (tm.tm_hour * 60 + tm.tm_min) as u32
}

/// Every 30 s: do not disturb follows `notifications.schedule`, switching on and off as the
/// window opens and closes. A switch made by hand inside the window holds until the next change.
pub async fn watch_schedule(state: Shared, events: Events) {
    let mut tick = tokio::time::interval(std::time::Duration::from_secs(30));
    let mut was = false;
    loop {
        tick.tick().await;
        let mut st = state.lock().await;
        let on = st.config["notifications"]["schedule"] == true
            && in_window(local_minute(), SCHEDULE_FROM, SCHEDULE_TO);
        if on != was {
            was = on;
            st.dnd = on;
            publish(&st, &events);
        }
    }
}

/// What the shell's `notif.action`, `notif.dismiss` and `notif.remove` do. An action
/// closes the notification unless it is resident; the other two always do. An id the
/// history doesn't hold (a transient one) still gets its signals.
pub async fn close(state: &Shared, events: &Events, op: &str, id: u32, key: &str) {
    let mut st = state.lock().await;
    let resident = st.notifications.get(id).is_some_and(|n| n.resident);
    if op == "notif.remove" {
        st.notifications.remove(id);
    } else {
        st.notifications.mark_read(id);
    }
    let closes = op != "notif.action" || !resident;
    if closes {
        let _ = events.send(json!({ "event": "closed", "n": id }).to_string());
    }
    publish(&st, events);
    let Some(conn) = st.bus.clone() else { return };
    drop(st);
    let Ok(emitter) = SignalEmitter::new(&conn, PATH) else {
        return;
    };
    if op == "notif.action" {
        let _ = Server::action_invoked(&emitter, id, key).await;
    }
    if closes {
        let _ = Server::notification_closed(&emitter, id, DISMISSED).await;
    }
}

/// The shell's `notif.reply`: what was typed in the reply field of a notification with an
/// "inline-reply" action (KDE's extension, which Tether and chat apps use). The app gets it
/// as NotificationReplied, and the notification closes.
pub async fn reply(state: &Shared, events: &Events, id: u32, text: &str) {
    let conn = state.lock().await.bus.clone();
    if let Some(emitter) = conn.as_ref().and_then(|c| SignalEmitter::new(c, PATH).ok()) {
        let _ = Server::notification_replied(&emitter, id, text).await;
    }
    close(state, events, "notif.dismiss", id, "").await;
}

#[interface(name = "org.freedesktop.Notifications")]
impl Server {
    #[allow(clippy::too_many_arguments)]
    async fn notify(
        &self,
        app_name: String,
        replaces_id: u32,
        app_icon: String,
        summary: String,
        body: String,
        actions: Vec<String>,
        hints: HashMap<String, OwnedValue>,
        _expire_timeout: i32,
    ) -> u32 {
        let flag = |k: &str| {
            hints
                .get(k)
                .and_then(|v| v.downcast_ref::<bool>().ok())
                .unwrap_or(false)
        };
        let icon = match hints
            .get("desktop-entry")
            .and_then(|v| v.downcast_ref::<&str>().ok())
        {
            Some(entry) if app_icon.is_empty() => entry.to_string(),
            _ => app_icon,
        };
        let n = Notification {
            id: 0,
            app: app_name,
            icon,
            summary,
            body,
            actions: actions.as_chunks::<2>().0.to_vec(),
            urgency: hints
                .get("urgency")
                .and_then(|v| v.downcast_ref::<u8>().ok())
                .unwrap_or(1),
            time: now(),
            unread: true,
            resident: flag("resident"),
            transient: flag("transient"),
            category: hints
                .get("category")
                .and_then(|v| v.downcast_ref::<&str>().ok())
                .unwrap_or_default()
                .to_string(),
        };
        let mut st = self.state.lock().await;
        let id = st.notifications.add(n.clone(), replaces_id);
        // Do not disturb holds everything but what `notifications.through` lists in the history; a mute, everything.
        let muted = is_muted(&st.mutes, &n.app, &n.summary, now());
        let through: Vec<String> = st.config["notifications"]["through"]
            .as_array()
            .map(|a| {
                a.iter()
                    .filter_map(|v| v.as_str().map(String::from))
                    .collect()
            })
            .unwrap_or_default();
        let toast = !muted && (!st.dnd || breaks_dnd(&n, &through));
        // A person writing, or a problem: the only notifications with a sound.
        let alert = if n.urgency == 2 {
            Some("dialog-warning")
        } else if n.category.starts_with("im") {
            Some("message-new-instant")
        } else {
            None
        };
        if let Some(name) = alert.filter(|_| !muted) {
            sound::play(&st, name);
        }
        let _ = self.events.send(
            json!({ "event": "notification", "n": Notification { id, ..n }, "toast": toast })
                .to_string(),
        );
        publish(&st, &self.events);
        id
    }

    async fn close_notification(
        &self,
        id: u32,
        #[zbus(signal_emitter)] emitter: SignalEmitter<'_>,
    ) {
        {
            let mut st = self.state.lock().await;
            st.notifications.mark_read(id);
            let _ = self
                .events
                .send(json!({ "event": "closed", "n": id }).to_string());
            publish(&st, &self.events);
        }
        let _ = Server::notification_closed(&emitter, id, CLOSED_BY_APP).await;
    }

    fn get_capabilities(&self) -> Vec<&'static str> {
        vec![
            "actions",
            "body",
            "body-markup",
            "icon-static",
            "inline-reply",
            "persistence",
        ]
    }

    #[zbus(out_args("name", "vendor", "version", "spec_version"))]
    fn get_server_information(&self) -> (&'static str, &'static str, &'static str, &'static str) {
        ("poco", "poco", env!("CARGO_PKG_VERSION"), "1.2")
    }

    #[zbus(signal)]
    async fn notification_closed(
        emitter: &SignalEmitter<'_>,
        id: u32,
        reason: u32,
    ) -> zbus::Result<()>;

    #[zbus(signal)]
    async fn notification_replied(
        emitter: &SignalEmitter<'_>,
        id: u32,
        text: &str,
    ) -> zbus::Result<()>;

    #[zbus(signal)]
    async fn action_invoked(
        emitter: &SignalEmitter<'_>,
        id: u32,
        action_key: &str,
    ) -> zbus::Result<()>;
}
