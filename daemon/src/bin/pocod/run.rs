//! What the palette runs: apps, the calculator and the clipboard.

use crate::Shared;
use pocod::remember;
use serde_json::{Value, json};
use std::process::Stdio;
use tokio::{
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
    net::UnixStream,
    process::Command,
    time::{Duration, timeout},
};

const CLIPBOARD_MAX: usize = 100;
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

/// Keeps the text copied anywhere, newest first, in memory only: copied passwords never
/// reach the disk, and what a password manager marks as secret is never kept at all.
pub async fn watch_clipboard(state: Shared) {
    let keep = r#"if wl-paste --list-types | grep -qx x-kde-passwordManagerHint; then cat >/dev/null; else cat; printf '\0'; fi"#;
    let child = Command::new("wl-paste")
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
        let text = String::from_utf8_lossy(&entry).into_owned();
        let mut st = state.lock().await;
        if !text.trim().is_empty() && st.secret.as_deref() != Some(text.as_str()) {
            remember(&mut st.clipboard, text, CLIPBOARD_MAX, |a, b| a == b);
        }
    }
    eprintln!("pocod: clipboard history stopped: wl-paste exited");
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
