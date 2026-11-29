//! pocod: serves JSON lines on $XDG_RUNTIME_DIR/poco.sock and owns poco's config.

use notify::{RecursiveMode, Watcher};
use pocod::{config, disabled, socket_path};
use serde_json::{Value, json};
use std::{path::PathBuf, sync::Arc};
use tokio::{
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
    net::{UnixListener, UnixStream},
    sync::{Mutex, broadcast, mpsc},
};

struct State {
    path: PathBuf,
    config: Value,
    problems: Vec<String>,
}

type Shared = Arc<Mutex<State>>;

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

    let dir = config_dir()?;
    std::fs::create_dir_all(&dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    let state: Shared = Arc::new(Mutex::new(State {
        path: dir.join("config.toml"),
        config: config::load("").expect("the defaults are valid"),
        problems: Vec::new(),
    }));
    let (events, _) = broadcast::channel::<String>(64);
    reload(&state, &events).await;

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
        .watch(&dir, RecursiveMode::NonRecursive)
        .map_err(|e| format!("{}: {e}", dir.display()))?;
    tokio::spawn({
        let (state, events) = (state.clone(), events.clone());
        async move {
            while on_change.recv().await.is_some() {
                reload(&state, &events).await;
            }
        }
    });

    loop {
        let (stream, _) = listener.accept().await.map_err(|e| e.to_string())?;
        tokio::spawn(client(stream, state.clone(), events.clone()));
    }
}

fn config_dir() -> Result<PathBuf, String> {
    let base = match std::env::var_os("XDG_CONFIG_HOME") {
        Some(dir) => PathBuf::from(dir),
        None => PathBuf::from(std::env::var_os("HOME").ok_or("HOME is not set")?).join(".config"),
    };
    Ok(base.join("poco"))
}

fn read(path: &PathBuf) -> Result<String, String> {
    match std::fs::read_to_string(path) {
        Ok(text) => Ok(text),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(String::new()),
        Err(e) => Err(format!("{}: {e}", path.display())),
    }
}

/// Keeps the last good config when the file has problems, and tells every subscriber.
async fn reload(state: &Shared, events: &broadcast::Sender<String>) {
    let mut st = state.lock().await;
    match read(&st.path)
        .map_err(|e| vec![e])
        .and_then(|text| config::load(&text))
    {
        Ok(config) => {
            st.config = config;
            st.problems.clear();
        }
        Err(problems) => st.problems = problems,
    }
    for p in &st.problems {
        eprintln!("pocod: config: {p}");
    }
    let _ = events.send(config_event(&st).to_string());
}

fn config_event(st: &State) -> Value {
    json!({ "event": "config", "config": st.config, "problems": st.problems })
}

async fn client(stream: UnixStream, state: Shared, events: broadcast::Sender<String>) {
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
        let reply = match serde_json::from_str::<Value>(&line) {
            Ok(req) => handle(req, &state, &events, &out).await,
            Err(e) => json!({ "error": format!("bad json: {e}") }),
        };
        let _ = out.send(reply.to_string());
    }
}

async fn handle(
    req: Value,
    state: &Shared,
    events: &broadcast::Sender<String>,
    out: &mpsc::UnboundedSender<String>,
) -> Value {
    let op = req["op"].as_str().unwrap_or_default();
    let mut reply = match op {
        "subscribe" => {
            let _ = out.send(config_event(&*state.lock().await).to_string());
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
        "config.set" => set(&req, state, events).await,
        "show" => {
            if events.receiver_count() == 0 {
                json!({ "error": "the shell isn't running" })
            } else {
                let mut ev = req.clone();
                ev["event"] = "show".into();
                if let Some(ev) = ev.as_object_mut() {
                    ev.remove("id");
                    ev.remove("op");
                }
                let _ = events.send(ev.to_string());
                json!({ "ok": true })
            }
        }
        _ => disabled(op).unwrap_or_else(|| json!({ "error": format!("unknown op {op:?}") })),
    };
    if !req["id"].is_null() {
        reply["id"] = req["id"].clone();
    }
    reply
}

async fn set(req: &Value, state: &Shared, events: &broadcast::Sender<String>) -> Value {
    let Some(key) = req["key"].as_str() else {
        return json!({ "error": "config.set needs key and value" });
    };
    let path = state.lock().await.path.clone();
    let written = read(&path)
        .map_err(|e| vec![e])
        .and_then(|text| config::set(&text, key, &req["value"]))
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
