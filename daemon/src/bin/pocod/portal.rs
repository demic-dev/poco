//! poco's backend for xdg-desktop-portal (board HPortals): `org.freedesktop.impl.portal.desktop.poco`
//! on the session bus. Each request shows a dialog in the shell (the `portal` event) and
//! waits for its answer (`portal.reply`). Screen casts go through niri's copy of Mutter's
//! ScreenCast API, as xdg-desktop-portal-gnome's do; niri has no remote input or global
//! shortcuts for a portal to use, so those two aren't offered.

use crate::{Events, Shared, now};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::path::PathBuf;
use tokio::sync::oneshot;
use zbus::{
    interface,
    object_server::{ObjectServer, SignalEmitter},
    zvariant::{ObjectPath, OwnedFd, OwnedObjectPath, OwnedValue, Value as Var},
};

const PATH: &str = "/org/freedesktop/portal/desktop";
/// Response codes of the portal API.
const OK: u32 = 0;
const CANCELLED: u32 = 1;
const ENDED: u32 = 2;
/// Folders a save dialog offers again.
const RECENT_FOLDERS: usize = 3;

type Opts = HashMap<String, OwnedValue>;
type Results = HashMap<String, OwnedValue>;

#[derive(Default)]
pub struct Portal {
    next: u64,
    pending: HashMap<u64, oneshot::Sender<Value>>,
    casts: HashMap<String, Cast>,
    prints: HashMap<u32, Value>,
    saved_in: Vec<String>,
}

#[derive(Default)]
struct Cast {
    app: String,
    types: u32,
    cursor: u32,
    what: String,
    mutter: Option<OwnedObjectPath>,
    dnd_before: Option<bool>,
}

fn ov<'a>(v: impl Into<Var<'a>>) -> OwnedValue {
    OwnedValue::try_from(v.into()).expect("plain values have no fds")
}

fn opt_str(o: &Opts, k: &str) -> Option<String> {
    o.get(k)
        .and_then(|v| v.downcast_ref::<&str>().ok())
        .map(String::from)
}

fn opt_bool(o: &Opts, k: &str) -> bool {
    o.get(k)
        .and_then(|v| v.downcast_ref::<bool>().ok())
        .unwrap_or(false)
}

fn opt_u32(o: &Opts, k: &str) -> Option<u32> {
    o.get(k).and_then(|v| v.downcast_ref::<u32>().ok())
}

/// A path the portal sends as bytes ending in a NUL.
fn opt_path(o: &Opts, k: &str) -> Option<String> {
    let v = o.get(k)?.try_clone().ok()?;
    let bytes = Vec::<u8>::try_from(v).ok()?;
    let s = String::from_utf8_lossy(&bytes)
        .trim_end_matches('\0')
        .to_string();
    (!s.is_empty()).then_some(s)
}

/// The globs each MIME type stands for, from shared-mime-info's globs2.
fn globs_of(mime: &str) -> Vec<String> {
    let dirs = std::env::var("XDG_DATA_DIRS").unwrap_or_default();
    let mut out = Vec::new();
    for d in dirs.split(':').chain(["/run/current-system/sw/share"]) {
        let Ok(text) = std::fs::read_to_string(PathBuf::from(d).join("mime/globs2")) else {
            continue;
        };
        for line in text.lines() {
            let mut f = line.splitn(3, ':');
            if let (Some(_), Some(m), Some(g)) = (f.next(), f.next(), f.next())
                && m == mime
                && !out.contains(&g.to_string())
            {
                out.push(g.to_string());
            }
        }
        if !out.is_empty() {
            break;
        }
    }
    out
}

/// The portal's filters, a(sa(us)), as `{name, globs}` with MIME types turned into globs.
fn filters(o: &Opts, k: &str) -> Vec<Value> {
    let Some(v) = o.get(k).and_then(|v| v.try_clone().ok()) else {
        return Vec::new();
    };
    let list = Vec::<(String, Vec<(u32, String)>)>::try_from(v).unwrap_or_default();
    list.into_iter()
        .map(|(name, rules)| {
            let globs: Vec<String> = rules
                .into_iter()
                .flat_map(|(kind, pat)| if kind == 0 { vec![pat] } else { globs_of(&pat) })
                .collect();
            json!({ "name": name, "globs": globs })
        })
        .collect()
}

fn current_filter(o: &Opts) -> Option<String> {
    let v = o.get("current_filter")?.try_clone().ok()?;
    <(String, Vec<(u32, String)>)>::try_from(v)
        .ok()
        .map(|(name, _)| name)
}

impl Portal {
    fn remember_folder(&mut self, folder: &str) {
        pocod::remember(
            &mut self.saved_in,
            folder.to_string(),
            RECENT_FOLDERS,
            |a, b| a == b,
        );
    }
}

/// Shows a dialog and waits for the shell's answer, or for the app to take the request back.
async fn ask(
    state: &Shared,
    events: &Events,
    server: &ObjectServer,
    handle: &ObjectPath<'_>,
    kind: &str,
    fields: Value,
) -> Value {
    if events.receiver_count() == 0 {
        return json!({ "response": ENDED });
    }
    let (id, rx) = register(state).await;
    let _ = server
        .at(
            handle,
            Request {
                state: state.clone(),
                events: events.clone(),
                id,
            },
        )
        .await;
    announce(events, id, kind, fields);
    let answer = rx.await.unwrap_or(json!({ "response": ENDED }));
    let _ = server.remove::<Request, _>(handle).await;
    answer
}

/// A dialog of pocod's own, with no app behind it: the shell shows it and the answer comes back.
pub async fn dialog(state: &Shared, events: &Events, kind: &str, fields: Value) -> Value {
    if events.receiver_count() == 0 {
        return json!({ "response": ENDED });
    }
    let (id, rx) = register(state).await;
    announce(events, id, kind, fields);
    rx.await.unwrap_or(json!({ "response": ENDED }))
}

async fn register(state: &Shared) -> (u64, oneshot::Receiver<Value>) {
    let (tx, rx) = oneshot::channel();
    let mut st = state.lock().await;
    st.portal.next += 1;
    let id = st.portal.next;
    st.portal.pending.insert(id, tx);
    (id, rx)
}

fn announce(events: &Events, id: u64, kind: &str, mut fields: Value) {
    fields["event"] = "portal".into();
    fields["kind"] = kind.into();
    fields["id"] = id.into();
    let _ = events.send(fields.to_string());
}

/// The shell answered a dialog.
pub async fn reply(state: &Shared, req: &Value) -> Value {
    let id = req["pid"].as_u64().unwrap_or_default();
    match state.lock().await.portal.pending.remove(&id) {
        Some(tx) => {
            let _ = tx.send(req.clone());
            json!({ "ok": true })
        }
        None => json!({ "error": "that dialog was already answered" }),
    }
}

fn response(a: &Value) -> u32 {
    a["response"]
        .as_u64()
        .and_then(|r| u32::try_from(r).ok())
        .unwrap_or(ENDED)
}

struct Request {
    state: Shared,
    events: Events,
    id: u64,
}

#[interface(name = "org.freedesktop.impl.portal.Request")]
impl Request {
    async fn close(&self) {
        if let Some(tx) = self.state.lock().await.portal.pending.remove(&self.id) {
            let _ = tx.send(json!({ "response": CANCELLED }));
        }
        let _ = self
            .events
            .send(json!({ "event": "portal.close", "id": self.id }).to_string());
    }
}

#[derive(Clone)]
struct Ctx {
    state: Shared,
    events: Events,
}

struct FileChooser(Ctx);

#[interface(name = "org.freedesktop.impl.portal.FileChooser")]
impl FileChooser {
    async fn open_file(
        &self,
        #[zbus(object_server)] server: &ObjectServer,
        handle: OwnedObjectPath,
        app_id: String,
        _parent_window: String,
        title: String,
        options: Opts,
    ) -> (u32, Results) {
        let fields = json!({
            "app": app_id, "title": title, "accept": opt_str(&options, "accept_label"),
            "multiple": opt_bool(&options, "multiple"), "directory": opt_bool(&options, "directory"),
            "filters": filters(&options, "filters"), "filter": current_filter(&options),
            "folder": opt_path(&options, "current_folder"),
        });
        let a = ask(
            &self.0.state,
            &self.0.events,
            server,
            &handle,
            "open",
            fields,
        )
        .await;
        files_result(&a)
    }

    async fn save_file(
        &self,
        #[zbus(object_server)] server: &ObjectServer,
        handle: OwnedObjectPath,
        app_id: String,
        _parent_window: String,
        title: String,
        options: Opts,
    ) -> (u32, Results) {
        let recent = self.0.state.lock().await.portal.saved_in.clone();
        let file = opt_path(&options, "current_file");
        let folder = opt_path(&options, "current_folder").or_else(|| {
            file.as_ref().and_then(|f| {
                std::path::Path::new(f)
                    .parent()
                    .map(|p| p.to_string_lossy().into_owned())
            })
        });
        let fields = json!({
            "app": app_id, "title": title, "accept": opt_str(&options, "accept_label"),
            "filters": filters(&options, "filters"), "filter": current_filter(&options),
            "folder": folder, "recent": recent,
            "name": opt_str(&options, "current_name").or_else(|| file.as_ref().and_then(|f| std::path::Path::new(f).file_name().map(|n| n.to_string_lossy().into_owned()))),
        });
        let a = ask(
            &self.0.state,
            &self.0.events,
            server,
            &handle,
            "save",
            fields,
        )
        .await;
        if let Some(folder) = a["folder"].as_str() {
            self.0.state.lock().await.portal.remember_folder(folder);
        }
        files_result(&a)
    }

    async fn save_files(
        &self,
        #[zbus(object_server)] server: &ObjectServer,
        handle: OwnedObjectPath,
        app_id: String,
        _parent_window: String,
        title: String,
        options: Opts,
    ) -> (u32, Results) {
        let fields = json!({ "app": app_id, "title": title, "accept": opt_str(&options, "accept_label"), "multiple": false, "directory": true, "filters": [], "folder": opt_path(&options, "current_folder") });
        let a = ask(
            &self.0.state,
            &self.0.events,
            server,
            &handle,
            "open",
            fields,
        )
        .await;
        let (code, mut results) = files_result(&a);
        // The app names the files; poco only chose the folder they go in.
        if let (OK, Some(dir)) = (code, a["uris"].get(0).and_then(Value::as_str)) {
            let names = options
                .get("files")
                .and_then(|v| v.try_clone().ok())
                .and_then(|v| Vec::<Vec<u8>>::try_from(v).ok())
                .unwrap_or_default();
            let uris: Vec<String> = names
                .iter()
                .map(|n| {
                    format!(
                        "{}/{}",
                        dir.trim_end_matches('/'),
                        String::from_utf8_lossy(n).trim_end_matches('\0')
                    )
                })
                .collect();
            results.insert("uris".into(), ov(uris));
        }
        (code, results)
    }
}

fn files_result(a: &Value) -> (u32, Results) {
    let code = response(a);
    let mut r = Results::new();
    if code == OK {
        let uris: Vec<String> = a["uris"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(Value::as_str)
            .map(String::from)
            .collect();
        r.insert("uris".into(), ov(uris));
    }
    (code, r)
}

struct AppChooser(Ctx);

#[interface(name = "org.freedesktop.impl.portal.AppChooser")]
impl AppChooser {
    async fn choose_application(
        &self,
        #[zbus(object_server)] server: &ObjectServer,
        handle: OwnedObjectPath,
        app_id: String,
        _parent_window: String,
        choices: Vec<String>,
        options: Opts,
    ) -> (u32, Results) {
        let fields = json!({
            "app": app_id, "choices": choices, "last": opt_str(&options, "last_choice"),
            "type": opt_str(&options, "content_type"), "uri": opt_str(&options, "uri"), "file": opt_str(&options, "filename"),
        });
        let a = ask(
            &self.0.state,
            &self.0.events,
            server,
            &handle,
            "apps",
            fields,
        )
        .await;
        let code = response(&a);
        let mut r = Results::new();
        if code == OK
            && let Some(choice) = a["choice"].as_str()
        {
            r.insert("choice".into(), ov(choice.to_string()));
            if a["always"] == true
                && let Some(mime) = opt_str(&options, "content_type")
            {
                let _ = crate::apps::set_mimes(&[&mime], &format!("{choice}.desktop"));
            }
        }
        (code, r)
    }

    async fn update_choices(&self, _handle: OwnedObjectPath, _choices: Vec<String>) {}
}

/// The permission store entry a dialog's answer lands in, for "Only this time".
fn store_entry(title: &str) -> Option<(&'static str, &'static str)> {
    let t = title.to_lowercase();
    if t.contains("camera") {
        Some(("devices", "camera"))
    } else if t.contains("microphone") {
        Some(("devices", "microphone"))
    } else if t.contains("location") {
        Some(("location", "location"))
    } else {
        None
    }
}

struct Access(Ctx);

#[interface(name = "org.freedesktop.impl.portal.Access")]
impl Access {
    #[allow(clippy::too_many_arguments)]
    async fn access_dialog(
        &self,
        #[zbus(object_server)] server: &ObjectServer,
        #[zbus(connection)] conn: &zbus::Connection,
        handle: OwnedObjectPath,
        app_id: String,
        _parent_window: String,
        title: String,
        subtitle: String,
        body: String,
        options: Opts,
    ) -> (u32, Results) {
        let choices = options
            .get("choices")
            .and_then(|v| v.try_clone().ok())
            .and_then(|v| Vec::<(String, String, Vec<(String, String)>, String)>::try_from(v).ok())
            .unwrap_or_default();
        let choices: Vec<Value> = choices.into_iter().map(|(id, label, opts, initial)| json!({ "id": id, "label": label, "options": opts, "initial": initial })).collect();
        let fields = json!({
            "app": app_id, "title": title, "subtitle": subtitle, "body": body, "choices": choices,
            "grant": opt_str(&options, "grant_label"), "deny": opt_str(&options, "deny_label"), "icon": opt_str(&options, "icon"),
        });
        let a = ask(
            &self.0.state,
            &self.0.events,
            server,
            &handle,
            "access",
            fields,
        )
        .await;
        let code = response(&a);
        let mut r = Results::new();
        let picked: Vec<(String, String)> = a["choices"]
            .as_object()
            .into_iter()
            .flatten()
            .map(|(k, v)| (k.clone(), v.as_str().unwrap_or_default().to_string()))
            .collect();
        r.insert("choices".into(), ov(picked));
        // ponytail: the portal stores a grant for good; "Only this time" takes it back from the
        // permission store a moment later, which only works for the entries store_entry knows.
        if code == OK
            && a["once"] == true
            && let Some((table, id)) = store_entry(&title)
        {
            let (conn, app) = (conn.clone(), app_id.clone());
            tokio::spawn(async move {
                tokio::time::sleep(std::time::Duration::from_secs(3)).await;
                let _ = conn
                    .call_method(
                        Some("org.freedesktop.impl.portal.PermissionStore"),
                        "/org/freedesktop/impl/portal/PermissionStore",
                        Some("org.freedesktop.impl.portal.PermissionStore"),
                        "DeletePermission",
                        &(table, id, app),
                    )
                    .await;
            });
        }
        (code, r)
    }
}

/// The user's name as /etc/passwd's comment field has it, and their login.
fn who() -> (String, String) {
    let user = std::env::var("USER").unwrap_or_default();
    let name = std::fs::read_to_string("/etc/passwd")
        .unwrap_or_default()
        .lines()
        .find(|l| l.split(':').next() == Some(user.as_str()))
        .and_then(|l| {
            l.split(':')
                .nth(4)
                .map(|g| g.split(',').next().unwrap_or_default().to_string())
        })
        .filter(|n| !n.is_empty())
        .unwrap_or_else(|| user.clone());
    (name, user)
}

fn face() -> Option<PathBuf> {
    let f = PathBuf::from(std::env::var_os("HOME")?).join(".face");
    f.exists().then_some(f)
}

struct Account(Ctx);

#[interface(name = "org.freedesktop.impl.portal.Account")]
impl Account {
    async fn get_user_information(
        &self,
        #[zbus(object_server)] server: &ObjectServer,
        handle: OwnedObjectPath,
        app_id: String,
        _window: String,
        options: Opts,
    ) -> (u32, Results) {
        let (name, user) = who();
        let host = std::fs::read_to_string("/proc/sys/kernel/hostname")
            .unwrap_or_default()
            .trim()
            .to_string();
        let picture = face().map(|f| f.to_string_lossy().into_owned());
        let fields = json!({ "app": app_id, "reason": opt_str(&options, "reason"), "name": name, "user": user, "host": host, "picture": picture });
        let a = ask(
            &self.0.state,
            &self.0.events,
            server,
            &handle,
            "account",
            fields,
        )
        .await;
        let code = response(&a);
        let mut r = Results::new();
        if code == OK {
            r.insert("id".into(), ov(user));
            r.insert("name".into(), ov(name));
            let image = if a["picture"] == true {
                picture.map(|p| format!("file://{p}")).unwrap_or_default()
            } else {
                String::new()
            };
            r.insert("image".into(), ov(image));
        }
        (code, r)
    }
}

fn autostart_file(app_id: &str) -> Option<PathBuf> {
    pocod::providers::dir().map(|d| {
        d.parent()
            .and_then(|p| p.parent())
            .map(|c| c.join("autostart").join(format!("{app_id}.desktop")))
            .unwrap_or_default()
    })
}

/// A command line as one Exec= value, each argument quoted.
fn exec_line(argv: &[String]) -> String {
    argv.iter()
        .map(|a| {
            format!(
                "\"{}\"",
                a.replace('\\', "\\\\")
                    .replace('"', "\\\"")
                    .replace('$', "\\$")
                    .replace('`', "\\`")
            )
        })
        .collect::<Vec<_>>()
        .join(" ")
}

struct Background(Ctx);

#[interface(name = "org.freedesktop.impl.portal.Background")]
impl Background {
    async fn get_app_state(&self) -> HashMap<String, OwnedValue> {
        let st = self.0.state.lock().await;
        let ev = st.niri.event();
        let mut apps: HashMap<String, OwnedValue> = HashMap::new();
        for w in ev["windows"].as_array().into_iter().flatten() {
            if let Some(id) = w["app_id"].as_str() {
                // 1 running, 2 active (focused).
                let s = if w["is_focused"] == true { 2u32 } else { 1u32 };
                let keep = apps
                    .get(id)
                    .and_then(|v| v.downcast_ref::<u32>().ok())
                    .unwrap_or(0);
                apps.insert(id.into(), ov(s.max(keep)));
            }
        }
        apps
    }

    async fn notify_background(
        &self,
        #[zbus(object_server)] server: &ObjectServer,
        handle: OwnedObjectPath,
        app_id: String,
        name: String,
    ) -> (u32, Results) {
        let a = ask(
            &self.0.state,
            &self.0.events,
            server,
            &handle,
            "background",
            json!({ "app": app_id, "name": name }),
        )
        .await;
        let code = response(&a);
        let mut r = Results::new();
        // 0 forbid, 1 allow.
        r.insert(
            "result".into(),
            ov(u32::from(code == OK && a["allow"] == true)),
        );
        (code, r)
    }

    async fn enable_autostart(
        &self,
        app_id: String,
        enable: bool,
        commandline: Vec<String>,
        _flags: u32,
    ) -> bool {
        let Some(file) = autostart_file(&app_id) else {
            return false;
        };
        if !enable {
            return std::fs::remove_file(&file).is_ok() || !file.exists();
        }
        let text = format!(
            "[Desktop Entry]\nType=Application\nName={app_id}\nExec={}\nX-Flatpak={app_id}\n",
            exec_line(&commandline)
        );
        file.parent()
            .is_some_and(|d| std::fs::create_dir_all(d).is_ok())
            && std::fs::write(&file, text).is_ok()
    }
}

/// CUPS's printers: name, whether it's ready, and which is the default.
async fn printers() -> (Vec<Value>, String) {
    let out = |args: &'static [&'static str]| async move {
        tokio::process::Command::new("lpstat")
            .args(args)
            .output()
            .await
            .map(|o| String::from_utf8_lossy(&o.stdout).into_owned())
            .unwrap_or_default()
    };
    let list: Vec<Value> = out(&["-p"])
        .await
        .lines()
        .filter_map(|l| l.strip_prefix("printer "))
        .map(|l| {
            let name = l.split_whitespace().next().unwrap_or_default();
            json!({ "name": name, "ready": l.contains("idle") || l.contains("printing"), "state": if l.contains("disabled") { "Off" } else if l.contains("printing") { "Printing" } else { "Ready" } })
        })
        .collect();
    let default = out(&["-d"])
        .await
        .rsplit(": ")
        .next()
        .unwrap_or_default()
        .trim()
        .to_string();
    (list, default)
}

struct Print(Ctx);

impl Print {
    async fn prepare(
        &self,
        server: &ObjectServer,
        handle: &ObjectPath<'_>,
        app_id: &str,
        title: &str,
    ) -> (u32, Value) {
        let (list, default) = printers().await;
        let a = ask(
            &self.0.state,
            &self.0.events,
            server,
            handle,
            "print",
            json!({ "app": app_id, "title": title, "printers": list, "default": default }),
        )
        .await;
        (response(&a), a)
    }
}

/// `lp`'s arguments for the dialog's answer.
fn lp_args(a: &Value) -> Vec<String> {
    let mut args = vec![
        "-d".into(),
        a["printer"].as_str().unwrap_or_default().into(),
        "-n".into(),
        a["copies"].as_u64().unwrap_or(1).to_string(),
    ];
    args.extend([
        "-o".into(),
        if a["duplex"] == true {
            "sides=two-sided-long-edge"
        } else {
            "sides=one-sided"
        }
        .into(),
    ]);
    args.extend([
        "-o".into(),
        if a["color"] == false {
            "print-color-mode=monochrome"
        } else {
            "print-color-mode=color"
        }
        .into(),
    ]);
    if let Some(paper) = a["paper"].as_str() {
        args.extend(["-o".into(), format!("media={paper}")]);
    }
    if a["landscape"] == true {
        args.extend(["-o".into(), "landscape".into()]);
    }
    if a["fit"] != false {
        args.extend(["-o".into(), "fit-to-page".into()]);
    }
    if let Some(r) = a["ranges"]
        .as_str()
        .filter(|r| !r.is_empty() && a["pages"] == "ranges")
    {
        args.extend(["-P".into(), r.replace('–', "-")]);
    }
    args
}

#[interface(name = "org.freedesktop.impl.portal.Print")]
impl Print {
    #[allow(clippy::too_many_arguments)]
    async fn prepare_print(
        &self,
        #[zbus(object_server)] server: &ObjectServer,
        handle: OwnedObjectPath,
        app_id: String,
        _parent_window: String,
        title: String,
        _settings: Opts,
        _page_setup: Opts,
        _options: Opts,
    ) -> (u32, Results) {
        let (code, a) = self.prepare(server, &handle, &app_id, &title).await;
        let mut r = Results::new();
        if code == OK {
            let token = u32::try_from(now() % u64::from(u32::MAX)).unwrap_or(1);
            self.0
                .state
                .lock()
                .await
                .portal
                .prints
                .insert(token, a.clone());
            let mut settings: HashMap<String, OwnedValue> = HashMap::new();
            settings.insert(
                "printer".into(),
                ov(a["printer"].as_str().unwrap_or_default().to_string()),
            );
            settings.insert(
                "n-copies".into(),
                ov(a["copies"].as_u64().unwrap_or(1).to_string()),
            );
            settings.insert(
                "use-color".into(),
                ov(if a["color"] == false { "no" } else { "yes" }.to_string()),
            );
            settings.insert(
                "duplex".into(),
                ov(if a["duplex"] == true {
                    "vertical"
                } else {
                    "simplex"
                }
                .to_string()),
            );
            settings.insert(
                "print-pages".into(),
                ov(if a["pages"] == "ranges" {
                    "ranges"
                } else {
                    "all"
                }
                .to_string()),
            );
            settings.insert(
                "page-ranges".into(),
                ov(a["ranges"].as_str().unwrap_or_default().to_string()),
            );
            r.insert("settings".into(), ov(settings));
            r.insert(
                "page-setup".into(),
                ov(HashMap::<String, OwnedValue>::new()),
            );
            r.insert("token".into(), ov(token));
        }
        (code, r)
    }

    #[allow(clippy::too_many_arguments)]
    async fn print(
        &self,
        #[zbus(object_server)] server: &ObjectServer,
        handle: OwnedObjectPath,
        app_id: String,
        _parent_window: String,
        title: String,
        fd: OwnedFd,
        options: Opts,
    ) -> (u32, Results) {
        let token = opt_u32(&options, "token");
        let known = match token {
            Some(t) => self.0.state.lock().await.portal.prints.remove(&t),
            None => None,
        };
        let a = match known {
            Some(a) => a,
            None => match self.prepare(server, &handle, &app_id, &title).await {
                (OK, a) => a,
                (code, _) => return (code, Results::new()),
            },
        };
        let file = std::env::temp_dir().join(format!("poco-print-{}.pdf", now()));
        let mut src = std::fs::File::from(std::os::fd::OwnedFd::from(fd));
        let copied =
            std::fs::File::create(&file).and_then(|mut dst| std::io::copy(&mut src, &mut dst));
        let printed = match copied {
            Ok(_) => tokio::process::Command::new("lp")
                .args(lp_args(&a))
                .arg(&file)
                .status()
                .await
                .is_ok_and(|s| s.success()),
            Err(_) => false,
        };
        let _ = std::fs::remove_file(&file);
        (if printed { OK } else { ENDED }, Results::new())
    }
}

/// A screen cast's session object, which the app closes to stop sharing.
struct Session {
    state: Shared,
    events: Events,
    handle: String,
}

#[interface(name = "org.freedesktop.impl.portal.Session")]
impl Session {
    async fn close(&self, #[zbus(connection)] conn: &zbus::Connection) {
        stop(&self.state, &self.events, conn, &self.handle, false).await;
    }

    #[zbus(signal)]
    async fn closed(emitter: &SignalEmitter<'_>) -> zbus::Result<()>;

    #[zbus(property, name = "version")]
    fn version(&self) -> u32 {
        1
    }
}

/// Ends a cast: Mutter's session stops, do not disturb goes back, and the app hears `Closed`
/// unless it asked for the end itself.
async fn stop(state: &Shared, events: &Events, conn: &zbus::Connection, handle: &str, tell: bool) {
    let cast = state.lock().await.portal.casts.remove(handle);
    let Some(cast) = cast else { return };
    if let Some(m) = cast.mutter {
        let _ = conn
            .call_method(
                Some("org.gnome.Mutter.ScreenCast"),
                m.as_str(),
                Some("org.gnome.Mutter.ScreenCast.Session"),
                "Stop",
                &(),
            )
            .await;
    }
    if let Some(dnd) = cast.dnd_before {
        let mut st = state.lock().await;
        st.dnd = dnd;
        crate::publish(&st, events);
    }
    if tell && let Ok(emitter) = SignalEmitter::new(conn, handle.to_string()) {
        let _ = Session::closed(&emitter).await;
    }
    let _ = conn.object_server().remove::<Session, _>(handle).await;
    publish_casts(state, events).await;
}

/// What is being shared now, for the strip: `{id, app, what}`.
pub fn casts_event(st: &crate::State) -> Value {
    let items: Vec<Value> = st
        .portal
        .casts
        .iter()
        .filter(|(_, c)| c.mutter.is_some())
        .map(|(h, c)| json!({ "id": h, "app": c.app, "what": c.what }))
        .collect();
    json!({ "event": "casts", "items": items })
}

async fn publish_casts(state: &Shared, events: &Events) {
    let _ = events.send(casts_event(&*state.lock().await).to_string());
}

struct ScreenCast(Ctx);

#[interface(name = "org.freedesktop.impl.portal.ScreenCast")]
impl ScreenCast {
    async fn create_session(
        &self,
        #[zbus(object_server)] server: &ObjectServer,
        _handle: OwnedObjectPath,
        session_handle: OwnedObjectPath,
        app_id: String,
        _options: Opts,
    ) -> (u32, Results) {
        let s = Session {
            state: self.0.state.clone(),
            events: self.0.events.clone(),
            handle: session_handle.to_string(),
        };
        if server.at(&session_handle, s).await.is_err() {
            return (ENDED, Results::new());
        }
        self.0.state.lock().await.portal.casts.insert(
            session_handle.to_string(),
            Cast {
                app: app_id,
                types: 3,
                cursor: 2,
                ..Default::default()
            },
        );
        (OK, Results::new())
    }

    async fn select_sources(
        &self,
        _handle: OwnedObjectPath,
        session_handle: OwnedObjectPath,
        _app_id: String,
        options: Opts,
    ) -> (u32, Results) {
        let mut st = self.0.state.lock().await;
        let Some(c) = st.portal.casts.get_mut(session_handle.as_str()) else {
            return (ENDED, Results::new());
        };
        c.types = opt_u32(&options, "types").unwrap_or(3);
        c.cursor = opt_u32(&options, "cursor_mode").unwrap_or(2);
        (OK, Results::new())
    }

    #[allow(clippy::too_many_arguments)]
    async fn start(
        &self,
        #[zbus(object_server)] server: &ObjectServer,
        #[zbus(connection)] conn: &zbus::Connection,
        handle: OwnedObjectPath,
        session_handle: OwnedObjectPath,
        app_id: String,
        _parent_window: String,
        _options: Opts,
    ) -> (u32, Results) {
        let (types, windows, outputs) = {
            let st = self.0.state.lock().await;
            let Some(c) = st.portal.casts.get(session_handle.as_str()) else {
                return (ENDED, Results::new());
            };
            let ev = st.niri.event();
            let outputs: Vec<Value> = st
                .niri
                .outputs
                .iter()
                .map(|(k, v)| json!({ "name": k, "label": v }))
                .collect();
            (c.types, ev["windows"].clone(), outputs)
        };
        let a = ask(
            &self.0.state,
            &self.0.events,
            server,
            &handle,
            "cast",
            json!({ "app": app_id, "types": types, "windows": windows, "outputs": outputs }),
        )
        .await;
        if response(&a) != OK {
            return (response(&a), Results::new());
        }
        match record(conn, &a).await {
            Ok((mutter, node, params, source)) => {
                let quiet = a["quiet"] == true;
                let mut st = self.0.state.lock().await;
                let dnd = st.dnd;
                if quiet {
                    st.dnd = true;
                    crate::publish(&st, &self.0.events);
                }
                if let Some(c) = st.portal.casts.get_mut(session_handle.as_str()) {
                    c.what = a["what"].as_str().unwrap_or("Screen shared").to_string();
                    c.mutter = Some(mutter.clone());
                    c.dnd_before = quiet.then_some(dnd);
                }
                drop(st);
                publish_casts(&self.0.state, &self.0.events).await;
                watch_end(
                    self.0.clone(),
                    conn.clone(),
                    mutter,
                    session_handle.to_string(),
                );
                let mut props: HashMap<String, OwnedValue> = params;
                props.insert("source_type".into(), ov(source));
                let mut r = Results::new();
                r.insert("streams".into(), ov(vec![(node, props)]));
                r.insert("persist_mode".into(), ov(0u32));
                (OK, r)
            }
            Err(e) => {
                eprintln!("pocod: screen cast: {e}");
                (ENDED, Results::new())
            }
        }
    }

    #[zbus(property, name = "AvailableSourceTypes")]
    fn available_source_types(&self) -> u32 {
        // Monitors and windows; niri has no virtual outputs for a region.
        1 | 2
    }

    #[zbus(property, name = "AvailableCursorModes")]
    fn available_cursor_modes(&self) -> u32 {
        // Hidden and embedded.
        1 | 2
    }

    #[zbus(property, name = "version")]
    fn version(&self) -> u32 {
        5
    }
}

/// Asks niri (Mutter's API) to record the chosen window or monitor and waits for its
/// PipeWire node: (Mutter's session, the node, the stream's position and size, 1 monitor or 2 window).
async fn record(
    conn: &zbus::Connection,
    a: &Value,
) -> Result<(OwnedObjectPath, u32, HashMap<String, OwnedValue>, u32), String> {
    let e = |e: zbus::Error| e.to_string();
    let reply = conn
        .call_method(
            Some("org.gnome.Mutter.ScreenCast"),
            "/org/gnome/Mutter/ScreenCast",
            Some("org.gnome.Mutter.ScreenCast"),
            "CreateSession",
            &(HashMap::<String, Var>::new(),),
        )
        .await
        .map_err(e)?;
    let session: OwnedObjectPath = reply.body().deserialize().map_err(e)?;
    let mut props: HashMap<&str, Var> = HashMap::new();
    props.insert(
        "cursor-mode",
        Var::from(if a["pointer"] == false { 0u32 } else { 1u32 }),
    );
    let (stream, source): (OwnedObjectPath, u32) = if let Some(id) = a["window"].as_u64() {
        props.insert("window-id", Var::from(id));
        let r = conn
            .call_method(
                Some("org.gnome.Mutter.ScreenCast"),
                session.as_str(),
                Some("org.gnome.Mutter.ScreenCast.Session"),
                "RecordWindow",
                &(props,),
            )
            .await
            .map_err(e)?;
        (r.body().deserialize().map_err(e)?, 2)
    } else {
        let name = a["output"].as_str().unwrap_or_default().to_string();
        let r = conn
            .call_method(
                Some("org.gnome.Mutter.ScreenCast"),
                session.as_str(),
                Some("org.gnome.Mutter.ScreenCast.Session"),
                "RecordMonitor",
                &(name, props),
            )
            .await
            .map_err(e)?;
        (r.body().deserialize().map_err(e)?, 1)
    };
    let proxy = zbus::Proxy::new(
        conn,
        "org.gnome.Mutter.ScreenCast",
        stream.as_str(),
        "org.gnome.Mutter.ScreenCast.Stream",
    )
    .await
    .map_err(e)?;
    let mut added = proxy
        .receive_signal("PipeWireStreamAdded")
        .await
        .map_err(e)?;
    conn.call_method(
        Some("org.gnome.Mutter.ScreenCast"),
        session.as_str(),
        Some("org.gnome.Mutter.ScreenCast.Session"),
        "Start",
        &(),
    )
    .await
    .map_err(e)?;
    use futures_util::StreamExt;
    let msg = tokio::time::timeout(std::time::Duration::from_secs(5), added.next())
        .await
        .map_err(|_| "niri sent no PipeWire stream".to_string())?
        .ok_or("niri closed the stream")?;
    let node: u32 = msg.body().deserialize().map_err(e)?;
    let params: HashMap<String, OwnedValue> =
        proxy.get_property("Parameters").await.unwrap_or_default();
    Ok((session, node, params, source))
}

/// When niri ends a cast itself (the window closed), the app and the strip hear it.
fn watch_end(ctx: Ctx, conn: zbus::Connection, mutter: OwnedObjectPath, handle: String) {
    tokio::spawn(async move {
        let Ok(proxy) = zbus::Proxy::new(
            &conn,
            "org.gnome.Mutter.ScreenCast",
            mutter.as_str(),
            "org.gnome.Mutter.ScreenCast.Session",
        )
        .await
        else {
            return;
        };
        let Ok(mut closed) = proxy.receive_signal("Closed").await else {
            return;
        };
        use futures_util::StreamExt;
        if closed.next().await.is_some() {
            stop(&ctx.state, &ctx.events, &conn, &handle, true).await;
        }
    });
}

/// The strip's Stop on a cast.
pub async fn stop_cast(state: &Shared, events: &Events, id: &str) -> Value {
    let conn = state.lock().await.portal_bus.clone();
    match conn {
        Some(conn) => {
            stop(state, events, &conn, id, true).await;
            json!({ "ok": true })
        }
        None => json!({ "error": "the portal isn't running" }),
    }
}

/// Apps allowed for good, from the permission store: camera, microphone, location, background.
pub async fn allowed(state: &Shared) -> Value {
    let Some(conn) = state.lock().await.portal_bus.clone() else {
        return json!({ "items": [] });
    };
    let mut items = Vec::new();
    for (table, id, what) in [
        ("devices", "camera", "Camera"),
        ("devices", "microphone", "Microphone"),
        ("location", "location", "Location"),
        ("background", "background", "Background"),
    ] {
        let Ok(reply) = conn
            .call_method(
                Some("org.freedesktop.impl.portal.PermissionStore"),
                "/org/freedesktop/impl/portal/PermissionStore",
                Some("org.freedesktop.impl.portal.PermissionStore"),
                "Lookup",
                &(table, id),
            )
            .await
        else {
            continue;
        };
        let Ok((perms, _)): Result<(HashMap<String, Vec<String>>, OwnedValue), _> =
            reply.body().deserialize()
        else {
            continue;
        };
        for (app, p) in perms {
            if p.first().is_some_and(|x| x == "yes") {
                items.push(json!({ "app": app, "what": what, "table": table, "id": id }));
            }
        }
    }
    json!({ "items": items })
}

pub async fn revoke(state: &Shared, req: &Value) -> Value {
    let Some(conn) = state.lock().await.portal_bus.clone() else {
        return json!({ "error": "the portal isn't running" });
    };
    let s = |k: &str| req[k].as_str().unwrap_or_default().to_string();
    match conn
        .call_method(
            Some("org.freedesktop.impl.portal.PermissionStore"),
            "/org/freedesktop/impl/portal/PermissionStore",
            Some("org.freedesktop.impl.portal.PermissionStore"),
            "DeletePermission",
            &(s("table"), s("id"), s("app")),
        )
        .await
    {
        Ok(_) => json!({ "ok": true }),
        Err(e) => json!({ "error": e.to_string() }),
    }
}

pub async fn serve(state: Shared, events: Events) -> zbus::Result<zbus::Connection> {
    let ctx = Ctx { state, events };
    zbus::connection::Builder::session()?
        .name("org.freedesktop.impl.portal.desktop.poco")?
        .serve_at(PATH, FileChooser(ctx.clone()))?
        .serve_at(PATH, AppChooser(ctx.clone()))?
        .serve_at(PATH, Access(ctx.clone()))?
        .serve_at(PATH, Account(ctx.clone()))?
        .serve_at(PATH, Background(ctx.clone()))?
        .serve_at(PATH, Print(ctx.clone()))?
        .serve_at(PATH, ScreenCast(ctx))?
        .build()
        .await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn print_options_become_lp_arguments() {
        let a = json!({ "printer": "Brother", "copies": 2, "duplex": true, "color": false, "pages": "ranges", "ranges": "1–3", "paper": "A4", "landscape": true, "fit": false });
        assert_eq!(
            lp_args(&a),
            [
                "-d",
                "Brother",
                "-n",
                "2",
                "-o",
                "sides=two-sided-long-edge",
                "-o",
                "print-color-mode=monochrome",
                "-o",
                "media=A4",
                "-o",
                "landscape",
                "-P",
                "1-3"
            ]
        );
    }

    #[test]
    fn an_autostart_line_quotes_every_argument() {
        assert_eq!(
            exec_line(&["flatpak".into(), "run".into(), "a b$c".into()]),
            r#""flatpak" "run" "a b\$c""#
        );
    }

    #[test]
    fn only_this_time_knows_the_camera_and_location() {
        assert_eq!(
            store_entry("Allow the camera?"),
            Some(("devices", "camera"))
        );
        assert_eq!(store_entry("Background"), None);
    }
}
