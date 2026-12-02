//! Palette providers from files (board HProviders): one TOML file each in
//! ~/.config/poco/providers, drafts in its drafts/ folder. A provider runs under bubblewrap
//! with only the folders, commands and network its `[permissions]` list.

use serde_json::{Value, json};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::{Duration, Instant};
use tokio::process::Command;

/// What `poco provider brief` prints: the format, for people and for harnesses writing drafts.
pub const BRIEF: &str = r#"A poco provider is one TOML file in ~/.config/poco/providers (drafts in drafts/).

name = "Bookmarks"          # shown in Settings › Providers
prefix = "bm"               # typed first, then a space: "bm raft"; a symbol needs no space
type = "list"               # "list" (rows from a source), "answer" (one row) or "actions" (fixed rows)
icon = "link"               # an icon of poco's set
mixed = "normal"            # in results without a prefix: "top", "normal" or "prefix" (only with it)
max = 8                     # rows shown at most
enabled = true              # false keeps the file and hides the provider

[source]                    # list and answer: exactly one of run, url, file
run = './bookmarks.sh "{query}"'   # a command, run in this folder; prints JSON lines, a JSON array or plain lines
# url = "https://links.lan/api/search?q={query}"
# file = "~/links.jsonl"    # lines that contain the query
timeout = 2                 # seconds

[render]                    # {field} is a field of a result; a plain line is {text}
title = "{title}"
note = "{site}"
icon = "link"

[actions]                   # keys: enter, "ctrl+enter", "ctrl+c"; `open X` opens, `copy X` copies, else a command
enter = 'open "{url}"'
"ctrl+c" = 'copy "{url}"'

[permissions]               # nothing else is reachable
read = ["~/notes"]          # folders it may read
write = []                  # folders it may write
run = ["curl"]              # commands it may run, besides sh and coreutils
network = "none"            # "none", or a host such as "127.0.0.1:4433" (the network is on or off, not per host)

# type = "actions" lists its rows instead of a source:
# [[action]]
# title = "Restart Wi-Fi"
# run = "nmcli radio wifi off"

Commands are split like a shell does (quotes, backslashes) but never run by one: a {field}
fills in as plain text, so a result can't inject a command. Write a script for pipes.
Check a file with `poco provider check FILE` and run it with `poco provider try FILE QUERY`.
"#;

const TYPES: &[&str] = &["list", "answer", "actions"];
const MIXED: &[&str] = &["top", "normal", "prefix"];
const KEYS: &[&str] = &["enter", "ctrl+enter", "ctrl+c"];
/// Commands every provider may run: a shell for its scripts and the basic tools.
const BASE_RUN: &[&str] = &[
    "sh", "cat", "grep", "sed", "awk", "head", "tail", "tr", "cut", "sort", "uniq", "wc", "printf",
    "echo", "basename", "dirname", "date", "test", "[", "env", "jq",
];

/// The folder of provider files: `$XDG_CONFIG_HOME/poco/providers`.
pub fn dir() -> Option<PathBuf> {
    std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".config")))
        .map(|c| c.join("poco/providers"))
}

fn home() -> PathBuf {
    std::env::var_os("HOME").map_or_else(|| PathBuf::from("/"), PathBuf::from)
}

pub fn expand(path: &str) -> PathBuf {
    match path.strip_prefix("~/") {
        Some(rest) => home().join(rest),
        None if path == "~" => home(),
        None => PathBuf::from(path),
    }
}

/// Reads and checks a provider file. The result has every default filled in.
pub fn check(text: &str) -> Result<Value, Vec<String>> {
    let mut p: Value = toml_edit::de::from_str(text).map_err(|e| vec![e.to_string()])?;
    let mut problems = Vec::new();
    let defaults = json!({
        "prefix": "", "type": "list", "icon": "grid", "mixed": "normal", "max": 8,
        "enabled": true, "words": true, "source": {}, "render": {}, "actions": {},
        "permissions": { "read": [], "write": [], "run": [], "network": "none" }, "action": [],
        "broken": "last", "notify": true,
    });
    for (k, v) in defaults.as_object().expect("an object") {
        match (p.get_mut(k), v) {
            (None, _) => p[k] = v.clone(),
            (Some(Value::Object(have)), Value::Object(def)) => {
                for (dk, dv) in def {
                    have.entry(dk.clone()).or_insert(dv.clone());
                }
            }
            _ => {}
        }
    }
    if !p["name"].as_str().is_some_and(|n| !n.trim().is_empty()) {
        problems.push("name: expected the provider's name".into());
    }
    if !p["prefix"]
        .as_str()
        .is_some_and(|s| !s.contains(char::is_whitespace))
    {
        problems.push("prefix: expected one word or symbol, without spaces".into());
    }
    let kind = p["type"].as_str().unwrap_or_default().to_string();
    if !TYPES.contains(&kind.as_str()) {
        problems.push(r#"type: expected "list", "answer" or "actions""#.into());
    }
    if !p["mixed"].as_str().is_some_and(|m| MIXED.contains(&m)) {
        problems.push(r#"mixed: expected "top", "normal" or "prefix""#.into());
    }
    if !p["max"].as_u64().is_some_and(|m| (1..=50).contains(&m)) {
        problems.push("max: expected a number of rows from 1 to 50".into());
    }
    for key in ["enabled", "words", "notify"] {
        if !p[key].is_boolean() {
            problems.push(format!("{key}: expected true or false"));
        }
    }
    if !p["broken"]
        .as_str()
        .is_some_and(|b| ["hide", "last", "error"].contains(&b))
    {
        problems.push(r#"broken: expected "hide", "last" or "error""#.into());
    }
    let sources: Vec<&str> = ["run", "url", "file"]
        .into_iter()
        .filter(|k| p["source"].get(*k).is_some())
        .collect();
    if kind == "actions" {
        let rows = p["action"].as_array().map_or(&[][..], Vec::as_slice);
        if rows.is_empty() {
            problems.push("action: an actions provider lists its rows as [[action]]".into());
        }
        for (i, a) in rows.iter().enumerate() {
            if !a["title"].is_string() || !a["run"].is_string() {
                problems.push(format!("action {}: expected title and run", i + 1));
            }
        }
    } else if sources.len() != 1 {
        problems.push("source: expected exactly one of run, url or file".into());
    }
    for k in &sources {
        if !p["source"][k].is_string() {
            problems.push(format!("source.{k}: expected a string"));
        }
    }
    if let Some(run) = p["source"]["run"].as_str()
        && let Err(e) = words(run)
    {
        problems.push(format!("source.run: {e}"));
    }
    if !p["source"]
        .get("timeout")
        .is_none_or(|t| t.as_f64().is_some_and(|t| t > 0.0 && t <= 30.0))
    {
        problems.push("source.timeout: expected seconds, up to 30".into());
    }
    for (k, v) in p["actions"].as_object().into_iter().flatten() {
        if !KEYS.contains(&k.as_str()) {
            problems.push(format!(
                "actions.{k}: expected enter, \"ctrl+enter\" or \"ctrl+c\""
            ));
        } else if !v.as_str().is_some_and(|c| words(c).is_ok()) {
            problems.push(format!("actions.{k}: expected a command"));
        }
    }
    for k in ["read", "write", "run"] {
        if !p["permissions"][k]
            .as_array()
            .is_some_and(|l| l.iter().all(Value::is_string))
        {
            problems.push(format!("permissions.{k}: expected a list of strings"));
        }
    }
    if !p["permissions"]["network"].is_string() {
        problems.push(r#"permissions.network: expected "none" or a host"#.into());
    }
    if p["source"].get("url").is_some() && p["permissions"]["network"] == "none" {
        problems.push("permissions.network: a url source needs the network".into());
    }
    if problems.is_empty() {
        Ok(p)
    } else {
        Err(problems)
    }
}

/// Splits a command like a shell would, without running one: quotes and backslashes only.
pub fn words(cmd: &str) -> Result<Vec<String>, String> {
    let (mut out, mut cur, mut any) = (Vec::new(), String::new(), false);
    let mut chars = cmd.chars();
    while let Some(c) = chars.next() {
        match c {
            '\'' => {
                any = true;
                loop {
                    match chars.next() {
                        Some('\'') => break,
                        Some(c) => cur.push(c),
                        None => return Err("a ' is never closed".into()),
                    }
                }
            }
            '"' => {
                any = true;
                loop {
                    match chars.next() {
                        Some('"') => break,
                        Some('\\') => cur.extend(chars.next()),
                        Some(c) => cur.push(c),
                        None => return Err("a \" is never closed".into()),
                    }
                }
            }
            '\\' => {
                any = true;
                cur.extend(chars.next());
            }
            c if c.is_whitespace() => {
                if any {
                    out.push(std::mem::take(&mut cur));
                    any = false;
                }
            }
            c => {
                any = true;
                cur.push(c);
            }
        }
    }
    if any {
        out.push(cur);
    }
    if out.is_empty() {
        return Err("empty command".into());
    }
    Ok(out)
}

fn text_of(v: &Value) -> String {
    match v {
        Value::String(s) => s.clone(),
        Value::Null => String::new(),
        Value::Array(a) => a.iter().map(text_of).collect::<Vec<_>>().join(", "),
        v => v.to_string(),
    }
}

/// Fills `{field}` in `template` from `item`; an unknown field fills in as nothing.
pub fn fill(template: &str, item: &Value) -> String {
    let mut out = String::new();
    let mut rest = template;
    while let Some(open) = rest.find('{') {
        out.push_str(&rest[..open]);
        let after = &rest[open + 1..];
        match after.find('}') {
            Some(close)
                if after[..close]
                    .chars()
                    .all(|c| c.is_alphanumeric() || c == '_') =>
            {
                out.push_str(&text_of(&item[&after[..close]]));
                rest = &after[close + 1..];
            }
            _ => {
                out.push('{');
                rest = after;
            }
        }
    }
    out.push_str(rest);
    out
}

/// A command's words with `{field}`s filled in each word, so a value stays one argument.
pub fn argv(template: &str, item: &Value) -> Result<Vec<String>, String> {
    Ok(words(template)?.iter().map(|w| fill(w, item)).collect())
}

/// A source's output as results: JSON lines, a JSON array, or plain lines as `{text}`.
pub fn parse_output(out: &str) -> Vec<Value> {
    if let Ok(Value::Array(items)) = serde_json::from_str::<Value>(out.trim()) {
        return items;
    }
    out.lines()
        .filter(|l| !l.trim().is_empty())
        .map(|l| match serde_json::from_str::<Value>(l) {
            Ok(v @ Value::Object(_)) => v,
            _ => json!({ "text": l, "title": l }),
        })
        .collect()
}

/// A result as a palette row.
pub fn row(p: &Value, item: Value) -> Value {
    let r = &p["render"];
    let t = |k: &str, def: &str| fill(r[k].as_str().unwrap_or(def), &item);
    let mut title = t("title", "{title}");
    if title.is_empty() {
        title = text_of(&item["text"]);
    }
    json!({ "title": title, "note": t("note", "{note}"), "icon": t("icon", p["icon"].as_str().unwrap_or("grid")), "item": item })
}

fn resolve(cmd: &str) -> Option<PathBuf> {
    if cmd.contains('/') {
        return None;
    }
    std::env::var_os("PATH")
        .into_iter()
        .flat_map(|p| std::env::split_paths(&p).collect::<Vec<_>>())
        .map(|d| d.join(cmd))
        .find(|f| f.is_file())
}

/// bubblewrap's arguments for `p`: the store and /etc read-only, its own folder read-only,
/// the folders it lists, a PATH of only the commands it lists (plus `BASE_RUN`), and no
/// network unless it asks. `bin` is a folder to fill with that PATH's links.
// ponytail: /nix/store is readable, so a command named by its full store path still runs;
// per-command limits would need a seccomp or exec filter.
pub fn sandbox(p: &Value, dir: &Path, bin: &Path) -> Vec<String> {
    let mut a: Vec<String> = [
        "bwrap",
        "--die-with-parent",
        "--new-session",
        "--unshare-all",
        "--ro-bind",
        "/nix",
        "/nix",
        "--ro-bind",
        "/etc",
        "/etc",
        "--ro-bind-try",
        "/bin",
        "/bin",
        "--ro-bind-try",
        "/usr",
        "/usr",
        "--ro-bind-try",
        "/run/current-system",
        "/run/current-system",
        "--dev",
        "/dev",
        "--proc",
        "/proc",
        "--tmpfs",
        "/tmp",
    ]
    .iter()
    .map(|s| s.to_string())
    .collect();
    if p["permissions"]["network"].as_str() != Some("none") {
        a.push("--share-net".into());
    }
    let list = |k: &str| -> Vec<String> {
        p["permissions"][k]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(Value::as_str)
            .map(String::from)
            .collect()
    };
    let _ = std::fs::create_dir_all(bin);
    for cmd in BASE_RUN.iter().map(|s| s.to_string()).chain(list("run")) {
        if let Some(target) = resolve(&cmd) {
            let _ = std::os::unix::fs::symlink(target, bin.join(&cmd));
        }
    }
    let s = |p: &Path| p.to_string_lossy().into_owned();
    a.extend(["--ro-bind".into(), s(bin), "/run/poco/bin".into()]);
    a.extend(["--ro-bind".into(), s(dir), s(dir)]);
    for r in list("read") {
        a.extend(["--ro-bind-try".into(), s(&expand(&r)), s(&expand(&r))]);
    }
    for w in list("write") {
        let w = expand(&w);
        let _ = std::fs::create_dir_all(&w);
        a.extend(["--bind".into(), s(&w), s(&w)]);
    }
    a.extend([
        "--chdir".into(),
        s(dir),
        "--setenv".into(),
        "PATH".into(),
        "/run/poco/bin".into(),
        "--setenv".into(),
        "HOME".into(),
        s(&home()),
        "--".into(),
    ]);
    a
}

pub struct Answer {
    pub rows: Vec<Value>,
    pub ms: u64,
    pub stderr: String,
}

/// Runs `p`'s source for `query` (a file source is read here, not run) and returns its rows.
/// `dir` is the folder the file is in.
pub async fn query(p: &Value, dir: &Path, query: &str) -> Result<Answer, String> {
    let start = Instant::now();
    let max = usize::try_from(p["max"].as_u64().unwrap_or(8)).unwrap_or(8);
    let q = json!({ "query": query });
    if p["type"] == "actions" {
        let needle = query.to_lowercase();
        let rows = p["action"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|a| text_of(&a["title"]).to_lowercase().contains(&needle))
            .take(max)
            .map(|a| json!({ "title": a["title"], "note": a.get("note").cloned().unwrap_or_default(), "icon": a.get("icon").cloned().unwrap_or(p["icon"].clone()), "item": a }))
            .collect();
        return Ok(Answer {
            rows,
            ms: 0,
            stderr: String::new(),
        });
    }
    let src = &p["source"];
    let secs = src["timeout"].as_f64().unwrap_or(2.0);
    let out = if let Some(file) = src["file"].as_str() {
        let text = std::fs::read_to_string(expand(file)).map_err(|e| format!("{file}: {e}"))?;
        let needle = query.to_lowercase();
        let lines: Vec<&str> = text
            .lines()
            .filter(|l| l.to_lowercase().contains(&needle))
            .collect();
        (lines.join("\n"), String::new())
    } else {
        let cmd = match (src["run"].as_str(), src["url"].as_str()) {
            (Some(run), _) => argv(run, &q)?,
            (None, Some(url)) => {
                let enc = json!({ "query": encode(query) });
                vec![
                    "curl".into(),
                    "-fsSL".into(),
                    "--max-time".into(),
                    secs.to_string(),
                    fill(url, &enc),
                ]
            }
            _ => return Err("no source".into()),
        };
        static RUNS: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
        let n = RUNS.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let bin = std::env::temp_dir().join(format!("poco-bin-{}-{n}", std::process::id()));
        let mut full = sandbox(p, dir, &bin);
        if src["url"].is_string() {
            // curl comes with a url source.
            if let Some(c) = resolve("curl") {
                let _ = std::os::unix::fs::symlink(c, bin.join("curl"));
            }
        }
        full.extend(cmd);
        let child = Command::new(&full[0])
            .args(&full[1..])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .kill_on_drop(true)
            .spawn()
            .map_err(|e| format!("bwrap: {e}"));
        let done = match child {
            Ok(child) => {
                tokio::time::timeout(Duration::from_secs_f64(secs), child.wait_with_output())
                    .await
                    .map_err(|_| format!("timed out after {secs} s"))
                    .and_then(|r| r.map_err(|e| e.to_string()))
            }
            Err(e) => Err(e),
        };
        let _ = std::fs::remove_dir_all(&bin);
        let done = done?;
        let stderr = String::from_utf8_lossy(&done.stderr).trim().to_string();
        if !done.status.success() {
            let why = stderr.lines().last().map(String::from);
            return Err(why.unwrap_or_else(|| done.status.to_string()));
        }
        (String::from_utf8_lossy(&done.stdout).into_owned(), stderr)
    };
    let items = parse_output(&out.0);
    let take = if p["type"] == "answer" { 1 } else { max };
    let rows = items.into_iter().take(take).map(|i| row(p, i)).collect();
    Ok(Answer {
        rows,
        ms: u64::try_from(start.elapsed().as_millis()).unwrap_or(u64::MAX),
        stderr: out.1,
    })
}

fn encode(s: &str) -> String {
    s.bytes()
        .map(|b| match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                (b as char).to_string()
            }
            b => format!("%{b:02X}"),
        })
        .collect()
}

/// What an action does: open or copy a value, or run a command in the sandbox.
#[derive(Debug, PartialEq)]
pub enum Act {
    Open(String),
    Copy(String),
    Run(Vec<String>),
}

pub fn act(template: &str, item: &Value) -> Result<Act, String> {
    let mut a = argv(template, item)?;
    Ok(match a.first().map(String::as_str) {
        Some("open") if a.len() == 2 => Act::Open(a.remove(1)),
        Some("copy") if a.len() == 2 => Act::Copy(a.remove(1)),
        _ => Act::Run(a),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const ZOTERO: &str = r#"
name = "Zotero library"
prefix = "z"
[source]
run = './zotero.sh "{query}"'
[render]
title = "{title}"
note = "{authors} ({year})"
[actions]
enter = 'open "{pdf}"'
[permissions]
read = ["~/Zotero"]
"#;

    #[test]
    fn a_good_file_gets_its_defaults() {
        let p = check(ZOTERO).unwrap();
        assert_eq!(p["type"], "list");
        assert_eq!(p["max"], 8);
        assert_eq!(p["permissions"]["network"], "none");
        assert_eq!(p["permissions"]["read"], json!(["~/Zotero"]));
    }

    #[test]
    fn a_bad_file_lists_every_problem() {
        let problems = check("prefix = \"a b\"\ntype = \"form\"\n").unwrap_err();
        assert_eq!(problems.len(), 4, "{problems:?}");
        assert!(check("name = \"x\"\n[source]\nurl = \"http://h/{query}\"\n").is_err());
    }

    #[test]
    fn a_command_splits_like_a_shell_and_a_value_stays_one_word() {
        assert_eq!(
            words(r#"a 'b c' "d \"e\"" f\ g"#).unwrap(),
            ["a", "b c", "d \"e\"", "f g"]
        );
        assert!(words("a 'b").is_err());
        let evil = json!({ "query": "x\"; rm -rf ~; echo \"" });
        assert_eq!(
            argv(r#"./s.sh "{query}""#, &evil).unwrap(),
            ["./s.sh", "x\"; rm -rf ~; echo \""]
        );
    }

    #[test]
    fn output_is_json_lines_an_array_or_plain_lines() {
        assert_eq!(
            parse_output("{\"title\":\"a\"}\n{\"title\":\"b\"}\n").len(),
            2
        );
        assert_eq!(parse_output("[{\"title\":\"a\"}]")[0]["title"], "a");
        assert_eq!(parse_output("one\n\ntwo\n")[1]["text"], "two");
    }

    #[test]
    fn a_row_fills_its_templates_from_the_result() {
        let p = check(ZOTERO).unwrap();
        let r = row(
            &p,
            json!({ "title": "Raft", "authors": ["Ongaro", "Ousterhout"], "year": 2014 }),
        );
        assert_eq!(r["title"], "Raft");
        assert_eq!(r["note"], "Ongaro, Ousterhout (2014)");
        assert_eq!(fill("{nope} {x", &json!({})), " {x");
    }

    #[test]
    fn open_and_copy_are_poco_s_own_actions() {
        let item = json!({ "url": "https://a b" });
        assert_eq!(
            act(r#"open "{url}""#, &item).unwrap(),
            Act::Open("https://a b".into())
        );
        assert_eq!(
            act("copy {url}", &item).unwrap(),
            Act::Copy("https://a b".into())
        );
        assert_eq!(
            act("notify-send {url}", &item).unwrap(),
            Act::Run(vec!["notify-send".into(), "https://a b".into()])
        );
    }
}
