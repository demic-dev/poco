//! pocod: serves JSON lines on $XDG_RUNTIME_DIR/poco.sock, owns poco's config
//! and is the notification server.

mod accounts;
mod activity;
mod agent;
mod apply;
mod apps;
mod backup;
mod bus;
mod capture;
mod chars;
mod controls;
mod dictionaries;
mod displays;
mod edge;
mod greeter;
mod headset;
mod keys;
mod locale;
mod niri;
mod niri_config;
mod overrides;
mod permanent;
mod phone;
mod portal;
mod providers;
mod rules;
mod run;
mod services;
mod session;
mod sound;
mod system;
mod undo;

use notify::{RecursiveMode, Watcher};
use pocod::{
    config, disabled,
    notifications::{Mute, Notification, Store},
    remember, socket_path,
};
use serde_json::{Value, json};
use std::{
    path::{Path, PathBuf},
    sync::Arc,
    time::{SystemTime, UNIX_EPOCH},
};
use tokio::{
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
    net::{UnixListener, UnixStream},
    sync::{Mutex, broadcast, mpsc},
};

pub struct State {
    config_path: PathBuf,
    config: Value,
    problems: Vec<String>,
    history_path: PathBuf,
    notifications: Store,
    dnd: bool,
    mutes: Vec<Mute>,
    mutes_path: PathBuf,
    bus: Option<zbus::Connection>,
    clipboard: Vec<pocod::Clip>,
    clip_images: Vec<run::ClipImage>,
    /// The clipboard watchers running, and whether they include images and the primary selection.
    clip_watchers: Vec<tokio::task::JoinHandle<()>>,
    clip_mode: (bool, bool),
    /// The secret last copied (a one-time code), which clipboard history never keeps.
    secret: Option<String>,
    recent_path: PathBuf,
    recent: Vec<Value>,
    espresso_path: PathBuf,
    system: Option<zbus::Connection>,
    controls: controls::Controls,
    /// Wakes a sleep that waits for the lock screen.
    locked: Arc<tokio::sync::Notify>,
    /// Wakes the themes after a config change.
    themes: Arc<tokio::sync::Notify>,
    /// The lock screen is up: a shell that (re)connects locks again.
    is_locked: bool,
    undo: undo::History,
    chars: chars::Chars,
    /// Stops the translate request still running, when a newer one comes.
    translate: Option<tokio::sync::oneshot::Sender<()>>,
    dictionaries: dictionaries::Dictionaries,
    niri: niri::Niri,
    displays: displays::Displays,
    activity: activity::Activity,
    services: services::Services,
    edge: edge::Edge,
    providers: providers::Providers,
    rules: rules::Rules,
    portal: portal::Portal,
    inhibitors: session::Inhibitors,
    phone: phone::Phone,
    recording: capture::Recording,
    /// The portal backend's own connection, apart from the notification server's.
    portal_bus: Option<zbus::Connection>,
    /// Notification id → the group its Force quit or End acts on.
    activity_force: std::collections::HashMap<u32, Value>,
}

/// What the empty palette offers first.
const RECENT_MAX: usize = 20;

pub type Shared = Arc<Mutex<State>>;
pub type Events = broadcast::Sender<String>;

#[tokio::main(flavor = "current_thread")]
async fn main() {
    if let Err(e) = run().await {
        eprintln!("pocod: {e}");
        std::process::exit(1);
    }
}

async fn run() -> Result<(), String> {
    let sock = socket_path()?;
    if UnixStream::connect(&sock).await.is_ok() {
        return Err(format!("already running on {}", sock.display()));
    }
    let _ = std::fs::remove_file(&sock);
    let listener = UnixListener::bind(&sock).map_err(|e| format!("{}: {e}", sock.display()))?;

    // Under greetd there is no home to keep anything in: the greeter's folder holds both.
    let (config_dir, state_dir) = if greeter::active() {
        (greeter::dir(), greeter::dir())
    } else {
        (
            xdg_dir("XDG_CONFIG_HOME", ".config")?,
            xdg_dir("XDG_STATE_HOME", ".local/state")?,
        )
    };
    for dir in [&config_dir, &state_dir] {
        std::fs::create_dir_all(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    }
    let history_path = state_dir.join("notifications.json");
    let history =
        match read(&history_path).map(|text| serde_json::from_str::<Vec<Notification>>(&text)) {
            Ok(Ok(items)) => items,
            Ok(Err(_)) | Err(_) => Vec::new(),
        };
    let state: Shared = Arc::new(Mutex::new(State {
        config_path: config_dir.join("config.toml"),
        config: config::load("").expect("the defaults are valid"),
        problems: Vec::new(),
        history_path,
        notifications: Store::from_items(history),
        dnd: false,
        mutes: read(&state_dir.join("mutes.json"))
            .ok()
            .and_then(|text| serde_json::from_str(&text).ok())
            .unwrap_or_default(),
        mutes_path: state_dir.join("mutes.json"),
        bus: None,
        clipboard: Vec::new(),
        clip_images: Vec::new(),
        clip_watchers: Vec::new(),
        clip_mode: (false, false),
        secret: None,
        recent: read(&state_dir.join("recent.json"))
            .ok()
            .and_then(|text| serde_json::from_str(&text).ok())
            .unwrap_or_default(),
        recent_path: state_dir.join("recent.json"),
        espresso_path: state_dir.join("espresso.json"),
        system: None,
        controls: controls::Controls::default(),
        locked: Arc::new(tokio::sync::Notify::new()),
        themes: Arc::new(tokio::sync::Notify::new()),
        is_locked: false,
        undo: undo::History::default(),
        chars: chars::Chars::new(state_dir.join("characters.json")),
        dictionaries: Default::default(),
        translate: None,
        niri: niri::Niri::default(),
        displays: displays::Displays::default(),
        activity: activity::Activity::default(),
        services: services::Services::default(),
        edge: edge::Edge::default(),
        providers: providers::Providers::default(),
        rules: rules::Rules::default(),
        portal: portal::Portal::default(),
        inhibitors: session::Inhibitors::default(),
        phone: phone::Phone::default(),
        recording: capture::Recording::default(),
        portal_bus: None,
        activity_force: Default::default(),
    }));
    let (events, _) = broadcast::channel::<String>(64);
    reload(&state, &events).await;
    tokio::spawn(chars::refresh(state.clone()));
    dictionaries::clean();
    tokio::spawn(dictionaries::refresh(state.clone(), events.clone()));

    let (changed, mut on_change) = mpsc::unbounded_channel();
    let mut watcher = notify::recommended_watcher(move |res: notify::Result<notify::Event>| {
        // Reading the file raises access events too; reacting to those would loop.
        let changed_file = |ev: &notify::Event| {
            !ev.kind.is_access() && ev.paths.iter().any(|p| p.ends_with("config.toml"))
        };
        if res.is_ok_and(|ev| changed_file(&ev)) {
            let _ = changed.send(());
        }
    })
    .map_err(|e| e.to_string())?;
    // The directory, not the file: editors replace the file on save.
    watcher
        .watch(&config_dir, RecursiveMode::NonRecursive)
        .map_err(|e| format!("{}: {e}", config_dir.display()))?;
    tokio::spawn({
        let (state, events) = (state.clone(), events.clone());
        async move {
            while on_change.recv().await.is_some() {
                reload(&state, &events).await;
                tokio::spawn(chars::refresh(state.clone()));
                tokio::spawn(dictionaries::refresh(state.clone(), events.clone()));
            }
        }
    });

    if greeter::active() {
        // Restart and shut down go through logind; nothing else of a session is here.
        match zbus::Connection::system().await {
            Ok(bus) => state.lock().await.system = Some(bus),
            Err(e) => eprintln!("pocod: restart and shut down are off: system bus: {e}"),
        }
    } else {
        session_services(&state, &events).await;
    }

    loop {
        let (stream, _) = listener.accept().await.map_err(|e| e.to_string())?;
        tokio::spawn(client(stream, state.clone(), events.clone()));
    }
}

/// Everything a session's pocod runs besides the socket and the config.
async fn session_services(state: &Shared, events: &Events) {
    // Without the bus name poco runs on, just without notifications: another server
    // (noctalia, mako) holds it while you try poco next to it.
    match bus::serve(state.clone(), events.clone()).await {
        Ok(conn) => state.lock().await.bus = Some(conn),
        Err(e) => eprintln!("pocod: notifications are off: {e}"),
    }

    if safe() {
        post(
            &mut *state.lock().await,
            events,
            Notification {
                app: "poco".into(),
                icon: "dialog-information".into(),
                summary: "Safe start".into(),
                body: "poco runs with its defaults and without your overrides. Your files are untouched; log in again without shift to use them.".into(),
                urgency: 1,
                time: now(),
                unread: true,
                ..Default::default()
            },
        );
    }
    match portal::serve(state.clone(), events.clone()).await {
        Ok(conn) => state.lock().await.portal_bus = Some(conn),
        Err(e) => eprintln!("pocod: system dialogs are off: {e}"),
    }
    tokio::spawn(bus::watch_schedule(state.clone(), events.clone()));
    tokio::spawn(apply::watch(state.clone()));
    match zbus::Connection::system().await {
        Ok(bus) => {
            if let Err(e) = agent::register(&bus, state.clone(), events.clone()).await {
                eprintln!("pocod: Bluetooth pairing with a code is off: {e}");
            }
            state.lock().await.system = Some(bus);
        }
        Err(e) => eprintln!("pocod: the control center can't change anything: system bus: {e}"),
    }
    controls::restore_espresso(&mut *state.lock().await).await;
    session::apply_config(&mut *state.lock().await).await;
    tokio::spawn(controls::watch(state.clone(), events.clone()));
    tokio::spawn(controls::watch_headsets(state.clone(), events.clone()));
    let locked = state.lock().await.locked.clone();
    tokio::spawn(session::watch(state.clone(), events.clone(), locked));
    tokio::spawn(niri::watch(state.clone(), events.clone()));
    tokio::spawn(niri_config::watch(events.clone()));
    tokio::spawn(activity::watch(state.clone(), events.clone()));
    tokio::spawn(activity::watch_pressure(state.clone(), events.clone()));
    tokio::spawn(services::watch(state.clone(), events.clone()));
    tokio::spawn(edge::watch(state.clone(), events.clone()));
    tokio::spawn(providers::watch(state.clone(), events.clone()));
    tokio::spawn(rules::watch(state.clone(), events.clone()));
    tokio::spawn(overrides::watch());
    tokio::spawn(phone::watch(state.clone(), events.clone()));
}

/// `$XDG_*`, else `~/<fallback>`, with `poco` appended.
fn xdg_dir(var: &str, fallback: &str) -> Result<PathBuf, String> {
    let base = match std::env::var_os(var) {
        Some(dir) => PathBuf::from(dir),
        None => PathBuf::from(std::env::var_os("HOME").ok_or("HOME is not set")?).join(fallback),
    };
    Ok(base.join("poco"))
}

fn read(path: &Path) -> Result<String, String> {
    match std::fs::read_to_string(path) {
        Ok(text) => Ok(text),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(String::new()),
        Err(e) => Err(format!("{}: {e}", path.display())),
    }
}

/// A safe start: the login screen saw shift held and started the session with POCO_SAFE.
fn safe() -> bool {
    std::env::var_os("POCO_SAFE").is_some()
}

pub fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs())
}

/// Keeps the last good config when the file has problems, and tells every subscriber.
async fn reload(state: &Shared, events: &Events) {
    let mut st = state.lock().await;
    // Safe start (shift held at login): the defaults, whatever config.toml says.
    let text = if safe() {
        Ok(String::new())
    } else {
        read(&st.config_path)
    };
    let loaded = text
        .clone()
        .map_err(|e| vec![e])
        .and_then(|text| config::load(&text));
    let good = match loaded {
        Ok(mut config) => {
            rules::overlay(&mut config, &st.rules);
            greeter::share(&config);
            st.config = config;
            st.problems.clear();
            text.ok()
        }
        Err(problems) => {
            st.problems = problems;
            None
        }
    };
    for p in &st.problems {
        eprintln!("pocod: config: {p}");
    }
    edge::config(&mut st, events, good.as_deref());
    phone::apply_config(&mut st);
    controls::apply_config(&mut st, state, events);
    session::apply_config(&mut st).await;
    if st.config["clipboard"]["keep"] == false {
        st.clipboard.clear();
        st.clip_images.clear();
    }
    let max = st.config["clipboard"]["max"].as_u64().unwrap_or(100) as usize;
    st.clipboard.truncate(max);
    run::expire(&mut st);
    run::watchers(state, &mut st);
    st.themes.notify_one();
    let _ = events.send(config_event(&st).to_string());
}

fn config_event(st: &State) -> Value {
    json!({ "event": "config", "config": st.config, "problems": st.problems })
}

fn notifications_event(st: &State) -> Value {
    json!({ "event": "notifications", "items": st.notifications.items, "dnd": st.dnd, "mutes": st.mutes })
}

/// Adds a notification of pocod's own, shows it as a toast and returns its id.
pub fn post(st: &mut State, events: &Events, n: Notification) -> u32 {
    let id = st.notifications.add(n.clone(), 0);
    let _ = events.send(
        json!({ "event": "notification", "n": Notification { id, ..n }, "toast": true })
            .to_string(),
    );
    publish(st, events);
    id
}

/// Saves the history and sends it to every subscriber, after any change to it or to DND.
pub fn publish(st: &State, events: &Events) {
    let saved = serde_json::to_string(&st.notifications.items)
        .map_err(|e| e.to_string())
        .and_then(|text| std::fs::write(&st.history_path, text).map_err(|e| e.to_string()));
    if let Err(e) = saved {
        eprintln!("pocod: {}: {e}", st.history_path.display());
    }
    let _ = events.send(notifications_event(st).to_string());
}

async fn client(stream: UnixStream, state: Shared, events: Events) {
    let (read, mut write) = stream.into_split();
    let (out, mut outbox) = mpsc::unbounded_channel::<String>();
    tokio::spawn(async move {
        while let Some(mut line) = outbox.recv().await {
            line.push('\n');
            if write.write_all(line.as_bytes()).await.is_err() {
                break;
            }
        }
    });
    let mut lines = BufReader::new(read).lines();
    while let Ok(Some(line)) = lines.next_line().await {
        // Each request on its own task: a Bluetooth connect mustn't hold up a volume change.
        let (state, events, out) = (state.clone(), events.clone(), out.clone());
        tokio::spawn(async move {
            let reply = match serde_json::from_str::<Value>(&line) {
                Ok(req) => handle(req, &state, &events, &out).await,
                Err(e) => json!({ "error": format!("bad json: {e}") }),
            };
            let _ = out.send(reply.to_string());
        });
    }
}

async fn handle(
    req: Value,
    state: &Shared,
    events: &Events,
    out: &mpsc::UnboundedSender<String>,
) -> Value {
    let op = req["op"].as_str().unwrap_or_default();
    let step = undo::before(&req, state).await;
    let mut reply = match op {
        "undo" => {
            // `count` undoes that many at once, as a row of `> undo` does.
            let count = req["count"].as_u64().unwrap_or(1);
            let mut last = None;
            for _ in 0..count {
                let Some(step) = state.lock().await.undo.take(now()) else {
                    break;
                };
                for r in &step.undo {
                    let mut r = r.clone();
                    r["replay"] = true.into();
                    Box::pin(handle(r, state, events, out)).await;
                }
                last = Some(step.undone.clone());
                state.lock().await.undo.undone.push(step);
            }
            match last {
                Some(text) => {
                    let _ = events
                        .send(json!({ "event": "undone", "text": text, "redo": true }).to_string());
                    json!({ "ok": true })
                }
                None => json!({ "error": "Nothing to undo" }),
            }
        }
        "redo" => {
            let step = state.lock().await.undo.undone.pop();
            match step {
                Some(step) => {
                    let mut r = step.redo.clone();
                    r["redo"] = true.into();
                    r.as_object_mut().map(|o| o.remove("id"));
                    Box::pin(handle(r, state, events, out)).await;
                    let _ = events.send(
                        json!({ "event": "undone", "text": step.label, "redo": false }).to_string(),
                    );
                    json!({ "ok": true })
                }
                None => json!({ "error": "Nothing to redo" }),
            }
        }
        "undo.list" => state.lock().await.undo.list(now()),
        "notif.restore" => {
            let items: Vec<Notification> =
                serde_json::from_value(req["items"].clone()).unwrap_or_default();
            let mut st = state.lock().await;
            st.notifications.restore(items);
            publish(&st, events);
            json!({ "ok": true })
        }
        "subscribe" => {
            {
                let st = state.lock().await;
                let _ = out.send(config_event(&st).to_string());
                let _ = out.send(notifications_event(&st).to_string());
                let _ = out.send(controls::event(&st).to_string());
                let _ = out.send(st.niri.event().to_string());
                let _ = out.send(niri_config::event().to_string());
                let _ = out.send(displays::event(&st).to_string());
                let _ = out.send(activity::pressure_event(&st).to_string());
                let _ = out.send(providers::event(&st).to_string());
                let _ = out.send(dictionaries::event(&st).to_string());
                let _ = out.send(rules::event(&st).to_string());
                let _ = out.send(portal::casts_event(&st).to_string());
                let _ = out.send(st.phone.event().to_string());
                if !st.services.last.is_null() {
                    let l = &st.services.last;
                    let _ = out.send(json!({ "event": "services", "items": l["items"], "system": l["system"], "problems": l["problems"] }).to_string());
                }
                // A shell restarted under a lock screen must put it back up.
                if st.is_locked {
                    let _ = out.send(json!({ "event": "ui", "surface": "lock" }).to_string());
                }
            }
            let (mut rx, out) = (events.subscribe(), out.clone());
            tokio::spawn(async move {
                loop {
                    match rx.recv().await {
                        Ok(ev) => {
                            if out.send(ev).is_err() {
                                break;
                            }
                        }
                        Err(broadcast::error::RecvError::Lagged(_)) => {}
                        Err(broadcast::error::RecvError::Closed) => break,
                    }
                }
            });
            json!({ "ok": true })
        }
        "config.get" => {
            let st = state.lock().await;
            json!({ "config": st.config, "problems": st.problems })
        }
        "config.set" | "config.unset" => set(&req, state, events).await,
        "portal.reply" => portal::reply(state, &req).await,
        "portal.stop" => {
            portal::stop_cast(state, events, req["id"].as_str().unwrap_or_default()).await
        }
        "portal.allowed" => portal::allowed(state).await,
        "portal.revoke" => portal::revoke(state, &req).await,
        "config.where" => {
            let path = state.lock().await.config_path.clone();
            let line = read(&path)
                .ok()
                .and_then(|text| config::line_of(&text, req["key"].as_str().unwrap_or_default()));
            json!({ "file": path, "line": line })
        }
        "ui" => {
            if events.receiver_count() == 0 {
                json!({ "error": "the shell isn't running" })
            } else {
                let mut ev = req.clone();
                ev["event"] = "ui".into();
                if let Some(ev) = ev.as_object_mut() {
                    ev.remove("id");
                    ev.remove("op");
                }
                let _ = events.send(ev.to_string());
                json!({ "ok": true })
            }
        }
        "notif.action" | "notif.dismiss" | "notif.remove" => {
            let Some(id) = req["n"].as_u64().and_then(|id| u32::try_from(id).ok()) else {
                return with_id(
                    json!({ "error": format!("{op} needs n, the notification id") }),
                    &req,
                );
            };
            let key = req["key"].as_str().unwrap_or("default");
            if key.starts_with("espresso.") {
                controls::action(key, &mut *state.lock().await, events).await;
            } else if key.starts_with("activity.") {
                let (key, state, events) = (key.to_string(), state.clone(), events.clone());
                tokio::spawn(async move { activity::action(&key, id, &state, &events).await });
            } else if key.starts_with("edge.") {
                let (key, state, events) = (key.to_string(), state.clone(), events.clone());
                tokio::spawn(async move { edge::action(&key, id, &state, &events).await });
            } else if key.starts_with("services.") {
                let (key, state, events) = (key.to_string(), state.clone(), events.clone());
                tokio::spawn(async move { services::action(&key, &state, &events).await });
            } else if key.starts_with("chars.") {
                chars::action(key, state, events).await;
            } else if key == "providers.logs" {
                let _ = events.send(
                    json!({ "event": "ui", "surface": "settings", "section": "Providers" })
                        .to_string(),
                );
            } else if key.starts_with("permanent.") {
                let (key, state, events) = (key.to_string(), state.clone(), events.clone());
                tokio::spawn(async move { permanent::action(&key, &state, &events).await });
            }
            // Tether's Copy Code: pocod copies it as a secret instead of Tether, which would
            // copy it as plain text into clipboard history.
            if key == "copy-code" {
                phone::copy_code(state).await;
                bus::close(state, events, "notif.dismiss", id, "").await;
                return with_id(json!({ "ok": true }), &req);
            }
            bus::close(state, events, op, id, key).await;
            json!({ "ok": true })
        }
        "notif.reply" => {
            let Some(id) = req["n"].as_u64().and_then(|id| u32::try_from(id).ok()) else {
                return with_id(json!({ "error": "notif.reply needs n and text" }), &req);
            };
            bus::reply(state, events, id, req["text"].as_str().unwrap_or_default()).await;
            json!({ "ok": true })
        }
        "notif.read" => {
            let mut st = state.lock().await;
            for n in &mut st.notifications.items {
                n.unread = false;
            }
            publish(&st, events);
            json!({ "ok": true })
        }
        "notif.clear" => {
            let ids: Vec<u32> = state
                .lock()
                .await
                .notifications
                .items
                .iter()
                .map(|n| n.id)
                .collect();
            for id in ids {
                bus::close(state, events, "notif.remove", id, "").await;
            }
            json!({ "ok": true })
        }
        "launch" => {
            let argv: Vec<String> = req["argv"]
                .as_array()
                .map(|a| {
                    a.iter()
                        .filter_map(|v| v.as_str().map(String::from))
                        .collect()
                })
                .unwrap_or_default();
            match run::launch(&argv).await {
                Ok(()) => json!({ "ok": true }),
                Err(e) => json!({ "error": e }),
            }
        }
        "calc" => match run::calc(req["expr"].as_str().unwrap_or_default()).await {
            Ok(answer) => json!({ "answer": answer }),
            Err(e) => json!({ "error": e }),
        },
        "translate" | "translate.languages" => {
            let url = state.lock().await.config["translate"]["url"]
                .as_str()
                .unwrap_or_default()
                .to_string();
            if url.is_empty() {
                json!({ "disabled": "translate", "why": "Translate needs a LibreTranslate server: add it in Settings › Providers › Translate" })
            } else if op == "translate.languages" {
                match run::languages(&url).await {
                    Ok(languages) => json!({ "languages": languages }),
                    Err(e) => json!({ "error": e }),
                }
            } else {
                let text = req["text"].as_str().unwrap_or_default();
                let given = |k: &str| req[k].as_str().filter(|v| !v.is_empty());
                // A server that serves one request at a time would queue every pause in typing
                // behind the one before: the newer request stops the older, and curl with it.
                let (stop, mut stopped) = tokio::sync::oneshot::channel();
                if let Some(old) = state.lock().await.translate.replace(stop) {
                    let _ = old.send(());
                }
                tokio::select! {
                    done = run::translate(&url, text, given("from"), given("to")) => match done {
                        Ok(answer) => answer,
                        Err(e) => json!({ "error": e }),
                    },
                    Ok(()) = &mut stopped => json!({ "cancelled": true }),
                }
            }
        }
        "type" => {
            let text = req["text"].as_str().unwrap_or_default();
            match chars::wtype(text).await {
                Ok(()) => json!({ "ok": true }),
                Err(e) => {
                    eprintln!("pocod: {e}; copied instead");
                    match run::copy(text).await {
                        Ok(()) => json!({ "ok": true, "copied": true }),
                        Err(e) => json!({ "error": e }),
                    }
                }
            }
        }
        "clip.list" => {
            json!({ "items": state.lock().await.clipboard.iter().map(|c| &c.text).collect::<Vec<_>>() })
        }
        "clip.images" => json!({ "items": state.lock().await.clip_images.iter().map(|i| json!({
            "id": i.id, "mime": i.mime, "path": i.path, "bytes": i.bytes, "time": i.time,
        })).collect::<Vec<_>>() }),
        "clip.clear" => {
            let mut st = state.lock().await;
            st.clipboard.clear();
            st.clip_images.clear();
            json!({ "ok": true })
        }
        "clip.copy_image" => {
            let found = state
                .lock()
                .await
                .clip_images
                .iter()
                .find(|i| i.id == req["image"])
                .map(|i| (i.path.clone(), i.mime.clone()));
            match found {
                None => json!({ "error": "That image is gone" }),
                Some((path, mime)) => match run::copy_image(&path, &mime).await {
                    Ok(()) => json!({ "ok": true }),
                    Err(e) => json!({ "error": e }),
                },
            }
        }
        "clip.copy" => match run::copy(req["text"].as_str().unwrap_or_default()).await {
            Ok(()) => json!({ "ok": true }),
            Err(e) => json!({ "error": e }),
        },
        "version" => json!({ "version": env!("CARGO_PKG_VERSION") }),
        "recent.list" => json!({ "items": state.lock().await.recent }),
        "recent.clear" => {
            let mut st = state.lock().await;
            st.recent.clear();
            let _ = std::fs::write(&st.recent_path, "[]");
            json!({ "ok": true })
        }
        "recent.add" => {
            let Some(key) = req["item"]["key"].as_str().map(String::from) else {
                return with_id(json!({ "error": "recent.add needs item with a key" }), &req);
            };
            let mut st = state.lock().await;
            remember(&mut st.recent, req["item"].clone(), RECENT_MAX, |old, _| {
                old["key"] == key.as_str()
            });
            let saved = serde_json::to_string(&st.recent)
                .map_err(|e| e.to_string())
                .and_then(|text| std::fs::write(&st.recent_path, text).map_err(|e| e.to_string()));
            match saved {
                Ok(()) => json!({ "ok": true }),
                Err(e) => json!({ "error": format!("{}: {e}", st.recent_path.display()) }),
            }
        }
        "notif.mute" | "notif.unmute" => {
            let Some(app) = req["app"].as_str().filter(|a| !a.is_empty()) else {
                return with_id(json!({ "error": format!("{op} needs app") }), &req);
            };
            let who = req["who"].as_str().unwrap_or_default();
            let mut st = state.lock().await;
            let t = now();
            st.mutes
                .retain(|m| !(m.app == app && m.who == who) && (m.until == 0 || m.until > t));
            if op == "notif.mute" {
                st.mutes.push(Mute {
                    app: app.into(),
                    who: who.into(),
                    until: req["until"].as_u64().unwrap_or(0),
                });
            }
            let saved = serde_json::to_string(&st.mutes)
                .map_err(|e| e.to_string())
                .and_then(|text| std::fs::write(&st.mutes_path, text).map_err(|e| e.to_string()));
            if let Err(e) = saved {
                eprintln!("pocod: {}: {e}", st.mutes_path.display());
            }
            publish(&st, events);
            json!({ "ok": true })
        }
        "edge.headset" => {
            edge::headset(&mut *state.lock().await, events, &req);
            json!({ "ok": true })
        }
        "dnd.set" | "dnd.toggle" => {
            let mut st = state.lock().await;
            st.dnd = match req["on"].as_bool() {
                Some(on) if op == "dnd.set" => on,
                _ => !st.dnd,
            };
            publish(&st, events);
            json!({ "ok": true, "dnd": st.dnd })
        }
        _ => {
            let locked = state.lock().await.locked.clone();
            if let Some(reply) = session::handle(op, &req, state, events, &locked).await {
                reply
            } else if let Some(reply) = controls::handle(op, &req, state, events).await {
                reply
            } else if let Some(reply) = permanent::handle(op, &req, state, events).await {
                reply
            } else if let Some(reply) = chars::handle(op, &req, state, events).await {
                reply
            } else if let Some(reply) = dictionaries::handle(op, &req, state, events).await {
                reply
            } else if let Some(reply) = niri::handle(op, &req).await {
                reply
            } else if let Some(reply) = apps::handle(op, &req) {
                reply
            } else if let Some(reply) = backup::handle(op, state, events).await {
                reply
            } else if let Some(reply) = locale::handle(op, &req, state).await {
                reply
            } else if let Some(reply) = niri_config::handle(op, &req, events).await {
                reply
            } else if let Some(reply) = displays::handle(op, &req, state, events).await {
                reply
            } else if let Some(reply) = keys::handle(op, &req, state, events).await {
                reply
            } else if let Some(reply) = activity::handle(op, &req, state, events).await {
                reply
            } else if let Some(reply) = services::handle(op, &req, state, events).await {
                reply
            } else if let Some(reply) = providers::handle(op, &req, state, events).await {
                reply
            } else if let Some(reply) = rules::handle(op).await {
                reply
            } else if let Some(reply) = overrides::handle(op, &req).await {
                reply
            } else if let Some(reply) = capture::handle(op, &req, state, events).await {
                reply
            } else if let Some(reply) = headset::handle(op, &req).await {
                reply
            } else if let Some(reply) = phone::handle(op, &req, state, events).await {
                reply
            } else if let Some(reply) = accounts::handle(op, &req).await {
                reply
            } else if let Some(reply) = greeter::handle(op, &req) {
                reply
            } else {
                disabled(op).unwrap_or_else(|| json!({ "error": format!("unknown op {op:?}") }))
            }
        }
    };
    if let Some(step) = step
        && reply.get("error").is_none()
        && reply.get("disabled").is_none()
    {
        state.lock().await.undo.record(step);
    }
    with_id(reply.take(), &req)
}

fn with_id(mut reply: Value, req: &Value) -> Value {
    if !req["id"].is_null() {
        reply["id"] = req["id"].clone();
    }
    reply
}

async fn set(req: &Value, state: &Shared, events: &Events) -> Value {
    if safe() {
        return json!({ "error": "Safe start: settings aren't saved until you log in again" });
    }
    let Some(key) = req["key"].as_str() else {
        return json!({ "error": "config.set and config.unset need a key" });
    };
    let path = state.lock().await.config_path.clone();
    let written = read(&path)
        .map_err(|e| vec![e])
        .and_then(|text| {
            if req["op"] == "config.unset" {
                config::unset(&text, key)
            } else {
                config::set(&text, key, &req["value"])
            }
        })
        .and_then(|text| {
            std::fs::write(&path, text).map_err(|e| vec![format!("{}: {e}", path.display())])
        });
    match written {
        Ok(()) => {
            reload(state, events).await;
            json!({ "ok": true })
        }
        Err(problems) => json!({ "error": problems.join("; "), "problems": problems }),
    }
}
