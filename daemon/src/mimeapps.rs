//! Default apps: `mimeapps.list`, `xdg-terminals.list` and the `.desktop` files they name,
//! read and edited as text so comments, other sections and order stay as the user wrote them.

use std::path::PathBuf;

const SECTION: &str = "[Default Applications]";

/// An application from a `.desktop` file.
pub struct Entry {
    pub id: String,
    pub name: String,
    pub mimes: Vec<String>,
    pub terminal: bool,
}

/// The app `mime` opens with: the first entry of its line in `[Default Applications]`.
pub fn default_for(text: &str, mime: &str) -> Option<String> {
    let mut inside = false;
    for line in text.lines() {
        let line = line.trim();
        if line.starts_with('[') {
            inside = line == SECTION;
        } else if inside
            && let Some((key, apps)) = line.split_once('=')
            && key.trim() == mime
        {
            return apps
                .split(';')
                .map(str::trim)
                .find(|a| !a.is_empty())
                .map(String::from);
        }
    }
    None
}

/// Sets each of `mimes` to open with `desktop`, in `[Default Applications]`, which is added
/// when the file has none.
pub fn set_default(text: &str, mimes: &[&str], desktop: &str) -> String {
    let mut lines: Vec<String> = text.lines().map(String::from).collect();
    for mime in mimes {
        let new = format!("{mime}={desktop};");
        let mut inside = false;
        let mut last = None;
        let mut found = false;
        for (i, line) in lines.iter_mut().enumerate() {
            let trimmed = line.trim();
            if trimmed.starts_with('[') {
                inside = trimmed == SECTION;
                if inside {
                    last = Some(i);
                }
            } else if inside {
                if !trimmed.is_empty() {
                    last = Some(i);
                }
                if trimmed
                    .split_once('=')
                    .is_some_and(|(k, _)| k.trim() == *mime)
                {
                    *line = new.clone();
                    found = true;
                }
            }
        }
        if found {
            continue;
        }
        match last {
            Some(i) => lines.insert(i + 1, new),
            None => {
                if lines.last().is_some_and(|l| !l.trim().is_empty()) {
                    lines.push(String::new());
                }
                lines.push(SECTION.into());
                lines.push(new);
            }
        }
    }
    lines.join("\n") + "\n"
}

/// The terminal `xdg-terminals.list` names first: its first line that isn't a comment.
pub fn terminal_default(text: &str) -> Option<String> {
    text.lines()
        .map(str::trim)
        .find(|l| !l.is_empty() && !l.starts_with('#'))
        .map(String::from)
}

/// `xdg-terminals.list` with `id` first and the rest as it was.
pub fn terminal_first(text: &str, id: &str) -> String {
    let mut lines: Vec<&str> = text.lines().filter(|l| l.trim() != id).collect();
    let at = lines
        .iter()
        .position(|l| !l.trim().is_empty() && !l.trim().starts_with('#'))
        .unwrap_or(lines.len());
    lines.insert(at, id);
    lines.join("\n") + "\n"
}

/// The applications in `dirs` (each an `applications` folder, the most local first): a
/// `.desktop` file hides the same name further down, and `NoDisplay` or `Hidden` leaves it out.
pub fn entries(dirs: &[PathBuf]) -> Vec<Entry> {
    let mut seen = Vec::new();
    let mut found = Vec::new();
    for dir in dirs {
        let Ok(files) = std::fs::read_dir(dir) else {
            continue;
        };
        let mut files: Vec<_> = files.flatten().map(|f| f.path()).collect();
        files.sort();
        for path in files {
            let Some(id) = path
                .file_name()
                .and_then(|n| n.to_str())
                .filter(|n| n.ends_with(".desktop"))
            else {
                continue;
            };
            if seen.iter().any(|s: &String| s == id) {
                continue;
            }
            seen.push(id.to_string());
            if let Some(entry) = std::fs::read_to_string(&path)
                .ok()
                .and_then(|text| parse(id, &text))
            {
                found.push(entry);
            }
        }
    }
    found
}

fn parse(id: &str, text: &str) -> Option<Entry> {
    let mut inside = false;
    let (mut name, mut mimes, mut categories) = (None, Vec::new(), String::new());
    for line in text.lines().map(str::trim) {
        if line.starts_with('[') {
            inside = line == "[Desktop Entry]";
        } else if inside && let Some((key, value)) = line.split_once('=') {
            match key.trim() {
                "NoDisplay" | "Hidden" if value.trim() == "true" => return None,
                "Name" => name = Some(value.trim().to_string()),
                "MimeType" => {
                    mimes = value
                        .split(';')
                        .filter(|m| !m.is_empty())
                        .map(String::from)
                        .collect();
                }
                "Categories" => categories = value.to_string(),
                _ => {}
            }
        }
    }
    Some(Entry {
        id: id.to_string(),
        name: name?,
        mimes,
        terminal: categories.split(';').any(|c| c == "TerminalEmulator"),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const LIST: &str = "# mine\n[Added Associations]\ntext/html=old.desktop;\n\n[Default Applications]\ntext/html=firefox.desktop;brave.desktop;\napplication/pdf=zathura.desktop;\n\n[Other]\nx=y\n";

    #[test]
    fn the_default_is_the_first_app_of_the_line() {
        assert_eq!(
            default_for(LIST, "text/html").as_deref(),
            Some("firefox.desktop")
        );
        assert_eq!(default_for(LIST, "image/png"), None);
        assert_eq!(default_for(LIST, "x"), None);
    }

    #[test]
    fn setting_a_default_replaces_its_line_and_keeps_the_rest() {
        let out = set_default(LIST, &["text/html"], "brave.desktop");
        assert_eq!(
            out,
            LIST.replace(
                "text/html=firefox.desktop;brave.desktop;",
                "text/html=brave.desktop;"
            )
        );
    }

    #[test]
    fn a_new_mime_type_goes_to_the_end_of_the_default_section() {
        let out = set_default(LIST, &["image/png", "image/gif"], "imv.desktop");
        let want = LIST.replace(
            "application/pdf=zathura.desktop;\n",
            "application/pdf=zathura.desktop;\nimage/png=imv.desktop;\nimage/gif=imv.desktop;\n",
        );
        assert_eq!(out, want);
    }

    #[test]
    fn a_missing_section_is_created() {
        let out = set_default(
            "[Added Associations]\na/b=c.desktop;\n",
            &["x/y"],
            "z.desktop",
        );
        assert_eq!(
            out,
            "[Added Associations]\na/b=c.desktop;\n\n[Default Applications]\nx/y=z.desktop;\n"
        );
        assert_eq!(
            set_default("", &["x/y"], "z.desktop"),
            "[Default Applications]\nx/y=z.desktop;\n"
        );
    }

    #[test]
    fn the_terminal_goes_first_and_the_rest_stays() {
        let text = "# which terminal\nfoot.desktop\nghostty.desktop\n";
        assert_eq!(
            terminal_first(text, "ghostty.desktop"),
            "# which terminal\nghostty.desktop\nfoot.desktop\n"
        );
        assert_eq!(terminal_first("", "foot.desktop"), "foot.desktop\n");
        assert_eq!(terminal_default(text).as_deref(), Some("foot.desktop"));
    }

    #[test]
    fn entries_skip_hidden_apps_and_the_first_folder_wins() {
        let root = std::env::temp_dir().join(format!("poco-apps-{}", std::process::id()));
        let (local, system) = (root.join("local"), root.join("system"));
        std::fs::create_dir_all(&local).unwrap();
        std::fs::create_dir_all(&system).unwrap();
        let put = |dir: &PathBuf, file: &str, body: &str| {
            std::fs::write(
                dir.join(file),
                format!("[Desktop Entry]\n{body}\n[Desktop Action x]\nName=Other\n"),
            )
            .unwrap();
        };
        put(
            &local,
            "a.desktop",
            "Name=Mine\nMimeType=text/plain;text/html;",
        );
        put(&system, "a.desktop", "Name=System\nMimeType=image/png;");
        put(&system, "b.desktop", "Name=Hidden\nNoDisplay=true");
        put(
            &system,
            "t.desktop",
            "Name=Term\nCategories=System;TerminalEmulator;",
        );
        std::fs::write(system.join("notes.txt"), "x").unwrap();
        let found = entries(&[local, system]);
        std::fs::remove_dir_all(&root).unwrap();
        let ids: Vec<_> = found.iter().map(|e| e.id.as_str()).collect();
        assert_eq!(ids, ["a.desktop", "t.desktop"]);
        assert_eq!(found[0].name, "Mine");
        assert_eq!(found[0].mimes, ["text/plain", "text/html"]);
        assert!(found[1].terminal);
    }
}
