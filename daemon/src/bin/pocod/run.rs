//! What the palette runs: apps, the calculator and the clipboard.

use crate::Shared;
use crate::State;
use pocod::{Clip, image_line, prune_expired, remember};
use serde_json::{Value, json};
use std::{
    path::{Path, PathBuf},
    process::Stdio,
};
use tokio::{
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
    net::UnixStream,
    process::Command,
    time::{Duration, timeout},
};

/// How long a copied secret stays on the clipboard (board HContinuity).
const SECRET_KEPT: Duration = Duration::from_secs(60);

/// Starts `argv` as niri's child, so it gets niri's environment and activation token.
/// Without niri (the headless checks), it starts as pocod's. A bare program name is looked up
/// on pocod's PATH first, which holds the tools pocod's package brings (satty, xdg-open);
/// niri's PATH may not.
pub async fn launch(argv: &[String]) -> Result<(), String> {
    let Some(name) = argv.first() else {
        return Err("launch needs argv".into());
    };
    let found = on_path(name);
    let program = found.as_deref().unwrap_or(name);
    let argv: Vec<String> = std::iter::once(program.to_string())
        .chain(argv[1..].iter().cloned())
        .collect();
    let Some(sock) = std::env::var_os("NIRI_SOCKET") else {
        return Command::new(program)
            .args(&argv[1..])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .process_group(0)
            .spawn()
            .map(drop)
            .map_err(|e| format!("{program}: {e}"));
    };
    let stream = UnixStream::connect(&sock)
        .await
        .map_err(|e| format!("niri: {e}"))?;
    let (read, mut write) = stream.into_split();
    let req = json!({ "Action": { "Spawn": { "command": argv } } });
    write
        .write_all(format!("{req}\n").as_bytes())
        .await
        .map_err(|e| format!("niri: {e}"))?;
    let mut line = String::new();
    BufReader::new(read)
        .read_line(&mut line)
        .await
        .map_err(|e| format!("niri: {e}"))?;
    match serde_json::from_str::<Value>(&line) {
        Ok(reply) if reply.get("Ok").is_some() => Ok(()),
        _ => Err(format!("niri: {}", line.trim())),
    }
}

/// `qalc -t`: units, currencies and plain arithmetic, answered in one line, in metric units
/// and euros unless you name a unit with `to`. qalc already turns feet into metres and °F
/// into °C; for what it leaves odd, a second call converts its answer.
/// `name`'s full path on pocod's PATH, unless it is a path already.
fn on_path(name: &str) -> Option<String> {
    if name.contains('/') {
        return None;
    }
    std::env::split_paths(&std::env::var_os("PATH")?)
        .map(|dir| dir.join(name))
        .find(|p| p.is_file())
        .map(|p| p.to_string_lossy().into_owned())
}

pub async fn calc(expr: &str) -> Result<String, String> {
    let answer = qalc(expr).await?;
    match better_unit(expr, &answer) {
        Some(unit) => Ok(qalc(&format!("{answer} to {unit}")).await.unwrap_or(answer)),
        None => Ok(answer),
    }
}

/// The unit an answer reads better in than qalc's own: litres rather than mm³, km/h rather
/// than m/s, one unit rather than "5 ft + 3 in". None when you asked for a unit yourself;
/// " in " is no such ask, since qalc reads it as inches.
fn better_unit(expr: &str, answer: &str) -> Option<&'static str> {
    if [" to ", "->", "→"].iter().any(|ask| expr.contains(ask)) {
        None
    } else if answer.ends_with("m³") {
        Some("L")
    } else if answer.ends_with("m/s") && !expr.contains("m/s") {
        Some("km/h")
    } else if answer.contains(" + ") {
        Some("optimal")
    } else {
        None
    }
}

async fn qalc(expr: &str) -> Result<String, String> {
    let run = Command::new("qalc")
        .args(["-t", "-set", "default currency EUR"])
        .arg(expr)
        .kill_on_drop(true)
        .output();
    let out = timeout(Duration::from_secs(2), run)
        .await
        .map_err(|_| "qalc took longer than 2 s".to_string())?
        .map_err(|e| format!("qalc: {e}"))?;
    let answer = String::from_utf8_lossy(&out.stdout).trim().to_string();
    if out.status.success() && !answer.is_empty() {
        Ok(answer)
    } else {
        Err(format!("qalc can't read {expr:?}"))
    }
}

/// Where text goes when you chose nothing: English, or Italian for English text.
fn default_target(detected: &str) -> &'static str {
    if detected == "en" { "it" } else { "en" }
}

/// `host` of a server address.
pub fn host(url: &str) -> &str {
    let rest = url.split_once("://").map_or(url, |(_, rest)| rest);
    rest.split('/').next().unwrap_or(rest)
}

/// What curl said, in poco's words: the host when it couldn't be reached or took too long,
/// else its last line (a certificate problem, an HTTP error).
pub fn curl_error(out: &std::process::Output, host: &str) -> String {
    match out.status.code() {
        Some(28) => format!("{host} took too long to answer"),
        // 6 resolve, 7 connect, 35 and 56 network.
        Some(6 | 7 | 35 | 56) => format!("Couldn't reach {host}"),
        _ => String::from_utf8_lossy(&out.stderr)
            .lines()
            .last()
            .unwrap_or("curl failed")
            .to_string(),
    }
}

/// One call to a LibreTranslate server: its reply, or its error text.
async fn libretranslate(
    url: &str,
    text: &str,
    source: &str,
    target: &str,
) -> Result<Value, String> {
    let host = host(url);
    // A long text can take a server well past 15 s. The wait costs nothing: a newer request
    // stops this one.
    let mut child = Command::new("curl")
        .args([
            "-sS",
            "--max-time",
            "120",
            "-H",
            "Content-Type: application/json",
            "--data-binary",
            "@-",
        ])
        .arg(format!("{}/translate", url.trim_end_matches('/')))
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true)
        .spawn()
        .map_err(|e| format!("curl: {e}"))?;
    let body = json!({ "q": text, "source": source, "target": target, "format": "text", "alternatives": 2 });
    let mut stdin = child.stdin.take().expect("stdin is piped");
    stdin
        .write_all(body.to_string().as_bytes())
        .await
        .map_err(|e| format!("curl: {e}"))?;
    drop(stdin);
    let out = child
        .wait_with_output()
        .await
        .map_err(|e| format!("curl: {e}"))?;
    if !out.status.success() {
        return Err(curl_error(&out, host));
    }
    let reply: Value = serde_json::from_slice(&out.stdout)
        .map_err(|_| format!("{host} didn't answer like LibreTranslate"))?;
    match reply["error"].as_str() {
        Some(error) => Err(error.to_string()),
        None => Ok(reply),
    }
}

/// Translates `text` on a LibreTranslate server. Without `from` it detects the language;
/// `to` is the target you chose, English without one. Text already in that language goes to
/// the default target instead, unless `from` says what the text is.
pub async fn translate(
    url: &str,
    text: &str,
    from: Option<&str>,
    to: Option<&str>,
) -> Result<Value, String> {
    let mut target = to.unwrap_or("en").to_string();
    let mut reply = libretranslate(url, text, from.unwrap_or("auto"), &target).await?;
    let source = from
        .map(String::from)
        .or_else(|| {
            reply["detectedLanguage"]["language"]
                .as_str()
                .map(String::from)
        })
        .unwrap_or_default();
    if from.is_none() && source == target {
        target = default_target(&source).to_string();
        reply = libretranslate(url, text, &source, &target).await?;
    }
    let translated = reply["translatedText"]
        .as_str()
        .unwrap_or_default()
        .to_string();
    let alternatives: Vec<&str> = reply["alternatives"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .filter(|a| *a != translated)
        .collect();
    Ok(json!({
        "text": translated,
        "from": source,
        "to": target,
        "detected": from.is_none(),
        "alternatives": alternatives,
        "host": host(url),
    }))
}

/// What the server translates: `[{code, name, targets}]`, from its `/languages`.
pub async fn languages(url: &str) -> Result<Value, String> {
    let host = host(url);
    let out = Command::new("curl")
        .args(["-sS", "--max-time", "15"])
        .arg(format!("{}/languages", url.trim_end_matches('/')))
        .stderr(Stdio::piped())
        .kill_on_drop(true)
        .output()
        .await
        .map_err(|e| format!("curl: {e}"))?;
    if !out.status.success() {
        return Err(curl_error(&out, host));
    }
    let list: Vec<Value> = serde_json::from_slice(&out.stdout)
        .map_err(|_| format!("{host} didn't answer like LibreTranslate"))?;
    Ok(json!(
        list.iter()
            .map(|l| json!({ "code": l["code"], "name": l["name"], "targets": l["targets"] }))
            .collect::<Vec<_>>()
    ))
}

/// Whether clipboard history keeps a copy tagged `tag` (`S` when a password manager marked it
/// secret, `T` otherwise) under `[clipboard]`.
fn keeps_copy(config: &Value, tag: u8) -> bool {
    let c = &config["clipboard"];
    c["keep"] == true && (tag != b'S' || c["skip_secrets"] == false)
}

/// Images kept in memory, newest first, and the most one may weigh.
const IMAGES_MAX: usize = 20;
const IMAGE_BYTES_MAX: u64 = 20 * 1024 * 1024;

/// A copied picture. It lives in a file under `$XDG_RUNTIME_DIR` (a tmpfs, so it never reaches
/// the disk), which the entry deletes when it is dropped.
pub struct ClipImage {
    pub id: u64,
    pub mime: String,
    pub path: PathBuf,
    pub bytes: u64,
    pub time: u64,
}

impl Drop for ClipImage {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.path);
    }
}

/// Keeps the text copied anywhere, newest first, in memory only: copied passwords never
/// reach the disk, and what a password manager marks as secret is kept only when
/// `clipboard.skip_secrets` is off. `primary` follows the middle-click selection instead.
async fn watch_text(state: Shared, primary: bool) {
    let keep = r#"if wl-paste --list-types | grep -qx x-kde-passwordManagerHint; then printf S; else printf T; fi; cat; printf '\0'"#;
    let mut command = Command::new("wl-paste");
    if primary {
        command.arg("--primary");
    }
    let child = command
        .args(["--type", "text", "--watch", "sh", "-c", keep])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .kill_on_drop(true)
        .spawn();
    let mut child = match child {
        Ok(child) => child,
        Err(e) => return eprintln!("pocod: clipboard history is off: wl-paste: {e}"),
    };
    let mut out = BufReader::new(child.stdout.take().expect("stdout is piped"));
    loop {
        let mut entry = Vec::new();
        match out.read_until(0, &mut entry).await {
            Ok(0) | Err(_) => break,
            Ok(_) => {}
        }
        entry.pop();
        let Some((&tag, text)) = entry.split_first() else {
            continue;
        };
        let text = String::from_utf8_lossy(text).into_owned();
        let mut st = state.lock().await;
        if !text.trim().is_empty()
            && st.secret.as_deref() != Some(text.as_str())
            && keeps_copy(&st.config, tag)
        {
            let max = st.config["clipboard"]["max"].as_u64().unwrap_or(100) as usize;
            let clip = Clip {
                text,
                time: crate::now(),
            };
            remember(&mut st.clipboard, clip, max, |a, b| a.text == b.text);
        }
    }
    eprintln!("pocod: clipboard history stopped: wl-paste exited");
}

/// Keeps copied pictures. The watcher script writes each to a file and prints one text line,
/// so no binary goes through the pipe; a copy a password manager marked secret is skipped.
async fn watch_images(state: Shared) {
    let save = r#"cat >/dev/null; wl-paste --list-types | grep -qx x-kde-passwordManagerHint && exit 0; t=$(wl-paste --list-types | grep -m1 '^image/') || exit 0; f=$(mktemp -p "$XDG_RUNTIME_DIR" poco-clip.XXXXXX); wl-paste --type "$t" > "$f"; printf '%s %s\n' "$t" "$f""#;
    if let Some(dir) = std::env::var_os("XDG_RUNTIME_DIR")
        && let Ok(files) = std::fs::read_dir(dir)
    {
        for file in files.flatten() {
            if file.file_name().to_string_lossy().starts_with("poco-clip.") {
                let _ = std::fs::remove_file(file.path());
            }
        }
    }
    let child = Command::new("wl-paste")
        .args(["--watch", "sh", "-c", save])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .kill_on_drop(true)
        .spawn();
    let mut child = match child {
        Ok(child) => child,
        Err(e) => return eprintln!("pocod: clipboard images are off: wl-paste: {e}"),
    };
    let mut lines = BufReader::new(child.stdout.take().expect("stdout is piped")).lines();
    let mut next_id = 0;
    while let Ok(Some(line)) = lines.next_line().await {
        let Some((mime, path)) = image_line(&line) else {
            continue;
        };
        let bytes = std::fs::metadata(path).map_or(0, |m| m.len());
        let image = ClipImage {
            id: next_id,
            mime: mime.to_string(),
            path: PathBuf::from(path),
            bytes,
            time: crate::now(),
        };
        let mut st = state.lock().await;
        if bytes == 0 || bytes > IMAGE_BYTES_MAX || !keeps_images(&st.config) {
            continue;
        }
        next_id += 1;
        st.clip_images.insert(0, image);
        st.clip_images.truncate(IMAGES_MAX);
    }
    eprintln!("pocod: clipboard images stopped: wl-paste exited");
}

/// Whether clipboard history keeps pictures under `[clipboard]`.
fn keeps_images(config: &Value) -> bool {
    config["clipboard"]["keep"] == true && config["clipboard"]["images"] == true
}

/// Starts the clipboard watchers the config asks for, and restarts them when it changes which.
/// Dropping a task drops its `wl-paste`, which `kill_on_drop` ends.
pub fn watchers(state: &Shared, st: &mut State) {
    let want = (
        keeps_images(&st.config),
        st.config["clipboard"]["keep"] == true && st.config["clipboard"]["primary"] == "merged",
    );
    if !st.clip_watchers.is_empty() && st.clip_mode == want {
        return;
    }
    for task in st.clip_watchers.drain(..) {
        task.abort();
    }
    st.clip_mode = want;
    st.clip_watchers
        .push(tokio::spawn(watch_text(state.clone(), false)));
    if want.0 {
        st.clip_watchers
            .push(tokio::spawn(watch_images(state.clone())));
    } else {
        st.clip_images.clear();
    }
    if want.1 {
        st.clip_watchers
            .push(tokio::spawn(watch_text(state.clone(), true)));
    }
}

/// Drops what is older than `clipboard.expire`.
pub fn expire(st: &mut State) {
    let (now, after) = (
        crate::now(),
        st.config["clipboard"]["expire"].as_u64().unwrap_or(0),
    );
    prune_expired(&mut st.clipboard, now, after, |c| c.time);
    prune_expired(&mut st.clip_images, now, after, |i| i.time);
}

/// Puts a kept picture back on the clipboard.
pub async fn copy_image(path: &Path, mime: &str) -> Result<(), String> {
    let file = std::fs::File::open(path).map_err(|e| format!("{}: {e}", path.display()))?;
    Command::new("wl-copy")
        .args(["--type", mime])
        .stdin(Stdio::from(file))
        .status()
        .await
        .map_err(|e| format!("wl-copy: {e}"))
        .and_then(|s| {
            s.success()
                .then_some(())
                .ok_or_else(|| format!("wl-copy: {s}"))
        })
}

/// Copies a secret (a one-time code): clipboard history skips it, and a minute later the
/// clipboard is cleared if it still holds it.
pub async fn copy_secret(state: &Shared, text: &str) -> Result<(), String> {
    state.lock().await.secret = Some(text.to_string());
    copy(text).await?;
    let text = text.to_string();
    tokio::spawn(async move {
        tokio::time::sleep(SECRET_KEPT).await;
        let held = Command::new("wl-paste").arg("--no-newline").output().await;
        if held.is_ok_and(|out| out.stdout == text.as_bytes()) {
            let _ = Command::new("wl-copy").arg("--clear").status().await;
        }
    });
    Ok(())
}

pub async fn copy(text: &str) -> Result<(), String> {
    let mut child = Command::new("wl-copy")
        .stdin(Stdio::piped())
        .spawn()
        .map_err(|e| format!("wl-copy: {e}"))?;
    let mut stdin = child.stdin.take().expect("stdin is piped");
    stdin
        .write_all(text.as_bytes())
        .await
        .map_err(|e| format!("wl-copy: {e}"))?;
    drop(stdin);
    // wl-copy forks to serve the selection; the parent exits at once.
    child
        .wait()
        .await
        .map(drop)
        .map_err(|e| format!("wl-copy: {e}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn curl_names_the_host_it_could_not_reach_or_its_own_complaint() {
        use std::os::unix::process::ExitStatusExt;
        let out = |code: i32, stderr: &str| std::process::Output {
            status: std::process::ExitStatus::from_raw(code << 8),
            stdout: Vec::new(),
            stderr: stderr.as_bytes().to_vec(),
        };
        assert_eq!(
            curl_error(&out(28, ""), "tools.lan"),
            "tools.lan took too long to answer"
        );
        assert_eq!(
            curl_error(&out(7, ""), "tools.lan"),
            "Couldn't reach tools.lan"
        );
        assert_eq!(
            curl_error(
                &out(60, "curl: (60) SSL certificate problem\n"),
                "tools.lan"
            ),
            "curl: (60) SSL certificate problem"
        );
    }

    #[test]
    fn secrets_are_kept_only_when_asked_and_nothing_when_history_is_off() {
        let config = |text| pocod::config::load(text).unwrap();
        assert!(keeps_copy(&config(""), b'T'));
        assert!(!keeps_copy(&config(""), b'S'));
        assert!(keeps_copy(
            &config("[clipboard]\nskip_secrets = false\n"),
            b'S'
        ));
        assert!(!keeps_copy(&config("[clipboard]\nkeep = false\n"), b'T'));
    }

    #[test]
    fn english_text_goes_to_italian_and_any_other_to_english() {
        assert_eq!(default_target("en"), "it");
        assert_eq!(default_target("fr"), "en");
        assert_eq!(host("https://tools.lan:5000/x"), "tools.lan:5000");
    }

    #[test]
    fn an_answer_moves_to_the_unit_you_would_say_unless_you_named_one() {
        assert_eq!(better_unit("1 gallon", "3785411.784 mm³"), Some("L"));
        assert_eq!(better_unit("60 mph", "26.8224 m/s"), Some("km/h"));
        assert_eq!(better_unit("10 m/s", "10 m/s"), None);
        assert_eq!(better_unit("5 ft 3 in", "5 ft + 3 in"), Some("optimal"));
        assert_eq!(better_unit("1 gallon to mL", "3785.411784 mL"), None);
        assert_eq!(better_unit("1 gallon -> cm³", "3785.411784 cm³"), None);
        assert_eq!(better_unit("5 ft", "1.524 m"), None);
        assert_eq!(better_unit("10 USD", "€8.7889"), None);
    }
}
