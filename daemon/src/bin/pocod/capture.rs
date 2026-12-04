//! Screenshots and screen recording (board HCapture). The shell draws the bar, the region
//! selector and the countdown; pocod takes the picture or records, and says what it did with
//! the `capture` and `captured` events. A region goes through grim, a window or a screen
//! through niri, which draws a window whole even when something covers it. Recording is
//! wf-recorder.

use crate::{Events, Shared, State, niri, now, run, sound};
use chrono::Local;
use serde_json::{Value, json};
use std::{
    path::{Path, PathBuf},
    process::Stdio,
    time::Duration,
};
use tokio::process::{Child, Command};

/// niri writes a screenshot after the action returns: how long pocod waits for the file.
const NIRI_WRITE: Duration = Duration::from_secs(3);
/// How long wf-recorder gets to finish its file after SIGINT.
const STOP_WAIT: Duration = Duration::from_secs(5);
/// A PNG's IEND chunk with its CRC: the last 8 bytes of a complete file.
const PNG_END: &[u8] = &[0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82];

#[derive(Default)]
pub struct Recording {
    /// wf-recorder, while it records; None while paused.
    child: Option<Child>,
    /// What wf-recorder is given each time: where, the frame rate and the audio.
    args: Vec<String>,
    /// One file per stretch between pauses, joined at the end.
    parts: Vec<PathBuf>,
    /// Seconds recorded before the current stretch, and when it started.
    before: u64,
    since: u64,
    mic: bool,
    /// pactl modules that mix the microphone and the system sound into one source.
    mix: Vec<String>,
    active: bool,
}

impl Recording {
    fn seconds(&self) -> u64 {
        self.before
            + if self.child.is_some() {
                now() - self.since
            } else {
                0
            }
    }
}

fn home(path: &str) -> PathBuf {
    match path.strip_prefix("~/") {
        Some(rest) => PathBuf::from(std::env::var("HOME").unwrap_or_default()).join(rest),
        None => PathBuf::from(path),
    }
}

fn cfg<'a>(st: &'a State, key: &str) -> &'a Value {
    &st.config["capture"][key]
}

fn event(st: &State) -> Value {
    let r = &st.recording;
    let state = match (r.active, r.child.is_some()) {
        (false, _) => "idle",
        (true, true) => "recording",
        (true, false) => "paused",
    };
    json!({ "event": "capture", "state": state, "seconds": r.seconds(), "mic": r.mic })
}

/// "X,Y WxH" in the compositor's layout, from a region on one output.
async fn geometry(region: &Value) -> String {
    let (ox, oy) = output_origin(region["output"].as_str().unwrap_or_default()).await;
    let n = |k: &str| region[k].as_i64().unwrap_or(0);
    format!(
        "{},{} {}x{}",
        ox + n("x"),
        oy + n("y"),
        n("width"),
        n("height")
    )
}

/// Where an output sits in the layout. Without niri (the headless checks), at the origin.
async fn output_origin(name: &str) -> (i64, i64) {
    let Ok(reply) = niri::ask("Outputs").await else {
        return (0, 0);
    };
    let logical = &reply["Ok"]["Outputs"][name]["logical"];
    (
        logical["x"].as_i64().unwrap_or(0),
        logical["y"].as_i64().unwrap_or(0),
    )
}

/// The focused window's place in the layout, for recording it. niri gives it only for a
/// floating window: a tiled one's `tile_pos_in_workspace_view` is null.
async fn window_geometry() -> Result<String, String> {
    let window = niri::ask("FocusedWindow").await?;
    let w = &window["Ok"]["FocusedWindow"];
    let layout = &w["layout"];
    let at = &layout["tile_pos_in_workspace_view"];
    if at.is_null() {
        return Err(
            "niri says where a window is only while it floats: record a region or the screen"
                .into(),
        );
    }
    let workspaces = niri::ask("Workspaces").await?;
    let output = workspaces["Ok"]["Workspaces"]
        .as_array()
        .and_then(|ws| ws.iter().find(|ws| ws["id"] == w["workspace_id"]))
        .and_then(|ws| ws["output"].as_str())
        .unwrap_or_default()
        .to_string();
    let (ox, oy) = output_origin(&output).await;
    let f = |v: &Value, i: usize| v[i].as_f64().unwrap_or(0.0);
    let offset = &layout["window_offset_in_tile"];
    let size = &layout["window_size"];
    Ok(format!(
        "{},{} {}x{}",
        ox + (f(at, 0) + f(offset, 0)) as i64,
        oy + (f(at, 1) + f(offset, 1)) as i64,
        f(size, 0) as i64,
        f(size, 1) as i64
    ))
}

/// A free name for `path` in a folder, adding " 2", " 3" before the extension if taken.
fn free(path: PathBuf) -> PathBuf {
    if !path.exists() {
        return path;
    }
    let stem = path.file_stem().unwrap_or_default().to_string_lossy();
    let ext = path.extension().unwrap_or_default().to_string_lossy();
    (2..)
        .map(|n| path.with_file_name(format!("{stem} {n}.{ext}")))
        .find(|p| !p.exists())
        .expect("some number is free")
}

async fn exited_ok(cmd: &mut Command, what: &str) -> Result<(), String> {
    let out = cmd
        .stdin(Stdio::null())
        .output()
        .await
        .map_err(|e| format!("{what}: {e}"))?;
    if out.status.success() {
        Ok(())
    } else {
        Err(format!(
            "{what}: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        ))
    }
}

async fn shot(req: &Value, state: &Shared, events: &Events) -> Result<(), String> {
    let target = req["target"].as_str().unwrap_or("screen");
    let (dir, file, copy, save) = {
        let st = state.lock().await;
        // niri writes PNG only.
        let ext = if target == "region" && cfg(&st, "format") == "jpg" {
            "jpg"
        } else {
            "png"
        };
        let name = Local::now()
            .format(cfg(&st, "name").as_str().unwrap_or("%Y-%m-%d_%H%M%S"))
            .to_string();
        // Not saved: kept beside the recordings' parts for the toast's thumbnail, Edit and
        // Save, and on the clipboard, whatever capture.copy says.
        let save = cfg(&st, "save") != false;
        let dir = if save {
            home(
                cfg(&st, "folder")
                    .as_str()
                    .unwrap_or("~/Pictures/Screenshots"),
            )
        } else {
            parts_dir()
        };
        let file = free(dir.join(format!("{name}.{ext}")));
        (dir, file, cfg(&st, "copy") != false || !save, save)
    };
    std::fs::create_dir_all(&dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    let pointer = req["pointer"] == true;
    let path = file.to_string_lossy().to_string();
    match target {
        "region" => {
            let mut grim = Command::new("grim");
            if pointer {
                grim.arg("-c");
            }
            if path.ends_with(".jpg") {
                grim.args(["-t", "jpeg"]);
            }
            grim.args(["-g", &geometry(&req["region"]).await, &path]);
            exited_ok(&mut grim, "grim").await?;
            if copy {
                copy_image(&path).await?;
            }
        }
        // niri also puts it on the clipboard, whatever capture.copy says.
        target => {
            let action = if target == "window" {
                json!({ "ScreenshotWindow": { "id": null, "write_to_disk": true, "show_pointer": pointer, "path": path } })
            } else {
                json!({ "ScreenshotScreen": { "write_to_disk": true, "show_pointer": pointer, "path": path } })
            };
            niri::action(action).await?;
            // The file shows up before niri has written all of it: wait for PNG's last chunk.
            let waited = tokio::time::timeout(NIRI_WRITE, async {
                while !std::fs::read(&file).is_ok_and(|png| png.ends_with(PNG_END)) {
                    tokio::time::sleep(Duration::from_millis(50)).await;
                }
            });
            waited
                .await
                .map_err(|_| "niri didn't save the screenshot".to_string())?;
        }
    }
    let st = state.lock().await;
    sound::play(&st, "screen-capture");
    let bytes = std::fs::metadata(&file).map_or(0, |m| m.len());
    let _ = events.send(
        json!({ "event": "captured", "kind": "shot", "path": path, "bytes": bytes, "saved": save })
            .to_string(),
    );
    Ok(())
}

async fn copy_image(path: &str) -> Result<(), String> {
    let file = std::fs::File::open(path).map_err(|e| format!("{path}: {e}"))?;
    let kind = if path.ends_with(".jpg") {
        "image/jpeg"
    } else {
        "image/png"
    };
    // wl-copy forks to serve the clipboard, and the fork keeps any pipe open: no output().
    let status = Command::new("wl-copy")
        .args(["--type", kind])
        .stdin(file)
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .await
        .map_err(|e| format!("wl-copy: {e}"))?;
    if status.success() {
        Ok(())
    } else {
        Err("wl-copy couldn't copy the screenshot".into())
    }
}

/// Starts a recording: of a region, the focused window, or the output the bar was on.
async fn record(req: &Value, state: &Shared, events: &Events) -> Result<(), String> {
    if state.lock().await.recording.active {
        return Err("Already recording".into());
    }
    let where_ = match req["target"].as_str().unwrap_or("screen") {
        "region" => vec!["-g".to_string(), geometry(&req["region"]).await],
        "window" => vec!["-g".to_string(), window_geometry().await?],
        _ => vec![
            "-o".to_string(),
            req["output"].as_str().unwrap_or_default().to_string(),
        ],
    };
    let (mic, system) = (req["mic"] == true, req["system"] == true);
    let mut mix = Vec::new();
    let audio = match (mic, system) {
        (false, false) => None,
        (true, false) => Some("@DEFAULT_SOURCE@".to_string()),
        (false, true) => Some("@DEFAULT_MONITOR@".to_string()),
        // wf-recorder takes one source: a null sink with both looped into it.
        (true, true) => {
            for args in [
                "module-null-sink sink_name=poco-capture sink_properties=device.description=poco-capture",
                "module-loopback source=@DEFAULT_SOURCE@ sink=poco-capture",
                "module-loopback source=@DEFAULT_MONITOR@ sink=poco-capture",
            ] {
                let out = Command::new("pactl")
                    .arg("load-module")
                    .args(args.split(' '))
                    .output()
                    .await
                    .map_err(|e| format!("pactl: {e}"))?;
                mix.push(String::from_utf8_lossy(&out.stdout).trim().to_string());
            }
            Some("poco-capture.monitor".to_string())
        }
    };
    let mut args = where_;
    {
        let st = state.lock().await;
        let fps = cfg(&st, "fps").as_u64().unwrap_or(60);
        args.extend(["-r".to_string(), fps.to_string()]);
    }
    if let Some(source) = audio {
        args.push(format!("--audio={source}"));
    }
    let mut st = state.lock().await;
    st.recording = Recording {
        args,
        mic,
        mix,
        active: true,
        ..Recording::default()
    };
    start_part(&mut st)?;
    let _ = events.send(event(&st).to_string());
    Ok(())
}

fn parts_dir() -> PathBuf {
    std::env::var_os("XDG_RUNTIME_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(std::env::temp_dir)
        .join("poco-recording")
}

fn start_part(st: &mut State) -> Result<(), String> {
    let dir = parts_dir();
    std::fs::create_dir_all(&dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    let part = dir.join(format!("{}.mp4", st.recording.parts.len()));
    let child = Command::new("wf-recorder")
        .args(&st.recording.args)
        .arg("-y")
        .arg("-f")
        .arg(&part)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .kill_on_drop(true)
        .spawn()
        .map_err(|e| format!("wf-recorder: {e}"))?;
    st.recording.child = Some(child);
    st.recording.parts.push(part);
    st.recording.since = now();
    Ok(())
}

/// Ends the current stretch: wf-recorder finishes its file on SIGINT. pocod's state isn't
/// held while it does.
async fn end_part(state: &Shared) {
    let child = state.lock().await.recording.child.take();
    let Some(mut child) = child else {
        return;
    };
    if let Some(pid) = child.id() {
        let _ = Command::new("kill")
            .args(["-INT", &pid.to_string()])
            .status()
            .await;
    }
    // wf-recorder acts on SIGINT at its next frame, and a screen where nothing moves sends
    // none: then it's killed, and that stretch may leave no file.
    if tokio::time::timeout(STOP_WAIT, child.wait()).await.is_err() {
        let _ = child.kill().await;
    }
    let mut st = state.lock().await;
    st.recording.before += now() - st.recording.since;
}

/// mod+shift+p: wf-recorder can't pause, so a pause ends the stretch and resume starts the
/// next; stop joins them.
async fn pause(state: &Shared, events: &Events) -> Result<(), String> {
    let recording = {
        let st = state.lock().await;
        if !st.recording.active {
            return Err("Nothing is recording".into());
        }
        st.recording.child.is_some()
    };
    if recording {
        end_part(state).await;
    } else {
        start_part(&mut *state.lock().await)?;
    }
    let _ = events.send(event(&*state.lock().await).to_string());
    Ok(())
}

/// Ends the recording: joins the stretches into ~/Videos, in the format capture.video asks.
async fn stop(state: &Shared, events: &Events) -> Result<(), String> {
    if !state.lock().await.recording.active {
        return Err("Nothing is recording".into());
    }
    end_part(state).await;
    let (mut parts, mix, seconds, format) = {
        let mut st = state.lock().await;
        let r = std::mem::take(&mut st.recording);
        let format = cfg(&st, "video").as_str().unwrap_or("mp4").to_string();
        let _ = events.send(event(&st).to_string());
        (r.parts, r.mix, r.before, format)
    };
    for id in mix.iter().rev() {
        let _ = Command::new("pactl")
            .args(["unload-module", id])
            .status()
            .await;
    }
    parts.retain(|p| p.exists());
    if parts.is_empty() {
        return Err("Nothing moved on screen, so nothing was recorded".into());
    }
    let dir = home("~/Videos");
    std::fs::create_dir_all(&dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    let name = Local::now().format("%Y-%m-%d %H-%M").to_string();
    let out = free(dir.join(format!("{name}.{format}")));
    let joined = parts_dir().join("joined.mp4");
    if let [one] = parts.as_slice() {
        std::fs::rename(one, &joined).map_err(|e| e.to_string())?;
    } else {
        let list = parts_dir().join("parts.txt");
        let lines: String = parts
            .iter()
            .map(|p| format!("file '{}'\n", p.display()))
            .collect();
        std::fs::write(&list, lines).map_err(|e| e.to_string())?;
        exited_ok(
            Command::new("ffmpeg")
                .args(["-y", "-f", "concat", "-safe", "0", "-i"])
                .arg(&list)
                .args(["-c", "copy"])
                .arg(&joined),
            "ffmpeg",
        )
        .await?;
    }
    match format.as_str() {
        "webm" => {
            exited_ok(
                Command::new("ffmpeg")
                    .args(["-y", "-i"])
                    .arg(&joined)
                    .args(["-c:v", "libvpx-vp9", "-c:a", "libopus"])
                    .arg(&out),
                "ffmpeg",
            )
            .await?
        }
        "gif" => {
            exited_ok(
                Command::new("ffmpeg")
                    .args(["-y", "-i"])
                    .arg(&joined)
                    .args([
                        "-vf",
                        "fps=15,split[a][b];[a]palettegen[p];[b][p]paletteuse",
                    ])
                    .arg(&out),
                "ffmpeg",
            )
            .await?
        }
        _ => std::fs::copy(&joined, &out)
            .map(drop)
            .map_err(|e| format!("{}: {e}", out.display()))?,
    }
    let thumb = parts_dir().join("thumb.png");
    let _ = exited_ok(
        Command::new("ffmpeg")
            .args(["-y", "-i"])
            .arg(&joined)
            .args(["-frames:v", "1", "-vf", "scale=320:-1"])
            .arg(&thumb),
        "ffmpeg",
    )
    .await;
    for p in parts.iter().chain([&joined]) {
        let _ = std::fs::remove_file(p);
    }
    let bytes = std::fs::metadata(&out).map_or(0, |m| m.len());
    let _ = events.send(
        json!({ "event": "captured", "kind": "video", "path": out, "thumb": thumb, "bytes": bytes, "seconds": seconds })
            .to_string(),
    );
    Ok(())
}

async fn keep(path: &Path, state: &Shared, events: &Events) -> Result<(), String> {
    let dir = home(
        cfg(&*state.lock().await, "folder")
            .as_str()
            .unwrap_or("~/Pictures/Screenshots"),
    );
    std::fs::create_dir_all(&dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    let to = free(dir.join(path.file_name().unwrap_or_default()));
    // A rename can't cross from /run to the home folder's file system.
    std::fs::copy(path, &to).map_err(|e| format!("{}: {e}", to.display()))?;
    let _ = std::fs::remove_file(path);
    let bytes = std::fs::metadata(&to).map_or(0, |m| m.len());
    let _ = events.send(
        json!({ "event": "captured", "kind": "shot", "path": to, "bytes": bytes, "saved": true })
            .to_string(),
    );
    Ok(())
}

/// Where a deleted capture goes: the freedesktop trash, under a free name.
pub fn trashed(path: &Path) -> PathBuf {
    let base = std::env::var_os("XDG_DATA_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| home("~/.local/share"));
    free(
        base.join("Trash/files")
            .join(path.file_name().unwrap_or_default()),
    )
}

/// Moves a capture to the trash, with the .trashinfo file managers read to put it back.
fn trash(path: &Path) -> Result<(), String> {
    let to = trashed(path);
    let info_dir = to
        .parent()
        .and_then(Path::parent)
        .map(|t| t.join("info"))
        .ok_or("no trash folder")?;
    std::fs::create_dir_all(to.parent().unwrap_or(&to)).map_err(|e| e.to_string())?;
    std::fs::create_dir_all(&info_dir).map_err(|e| e.to_string())?;
    let info = format!(
        "[Trash Info]\nPath={}\nDeletionDate={}\n",
        path.display(),
        Local::now().format("%Y-%m-%dT%H:%M:%S")
    );
    let name = to.file_name().unwrap_or_default().to_string_lossy();
    std::fs::write(info_dir.join(format!("{name}.trashinfo")), info).map_err(|e| e.to_string())?;
    std::fs::rename(path, &to).map_err(|e| format!("{}: {e}", path.display()))
}

/// Undo of a delete: back from the trash.
fn restore(path: &Path, from: &Path) -> Result<(), String> {
    std::fs::rename(from, path).map_err(|e| format!("{}: {e}", from.display()))?;
    if let (Some(trash), Some(name)) = (from.parent().and_then(Path::parent), from.file_name()) {
        let _ = std::fs::remove_file(
            trash
                .join("info")
                .join(format!("{}.trashinfo", name.to_string_lossy())),
        );
    }
    Ok(())
}

pub async fn handle(op: &str, req: &Value, state: &Shared, events: &Events) -> Option<Value> {
    let path = PathBuf::from(req["path"].as_str().unwrap_or_default());
    let result = match op {
        "capture.shot" => shot(req, state, events).await,
        "capture.record" => record(req, state, events).await,
        "capture.pause" => pause(state, events).await,
        // mod+shift+r: stops a recording, or opens the bar to start one.
        "capture.toggle" => {
            if state.lock().await.recording.active {
                stop(state, events).await
            } else {
                let _ = events.send(
                    json!({ "event": "ui", "surface": "capture", "kind": "video" }).to_string(),
                );
                Ok(())
            }
        }
        "capture.edit" => {
            run::launch(&[
                "satty".into(),
                "--filename".into(),
                path.to_string_lossy().into(),
            ])
            .await
        }
        "capture.play" => run::launch(&["xdg-open".into(), path.to_string_lossy().into()]).await,
        "capture.folder" => {
            let dir = path.parent().unwrap_or(&path).to_string_lossy().to_string();
            run::launch(&["xdg-open".into(), dir]).await
        }
        "capture.copy" => run::copy(&path.to_string_lossy()).await,
        "capture.delete" => trash(&path),
        // Save, on a screenshot that wasn't saved: into capture.folder, and the toast says so.
        "capture.keep" => keep(&path, state, events).await,
        "capture.restore" => restore(&path, Path::new(req["from"].as_str().unwrap_or_default())),
        _ => return None,
    };
    Some(match result {
        Ok(()) => json!({ "ok": true }),
        Err(e) => json!({ "error": e }),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_taken_name_gets_a_number_before_its_extension() {
        let dir = std::env::temp_dir().join(format!("poco-free-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let first = dir.join("2026-12-04_101500.png");
        assert_eq!(free(first.clone()), first);
        std::fs::write(&first, "").unwrap();
        assert_eq!(free(first.clone()), dir.join("2026-12-04_101500 2.png"));
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_deleted_capture_comes_back_from_the_trash() {
        let dir = std::env::temp_dir().join(format!("poco-trash-{}", std::process::id()));
        let shot = dir.join("shots/a.png");
        std::fs::create_dir_all(shot.parent().unwrap()).unwrap();
        std::fs::write(&shot, "png").unwrap();
        let to = dir.join("Trash/files/a.png");
        let info = dir.join("Trash/info/a.png.trashinfo");
        std::fs::create_dir_all(to.parent().unwrap()).unwrap();
        std::fs::create_dir_all(info.parent().unwrap()).unwrap();
        std::fs::rename(&shot, &to).unwrap();
        std::fs::write(&info, "").unwrap();
        restore(&shot, &to).unwrap();
        assert!(shot.exists() && !to.exists() && !info.exists());
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
