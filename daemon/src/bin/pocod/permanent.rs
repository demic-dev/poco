//! Make permanent (board HPermanent): commits the config folder's changes to the git repo
//! it lives in, through its symlink, with a message naming the settings that changed, and
//! pushes when asked. Plain git, as the user.

use crate::{Shared, State, now, post};
use pocod::{config, niri_config, notifications::Notification};
use serde_json::{Value, json};
use std::path::{Path, PathBuf};
use tokio::process::Command;

async fn git(repo: &Path, args: &[&str]) -> Result<String, String> {
    let out = Command::new("git")
        .arg("-C")
        .arg(repo)
        .args(args)
        .output()
        .await
        .map_err(|e| format!("git: {e}"))?;
    if out.status.success() {
        Ok(String::from_utf8_lossy(&out.stdout).trim_end().to_string())
    } else {
        Err(String::from_utf8_lossy(&out.stderr).trim().to_string())
    }
}

/// The repo holding the config folder, and what Make permanent covers inside it: the folder,
/// and niri's config.kdl, mimeapps.list and xdg-terminals.list when they live in the same repo.
async fn place(config_dir: &Path) -> Option<(PathBuf, Vec<String>)> {
    let dir = std::fs::canonicalize(config_dir).ok()?;
    let top = PathBuf::from(git(&dir, &["rev-parse", "--show-toplevel"]).await.ok()?);
    let inside = dir.strip_prefix(&top).ok()?.to_string_lossy().into_owned();
    let mut paths = vec![if inside.is_empty() {
        ".".into()
    } else {
        inside
    }];
    let outside = crate::niri_config::file()
        .into_iter()
        .chain(crate::apps::files());
    for file in outside {
        if let Some(dir) = file.parent()
            && let Ok(file_top) = git(dir, &["rev-parse", "--show-toplevel"]).await
            && Path::new(&file_top) == top
            && let Ok(inside) = file.strip_prefix(&top)
        {
            paths.push(inside.to_string_lossy().into_owned());
        }
    }
    Some((top, paths))
}

/// `git <args> -- <paths>`.
async fn git_in(repo: &Path, args: &[&str], paths: &[String]) -> Result<String, String> {
    let all: Vec<&str> = args
        .iter()
        .copied()
        .chain(["--"])
        .chain(paths.iter().map(String::as_str))
        .collect();
    git(repo, &all).await
}

/// What changed since the last commit, and how far the branch is from its upstream.
async fn status(repo: &Path, paths: &[String]) -> Value {
    let porcelain = git_in(repo, &["status", "--porcelain"], paths)
        .await
        .unwrap_or_default();
    let files: Vec<String> = porcelain
        .lines()
        .filter_map(|l| l.get(3..))
        .map(String::from)
        .collect();
    let mut names = Vec::new();
    for file in &files {
        let name = file.rsplit('/').next().unwrap_or(file);
        let parsed = if name == "mimeapps.list" {
            Some(vec!["default apps".to_string()])
        } else if name == "xdg-terminals.list" {
            Some(vec!["terminal".to_string()])
        } else if name == "config.toml" || name == "config.kdl" {
            let old = git(repo, &["show", &format!("HEAD:{file}")])
                .await
                .unwrap_or_default();
            let new = std::fs::read_to_string(repo.join(file)).unwrap_or_default();
            if name == "config.toml" {
                config::changed(&old, &new)
            } else {
                niri_config::changed(&old, &new)
            }
        } else {
            None
        };
        // Files poco can't compare are named whole.
        let more = parsed.unwrap_or_else(|| {
            vec![format!(
                "update {}",
                file.rsplit('/').next().unwrap_or(file)
            )]
        });
        for name in more {
            if !names.contains(&name) {
                names.push(name);
            }
        }
    }
    let base = git(repo, &["rev-parse", "--short", "HEAD"])
        .await
        .unwrap_or_default();
    let counts = git(
        repo,
        &["rev-list", "--left-right", "--count", "HEAD...@{upstream}"],
    )
    .await
    .unwrap_or_default();
    let mut counts = counts
        .split_whitespace()
        .map(|n| n.parse::<u32>().unwrap_or(0));
    let (ahead, behind) = (counts.next().unwrap_or(0), counts.next().unwrap_or(0));
    json!({
        "repo": repo,
        "base": base,
        "files": files,
        "changes": names,
        "message": format!("settings: {}", names.join(", ")),
        "ahead": ahead,
        "behind": behind,
    })
}

fn note(
    st: &mut State,
    events: &crate::Events,
    icon: &str,
    summary: String,
    body: String,
    action: Option<[&str; 2]>,
) {
    post(
        st,
        events,
        Notification {
            app: "poco".into(),
            icon: icon.into(),
            summary,
            body,
            actions: action
                .map(|[k, l]| vec![[k.into(), l.into()]])
                .unwrap_or_default(),
            urgency: 1,
            time: now(),
            unread: true,
            ..Default::default()
        },
    );
}

/// git push, and the notification that says how it went.
async fn push(repo: &Path, state: &Shared, events: &crate::Events) -> Result<Value, String> {
    let ahead = git(repo, &["rev-list", "--count", "@{upstream}..HEAD"])
        .await
        .unwrap_or_default();
    let upstream = git(repo, &["rev-parse", "--abbrev-ref", "@{upstream}"])
        .await
        .unwrap_or_else(|_| "the remote".into());
    let pushed = git(repo, &["push"]).await;
    let mut st = state.lock().await;
    match &pushed {
        Ok(_) => {
            let commits = if ahead == "1" {
                "1 commit".to_string()
            } else {
                format!("{ahead} commits")
            };
            note(
                &mut st,
                events,
                "upload",
                format!("Pushed to {upstream}"),
                commits,
                None,
            );
        }
        Err(e) if e.contains("fetch first") || e.contains("non-fast-forward") => {
            note(
                &mut st,
                events,
                "alert",
                format!("{upstream} has new commits"),
                "Pull with rebase, then push".into(),
                Some(["permanent.sync", "Pull and push"]),
            );
        }
        Err(e) => {
            let line = e.lines().last().unwrap_or(e).to_string();
            note(&mut st, events, "alert", "Push failed".into(), line, None);
        }
    }
    pushed.map(|_| json!({ "ok": true }))
}

pub async fn handle(
    op: &str,
    req: &Value,
    state: &Shared,
    events: &crate::Events,
) -> Option<Value> {
    if !op.starts_with("permanent.") {
        return None;
    }
    let config_dir = state
        .lock()
        .await
        .config_path
        .parent()
        .map(Path::to_path_buf)?;
    let Some((repo, paths)) = place(&config_dir).await else {
        return Some(json!({ "repo": null }));
    };
    let result = match op {
        "permanent.status" => Ok(status(&repo, &paths).await),
        "permanent.commit" => {
            let message = req["message"]
                .as_str()
                .unwrap_or_default()
                .trim()
                .to_string();
            let message = if message.is_empty() {
                status(&repo, &paths).await["message"]
                    .as_str()
                    .unwrap_or_default()
                    .to_string()
            } else {
                message
            };
            match git_in(&repo, &["add"], &paths).await {
                Err(e) => Err(e),
                Ok(_) => match git_in(&repo, &["commit", "-m", &message], &paths).await {
                    Err(e) => Err(e),
                    Ok(_) => {
                        let hash = git(&repo, &["rev-parse", "--short", "HEAD"])
                            .await
                            .unwrap_or_default();
                        note(
                            &mut *state.lock().await,
                            events,
                            "check",
                            format!("Committed {hash}"),
                            message,
                            Some(["permanent.undo", "Undo"]),
                        );
                        Ok(json!({ "commit": hash }))
                    }
                },
            }
        }
        // Only while the commit is local; after a push, going back is a revert.
        "permanent.undo" => match git(&repo, &["branch", "-r", "--contains", "HEAD"]).await {
            Ok(remote) if remote.is_empty() => git(&repo, &["reset", "--soft", "HEAD~1"])
                .await
                .map(|_| json!({ "ok": true })),
            Ok(_) => Err("The commit is pushed already; revert it instead".into()),
            Err(e) => Err(e),
        },
        "permanent.push" => push(&repo, state, events).await,
        "permanent.sync" => match git(&repo, &["pull", "--rebase"]).await {
            Ok(_) => push(&repo, state, events).await,
            Err(e) => {
                let line = e.lines().last().unwrap_or(&e).to_string();
                note(
                    &mut *state.lock().await,
                    events,
                    "alert",
                    "Pull failed".into(),
                    line,
                    None,
                );
                Err(e)
            }
        },
        "permanent.diff" => git_in(&repo, &["diff", "HEAD"], &paths)
            .await
            .map(|diff| json!({ "diff": diff })),
        _ => Err(format!("{op}: unknown op")),
    };
    // The window's button follows every change. Not after a read: Settings answers the event
    // with permanent.status, so announcing that would loop.
    if !matches!(op, "permanent.status" | "permanent.diff") {
        let _ = events.send(json!({ "event": "permanent" }).to_string());
    }
    // git explains over several lines; the last one says what went wrong.
    Some(result.unwrap_or_else(|e| json!({ "error": e.lines().last().unwrap_or(&e) })))
}

/// A notification's action, as `permanent.undo` or `permanent.sync`.
pub async fn action(key: &str, state: &Shared, events: &crate::Events) {
    handle(key, &json!({}), state, events).await;
}
