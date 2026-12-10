//! Default apps (Settings › Default apps): the writer of `mimeapps.list` and
//! `xdg-terminals.list`, which `xdg-mime` would replace with plain files when they are links.

use pocod::mimeapps;
use serde_json::{Value, json};
use std::path::{Path, PathBuf};

/// The rows of the page, in the board's order, with the types each one sets. Terminal has
/// none: it lives in xdg-terminals.list.
const ROWS: &[(&str, &[&str])] = &[
    ("Terminal", &[]),
    (
        "Browser",
        &[
            "x-scheme-handler/http",
            "x-scheme-handler/https",
            "text/html",
        ],
    ),
    ("Files", &["inode/directory"]),
    ("Text editor", &["text/plain"]),
    ("Mail", &["x-scheme-handler/mailto"]),
    (
        "Images",
        &["image/png", "image/jpeg", "image/gif", "image/webp"],
    ),
    ("Video", &["video/mp4", "video/webm", "video/x-matroska"]),
    ("PDF", &["application/pdf"]),
];

fn config_home() -> PathBuf {
    std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|home| PathBuf::from(home).join(".config")))
        .unwrap_or_default()
}

fn mimeapps_path() -> PathBuf {
    config_home().join("mimeapps.list")
}

fn terminals_path() -> PathBuf {
    config_home().join("xdg-terminals.list")
}

/// The files Make permanent commits, when they are links out of the store.
pub fn files() -> Vec<PathBuf> {
    [mimeapps_path(), terminals_path()]
        .iter()
        .filter_map(|link| target(link).ok())
        .filter(|file| file.exists())
        .collect()
}

/// The file a write to `link` goes to, through links: renaming onto a link would replace it.
/// Why it can't be written otherwise.
fn target(link: &Path) -> Result<PathBuf, String> {
    let name = link.file_name().unwrap_or_default().to_string_lossy();
    let file = std::fs::canonicalize(link).unwrap_or_else(|_| link.to_path_buf());
    if file.starts_with("/nix/store") {
        return Err(format!(
            "{name} is in the Nix store: link it out of the store to change it here"
        ));
    }
    let dir = file.parent().unwrap_or(Path::new("."));
    if crate::niri_config::can_write(dir) {
        Ok(file)
    } else {
        Err(format!("{} can't be written to", dir.display()))
    }
}

fn read(path: &Path) -> String {
    std::fs::read_to_string(path).unwrap_or_default()
}

fn data_dirs() -> Vec<PathBuf> {
    let home = std::env::var_os("XDG_DATA_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".local/share")));
    let system =
        std::env::var("XDG_DATA_DIRS").unwrap_or_else(|_| "/usr/local/share:/usr/share".into());
    home.into_iter()
        .chain(
            system
                .split(':')
                .filter(|d| !d.is_empty())
                .map(PathBuf::from),
        )
        .map(|d| d.join("applications"))
        .collect()
}

/// The app a row opens with now.
pub fn current(row: &str) -> Option<String> {
    let (_, mimes) = ROWS.iter().find(|(name, _)| *name == row)?;
    match mimes.first() {
        None => mimeapps::terminal_default(&read(&terminals_path())),
        Some(mime) => mimeapps::default_for(&read(&mimeapps_path()), mime),
    }
}

pub fn defaults() -> Value {
    let entries = mimeapps::entries(&data_dirs());
    let why = [mimeapps_path(), terminals_path()]
        .iter()
        .find_map(|link| target(link).err())
        .unwrap_or_default();
    let rows: Vec<Value> = ROWS
        .iter()
        .map(|(row, mimes)| {
            let mut choices: Vec<_> = entries
                .iter()
                .filter(|e| match mimes.first() {
                    None => e.terminal,
                    Some(mime) => e.mimes.iter().any(|m| m == mime),
                })
                .collect();
            choices.sort_by_key(|e| e.name.to_lowercase());
            json!({
                "row": row,
                "current": current(row),
                "choices": choices.iter().map(|e| json!({ "id": e.id, "name": e.name })).collect::<Vec<_>>(),
            })
        })
        .collect();
    json!({ "writable": why.is_empty(), "why": why, "rows": rows })
}

/// Writes `text` to the file `link` points at, through a temp file beside it.
fn write(link: &Path, text: &str) -> Result<(), String> {
    let file = target(link)?;
    let temp = file.with_extension("poco");
    std::fs::write(&temp, text)
        .and_then(|()| std::fs::rename(&temp, &file))
        .map_err(|e| {
            let _ = std::fs::remove_file(&temp);
            format!("{}: {e}", file.display())
        })
}

/// Makes `app` (a desktop id) what `row` opens with.
pub fn set(row: &str, app: &str) -> Result<(), String> {
    let (_, mimes) = ROWS
        .iter()
        .find(|(name, _)| *name == row)
        .ok_or_else(|| format!("unknown row {row:?}"))?;
    if mimes.is_empty() {
        let link = terminals_path();
        write(&link, &mimeapps::terminal_first(&read(&link), app))
    } else {
        set_mimes(mimes, app)
    }
}

/// Makes `app` open each of `mimes`, for the file chooser dialog.
pub fn set_mimes(mimes: &[&str], app: &str) -> Result<(), String> {
    let link = mimeapps_path();
    write(&link, &mimeapps::set_default(&read(&link), mimes, app))
}

pub fn handle(op: &str, req: &Value) -> Option<Value> {
    Some(match op {
        "apps.defaults" => defaults(),
        "apps.set" => match set(
            req["row"].as_str().unwrap_or_default(),
            req["app"].as_str().unwrap_or_default(),
        ) {
            Ok(()) => json!({ "ok": true }),
            Err(e) => json!({ "error": e }),
        },
        _ => return None,
    })
}
