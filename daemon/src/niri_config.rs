//! niri's `config.kdl`, read and edited as text so every other byte stays as the user wrote it.
//! Only the settings in `SETTINGS` are touched. The scanner knows KDL v1 just enough to find
//! nodes by path: strings, raw strings, comments, `/-` and braces.

use crate::config::{one_of, short};
use crate::keys;
use serde_json::{Map, Value, json};

/// How a setting sits in the file, and what it is when the file doesn't say.
enum Kind {
    Int(i64, i64, i64),
    Float(f64, f64, f64),
    Choice(&'static [&'static str], &'static str),
    /// `name` on its own line is on, no line is off.
    Flag,
    /// The line `name "arg"` is there exactly when the value is `when`; no line means `!when`.
    Marked(&'static str, bool),
    /// One item of the comma-separated `options` string of xkb: (value, item), "" for none.
    Xkb(&'static [(&'static str, &'static str)]),
    /// `off`, or `width 2` (thin) or `width 4` (bold) of the focus ring.
    FocusRing,
    /// The xkb `layout` string, a comma-separated list of layout codes; absent is `us`.
    Layouts,
}

struct Setting {
    key: &'static str,
    path: &'static [&'static str],
    kind: Kind,
}

const XKB: &[&str] = &["input", "keyboard", "xkb", "options"];
const XKB_VARIANT: &[&str] = &["input", "keyboard", "xkb", "variant"];

/// Every setting Settings writes into config.kdl. The `window-rule` step stands for the first
/// top-level rule with no `match`: the one that holds for every window.
const SETTINGS: &[Setting] = &[
    Setting {
        key: "keyboard.repeat_delay",
        path: &["input", "keyboard", "repeat-delay"],
        kind: Kind::Int(150, 1000, 600),
    },
    Setting {
        key: "keyboard.repeat_rate",
        path: &["input", "keyboard", "repeat-rate"],
        kind: Kind::Int(10, 60, 25),
    },
    Setting {
        key: "keyboard.compose",
        path: XKB,
        kind: Kind::Xkb(&[
            ("rwin", "compose:rwin"),
            ("ralt", "compose:ralt"),
            ("caps", "compose:caps"),
            ("", ""),
        ]),
    },
    Setting {
        key: "keyboard.caps",
        path: XKB,
        kind: Kind::Xkb(&[
            ("escape", "caps:escape"),
            ("none", "caps:none"),
            ("ctrl", "ctrl:nocaps"),
            ("", ""),
        ]),
    },
    Setting {
        key: "keyboard.layouts",
        path: &["input", "keyboard", "xkb", "layout"],
        kind: Kind::Layouts,
    },
    Setting {
        key: "keyboard.numlock",
        path: &["input", "keyboard", "numlock"],
        kind: Kind::Flag,
    },
    Setting {
        key: "keyboard.per_window",
        path: &["input", "keyboard", "track-layout"],
        kind: Kind::Marked("window", true),
    },
    Setting {
        key: "touchpad.speed",
        path: &["input", "touchpad", "accel-speed"],
        kind: Kind::Float(-1.0, 1.0, 0.0),
    },
    Setting {
        key: "touchpad.tap",
        path: &["input", "touchpad", "tap"],
        kind: Kind::Flag,
    },
    Setting {
        key: "touchpad.natural_scroll",
        path: &["input", "touchpad", "natural-scroll"],
        kind: Kind::Flag,
    },
    Setting {
        key: "touchpad.click",
        path: &["input", "touchpad", "click-method"],
        kind: Kind::Choice(&["clickfinger", "button-areas"], "clickfinger"),
    },
    Setting {
        key: "touchpad.dwt",
        path: &["input", "touchpad", "dwt"],
        kind: Kind::Flag,
    },
    Setting {
        key: "mouse.speed",
        path: &["input", "mouse", "accel-speed"],
        kind: Kind::Float(-1.0, 1.0, 0.0),
    },
    Setting {
        key: "mouse.accel",
        path: &["input", "mouse", "accel-profile"],
        kind: Kind::Marked("flat", false),
    },
    Setting {
        key: "mouse.natural_scroll",
        path: &["input", "mouse", "natural-scroll"],
        kind: Kind::Flag,
    },
    Setting {
        key: "mouse.left_handed",
        path: &["input", "mouse", "left-handed"],
        kind: Kind::Flag,
    },
    Setting {
        key: "layout.gaps",
        path: &["layout", "gaps"],
        kind: Kind::Int(0, 32, 16),
    },
    Setting {
        key: "layout.focus_ring",
        path: &["layout", "focus-ring"],
        kind: Kind::FocusRing,
    },
    Setting {
        key: "layout.center",
        path: &["layout", "center-focused-column"],
        kind: Kind::Choice(&["never", "on-overflow", "always"], "never"),
    },
    Setting {
        key: "layout.radius",
        path: &["window-rule", "geometry-corner-radius"],
        kind: Kind::Int(0, 24, 0),
    },
    Setting {
        key: "input.focus_follows_mouse",
        path: &["input", "focus-follows-mouse"],
        kind: Kind::Flag,
    },
];

const BROKEN: &str = "config.kdl has unbalanced braces or quotes; fix it there";

struct Body {
    close: usize,
    nodes: Vec<Node>,
}

struct Node {
    name: String,
    start: usize,
    name_end: usize,
    /// The end of its last argument or property.
    end: usize,
    /// The end of the node, past its body.
    stop: usize,
    body: Option<Body>,
    /// Written as `/- name`: niri ignores it.
    skipped: bool,
}

struct Scanner<'a> {
    text: &'a str,
    at: usize,
    broken: bool,
}

impl Scanner<'_> {
    fn peek(&self) -> Option<u8> {
        self.text.as_bytes().get(self.at).copied()
    }

    fn starts(&self, s: &str) -> bool {
        self.text.as_bytes()[self.at..].starts_with(s.as_bytes())
    }

    fn block_comment(&mut self) {
        let mut depth = 0;
        while self.at < self.text.len() {
            if self.starts("/*") {
                depth += 1;
                self.at += 2;
            } else if self.starts("*/") {
                depth -= 1;
                self.at += 2;
                if depth == 0 {
                    return;
                }
            } else {
                self.at += 1;
            }
        }
        self.broken = true;
    }

    /// Whitespace, newlines, `;` and comments between nodes.
    fn trivia(&mut self) {
        while let Some(c) = self.peek() {
            if c.is_ascii_whitespace() || c == b';' {
                self.at += 1;
            } else if self.starts("//") {
                self.at += self.text[self.at..]
                    .find('\n')
                    .unwrap_or(self.text.len() - self.at);
            } else if self.starts("/*") {
                self.block_comment();
            } else {
                return;
            }
        }
    }

    fn string(&mut self) {
        self.at += 1;
        while let Some(c) = self.peek() {
            self.at = (self.at + if c == b'\\' { 2 } else { 1 }).min(self.text.len());
            if c == b'"' {
                return;
            }
        }
        self.broken = true;
    }

    /// `r"…"` or `r#"…"#` at the cursor.
    fn raw_string(&self) -> Option<usize> {
        let rest = self.text[self.at..].strip_prefix('r')?;
        let hashes = rest.len() - rest.trim_start_matches('#').len();
        let body = rest[hashes..].strip_prefix('"')?;
        let close = format!("\"{}", "#".repeat(hashes));
        Some(self.at + 1 + hashes + 1 + body.find(&close).map_or(body.len(), |i| i + close.len()))
    }

    fn bare(&mut self) {
        while let Some(c) = self.peek() {
            if c.is_ascii_whitespace() || b";{}\"".contains(&c) || self.starts("//") {
                return;
            }
            self.at += 1;
            if c == b'=' {
                return;
            }
        }
    }

    fn nodes(&mut self, top: bool) -> Vec<Node> {
        let mut nodes = Vec::new();
        loop {
            self.trivia();
            match self.peek() {
                None => {
                    self.broken |= !top;
                    return nodes;
                }
                Some(b'}') if top => {
                    self.broken = true;
                    self.at += 1;
                }
                Some(b'}') => return nodes,
                Some(_) => nodes.extend(self.node()),
            }
        }
    }

    fn node(&mut self) -> Option<Node> {
        let skipped = self.starts("/-");
        if skipped {
            self.at += 2;
            self.trivia();
        }
        let start = self.at;
        if self.peek() == Some(b'"') {
            self.string();
        } else {
            self.bare();
        }
        if self.at == start {
            self.broken = true;
            self.at += 1;
            return None;
        }
        let name = self.text[start..self.at].trim_matches('"').to_string();
        let name_end = self.at;
        let mut end = self.at;
        let mut body = None;
        while let Some(c) = self.peek() {
            if c == b' ' || c == b'\t' {
                self.at += 1;
            } else if c == b'\\'
                && self.text[self.at + 1..]
                    .trim_start_matches([' ', '\t', '\r'])
                    .starts_with('\n')
            {
                self.at += 1;
                self.trivia_line();
            } else if self.starts("/*") {
                self.block_comment();
            } else if b"\r\n;}".contains(&c) || self.starts("//") {
                break;
            } else if c == b'{' {
                self.at += 1;
                let nodes = self.nodes(false);
                if self.peek() == Some(b'}') {
                    self.at += 1;
                } else {
                    self.broken = true;
                }
                body = Some(Body {
                    close: self.at - 1,
                    nodes,
                });
                break;
            } else {
                let from = self.at;
                if c == b'"' {
                    self.string();
                } else if let Some(to) = self.raw_string() {
                    self.at = to;
                } else {
                    self.bare();
                }
                if self.at == from {
                    self.at += 1;
                }
                end = self.at;
            }
        }
        Some(Node {
            name,
            start,
            name_end,
            end,
            stop: self.at,
            body,
            skipped,
        })
    }

    /// A line continuation: the backslash is behind us, skip to the next line.
    fn trivia_line(&mut self) {
        self.at += self.text[self.at..]
            .find('\n')
            .map_or(self.text.len() - self.at, |i| i + 1);
    }
}

/// The top-level nodes, and whether the whole file scanned cleanly.
fn scan(text: &str) -> (Vec<Node>, bool) {
    let mut scanner = Scanner {
        text,
        at: 0,
        broken: false,
    };
    let nodes = scanner.nodes(true);
    (nodes, !scanner.broken)
}

fn child<'a>(nodes: &'a [Node], name: &str) -> Option<&'a Node> {
    nodes.iter().find(|n| {
        !n.skipped
            && n.name == name
            && (name != "window-rule"
                || n.body
                    .as_ref()
                    .is_none_or(|b| !b.nodes.iter().any(|c| !c.skipped && c.name == "match")))
    })
}

/// The deepest node on `path` that exists, and how many steps it covers.
fn locate<'a>(top: &'a [Node], path: &[&str]) -> (Option<&'a Node>, usize) {
    let (mut found, mut covered, mut level) = (None, 0, top);
    for step in path {
        let Some(node) = child(level, step) else {
            break;
        };
        found = Some(node);
        covered += 1;
        level = node.body.as_ref().map_or(&[], |b| &b.nodes);
    }
    (found, covered)
}

fn line_start(text: &str, at: usize) -> usize {
    text[..at].rfind('\n').map_or(0, |i| i + 1)
}

fn indent(text: &str, node: &Node) -> String {
    text[line_start(text, node.start)..]
        .chars()
        .take_while(|c| *c == ' ' || *c == '\t')
        .collect()
}

/// Nothing else on the node's lines but a comment.
fn alone(text: &str, node: &Node) -> bool {
    let before = &text[line_start(text, node.start)..node.start];
    let after = text[node.stop..].lines().next().unwrap_or("");
    before.trim().is_empty() && {
        let after = after.trim().trim_start_matches(';').trim();
        after.is_empty() || after.starts_with("//")
    }
}

fn lines_of(node: &Node, text: &str) -> (usize, usize) {
    let end = text[node.stop..]
        .find('\n')
        .map_or(text.len(), |i| node.stop + i + 1);
    (line_start(text, node.start), end)
}

fn unquote(arg: &str) -> String {
    let Some(inner) = arg.strip_prefix('"') else {
        return arg.split_whitespace().next().unwrap_or("").to_string();
    };
    let mut out = String::new();
    let mut chars = inner.chars();
    while let Some(c) = chars.next() {
        match c {
            '"' => break,
            '\\' => out.extend(chars.next()),
            c => out.push(c),
        }
    }
    out
}

fn quote(s: &str) -> String {
    format!("\"{}\"", s.replace('\\', "\\\\").replace('"', "\\\""))
}

fn args<'a>(text: &'a str, node: &Node) -> &'a str {
    text[node.name_end..node.end].trim()
}

fn on_one_line(node: &Node) -> String {
    format!(
        "config.kdl has {} on one line with others; change it there",
        node.name
    )
}

fn splice(text: &str, from: usize, to: usize, with: &str) -> String {
    format!("{}{with}{}", &text[..from], &text[to..])
}

/// `a { b { leaf } }` as lines, with relative indent.
fn nested(path: &[&str], args: &str) -> Vec<String> {
    let (last, parents) = path.split_last().expect("a path has a step");
    let mut lines = vec![if args.is_empty() {
        last.to_string()
    } else {
        format!("{last} {args}")
    }];
    for parent in parents.iter().rev() {
        lines = std::iter::once(format!("{parent} {{"))
            .chain(lines.iter().map(|l| format!("    {l}")))
            .chain(["}".into()])
            .collect();
    }
    lines
}

/// Puts `lines` last in `parent`'s body, matching its other children's indent.
fn insert_child(text: &str, parent: &Node, lines: &[String]) -> String {
    let outer = indent(text, parent);
    let Some(body) = &parent.body else {
        let inner = format!("{outer}    ");
        let body: String = lines.iter().map(|l| format!("{inner}{l}\n")).collect();
        return splice(
            text,
            parent.end,
            parent.end,
            &format!(" {{\n{body}{outer}}}"),
        );
    };
    let inner = body
        .nodes
        .last()
        .filter(|n| alone(text, n))
        .map_or_else(|| format!("{outer}    "), |n| indent(text, n));
    let at = line_start(text, body.close);
    if text[at..body.close].trim().is_empty() {
        let add: String = lines.iter().map(|l| format!("{inner}{l}\n")).collect();
        return splice(text, at, at, &add);
    }
    let add: String = lines.iter().map(|l| format!("\n{inner}{l}")).collect();
    splice(text, body.close, body.close, &format!("{add}\n{outer}"))
}

/// Puts `lines` as a new top-level node before the first of `before` found (with the comment
/// lines above it), else at the end.
fn insert_top(text: &str, top: &[Node], before: &[&str], lines: &[String]) -> String {
    let block = lines.join("\n");
    let Some(anchor) = before
        .iter()
        .find_map(|name| top.iter().find(|n| !n.skipped && n.name == *name))
    else {
        let gap = if text.is_empty() { "" } else { "\n" };
        let nl = if text.is_empty() || text.ends_with('\n') {
            ""
        } else {
            "\n"
        };
        return format!("{text}{nl}{gap}{block}\n");
    };
    let mut at = line_start(text, anchor.start);
    while at > 0 {
        let above = line_start(text, at - 1);
        if !text[above..at].trim_start().starts_with("//") {
            break;
        }
        at = above;
    }
    splice(text, at, at, &format!("{block}\n\n"))
}

fn set_args(text: &str, path: &[&str], value: &str) -> Result<String, String> {
    let (top, ok) = scan(text);
    if !ok {
        return Err(BROKEN.into());
    }
    let (found, covered) = locate(&top, path);
    let Some(node) = found else {
        let rule = nested(path, value);
        return Ok(insert_rule(text, &top, path, rule));
    };
    if covered == path.len() {
        if !alone(text, node) {
            return Err(on_one_line(node));
        }
        return Ok(splice(text, node.name_end, node.end, &format!(" {value}")));
    }
    Ok(insert_child(text, node, &nested(&path[covered..], value)))
}

/// A path whose first step is missing becomes a new top-level section.
fn insert_rule(text: &str, top: &[Node], path: &[&str], mut lines: Vec<String>) -> String {
    let mut before = vec!["include"];
    if path[0] == "window-rule" {
        lines.insert(lines.len() - 1, "    clip-to-geometry true".into());
        before.insert(0, "window-rule");
    }
    insert_top(text, top, &before, &lines)
}

fn set_flag(text: &str, path: &[&str], on: bool) -> Result<String, String> {
    let (top, ok) = scan(text);
    if !ok {
        return Err(BROKEN.into());
    }
    let (found, covered) = locate(&top, path);
    match (found.filter(|_| covered == path.len()), on) {
        (Some(_), true) | (None, false) => Ok(text.to_string()),
        (Some(node), false) if !alone(text, node) => Err(on_one_line(node)),
        (Some(node), false) => {
            let (from, to) = lines_of(node, text);
            Ok(splice(text, from, to, ""))
        }
        (None, true) => set_args(text, path, ""),
    }
}

/// Replaces the item of one xkb group (or drops it), keeping the user's other options.
fn set_option(text: &str, group: &[(&str, &str)], item: &str) -> Result<String, String> {
    let (top, _) = scan(text);
    let (found, covered) = locate(&top, XKB);
    let current = found
        .filter(|_| covered == XKB.len())
        .map(|n| unquote(args(text, n)))
        .unwrap_or_default();
    let mut items: Vec<&str> = current.split(',').filter(|i| !i.is_empty()).collect();
    let at = items.iter().position(|i| group.iter().any(|(_, g)| g == i));
    items.retain(|i| !group.iter().any(|(_, g)| g == i));
    if !item.is_empty() {
        items.insert(at.unwrap_or(items.len()).min(items.len()), item);
    }
    if items.is_empty() {
        return set_flag(text, XKB, false);
    }
    set_args(text, XKB, &quote(&items.join(",")))
}

pub fn set(text: &str, key: &str, value: &Value) -> Result<String, String> {
    let setting = SETTINGS
        .iter()
        .find(|s| s.key == key)
        .ok_or_else(|| format!("{key}: unknown niri setting"))?;
    let path = setting.path;
    let bad = |what: &str| format!("{key}: expected {what}");
    match &setting.kind {
        Kind::Int(lo, hi, _) => {
            let n = value
                .as_i64()
                .filter(|n| (lo..=hi).contains(&n))
                .ok_or_else(|| bad(&format!("a whole number from {lo} to {hi}")))?;
            set_args(text, path, &n.to_string())
        }
        Kind::Float(lo, hi, _) => {
            let f = value
                .as_f64()
                .filter(|f| (lo..=hi).contains(&f))
                .ok_or_else(|| bad(&format!("a number from {lo} to {hi}")))?;
            // + 0.0 turns -0.0 into 0.0.
            set_args(
                text,
                path,
                &format!("{:?}", (f * 100.0).round() / 100.0 + 0.0),
            )
        }
        Kind::Choice(choices, _) => {
            let c = value
                .as_str()
                .filter(|c| choices.contains(c))
                .ok_or_else(|| bad(&one_of(choices)))?;
            set_args(text, path, &quote(c))
        }
        Kind::Flag => set_flag(
            text,
            path,
            value.as_bool().ok_or_else(|| bad("true or false"))?,
        ),
        Kind::Marked(arg, when) => {
            if value.as_bool().ok_or_else(|| bad("true or false"))? == *when {
                set_args(text, path, &quote(arg))
            } else {
                set_flag(text, path, false)
            }
        }
        Kind::Xkb(group) => {
            let names: Vec<&str> = group.iter().map(|(v, _)| *v).collect();
            let v = value.as_str().ok_or_else(|| bad(&one_of(&names)))?;
            let (_, item) = group
                .iter()
                .find(|(name, _)| *name == v)
                .ok_or_else(|| bad(&one_of(&names)))?;
            set_option(text, group, item)
        }
        Kind::Layouts => {
            let codes: Vec<&str> = value
                .as_array()
                .map(|items| items.iter().filter_map(Value::as_str).collect::<Vec<_>>())
                .filter(|codes| {
                    !codes.is_empty()
                        && Some(codes.len()) == value.as_array().map(Vec::len)
                        && codes.iter().all(|c| {
                            !c.is_empty()
                                && c.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_')
                        })
                })
                .ok_or_else(|| bad("a list of layout codes like [\"us\", \"it\"]"))?;
            let (top, _) = scan(text);
            let (variant, covered) = locate(&top, XKB_VARIANT);
            if variant.is_some() && covered == XKB_VARIANT.len() {
                return Err("config.kdl sets xkb variants; change layouts there".into());
            }
            set_args(text, path, &quote(&codes.join(",")))
        }
        Kind::FocusRing => {
            let off = [path, &["off"]].concat();
            let width = [path, &["width"]].concat();
            match value.as_str() {
                Some("off") => set_flag(text, &off, true),
                Some(thickness @ ("thin" | "bold")) => {
                    let text = set_flag(text, &off, false)?;
                    set_args(&text, &width, if thickness == "thin" { "2" } else { "4" })
                }
                _ => Err(bad(&one_of(&["off", "thin", "bold"]))),
            }
        }
    }
}

fn read_one(text: &str, top: &[Node], setting: &Setting) -> Value {
    let path = setting.path;
    let at = |path: &[&str]| {
        let (found, covered) = locate(top, path);
        found.filter(|_| covered == path.len())
    };
    let arg = |path: &[&str]| at(path).map(|n| args(text, n));
    match &setting.kind {
        Kind::Int(_, _, absent) => json!(
            arg(path)
                .and_then(|a| a.parse::<i64>().ok())
                .unwrap_or(*absent)
        ),
        Kind::Float(_, _, absent) => json!(
            arg(path)
                .and_then(|a| a.parse::<f64>().ok())
                .unwrap_or(*absent)
        ),
        Kind::Choice(_, absent) => json!(arg(path).map_or(absent.to_string(), unquote)),
        Kind::Flag => json!(at(path).is_some()),
        Kind::Marked(mark, when) => {
            let marked = arg(path).is_some_and(|a| unquote(a) == *mark);
            json!(if marked { *when } else { !*when })
        }
        Kind::Xkb(group) => {
            let options = arg(path).map(unquote).unwrap_or_default();
            let item = options
                .split(',')
                .find(|i| group.iter().any(|(_, g)| g == i));
            let (value, _) = group
                .iter()
                .find(|(_, g)| Some(*g) == item)
                .unwrap_or(&("", ""));
            json!(value)
        }
        Kind::Layouts => {
            let layouts: Vec<String> = arg(path)
                .map(unquote)
                .unwrap_or_default()
                .split(',')
                .map(str::trim)
                .filter(|c| !c.is_empty())
                .map(String::from)
                .collect();
            json!(if layouts.is_empty() {
                vec!["us".to_string()]
            } else {
                layouts
            })
        }
        Kind::FocusRing => {
            if at(&[path, &["off"]].concat()).is_some() {
                return json!("off");
            }
            let width = arg(&[path, &["width"]].concat()).and_then(|a| a.parse::<f64>().ok());
            json!(if width.is_some_and(|w| w <= 2.0) {
                "thin"
            } else {
                "bold"
            })
        }
    }
}

/// Every setting, as the file has it now; a setting the file doesn't mention has niri's default.
/// Besides them, `displays.main` (the output with `focus-at-startup`, or "") and `workspaces`.
pub fn read(text: &str) -> Value {
    let (top, _) = scan(text);
    let mut values: Map<String, Value> = SETTINGS
        .iter()
        .map(|s| (s.key.to_string(), read_one(text, &top, s)))
        .collect();
    let main = outputs(text).into_iter().find(|o| o.focus);
    values.insert(
        "displays.main".into(),
        json!(main.map_or(String::new(), |o| o.name)),
    );
    values.insert("workspaces".into(), json!(workspaces(text)));
    values.insert("workspaces.outputs".into(), workspace_outputs(text));
    values.into()
}

/// A bind of config.kdl: its keys as written, the action in its braces, and its line.
pub struct Bind {
    pub combo: String,
    pub action: String,
    pub line: usize,
}

fn bind_children(top: &[Node]) -> impl Iterator<Item = &Node> {
    top.iter()
        .filter(|n| !n.skipped && n.name == "binds")
        .filter_map(|n| n.body.as_ref())
        .flat_map(|b| &b.nodes)
        .filter(|n| !n.skipped)
}

fn action<'a>(text: &'a str, node: &Node) -> &'a str {
    text[node.end..node.stop]
        .trim()
        .trim_start_matches('{')
        .trim_end_matches('}')
        .trim()
        .trim_end_matches(';')
        .trim()
}

/// The binds of every top-level `binds` section; none when the file doesn't scan.
pub fn binds(text: &str) -> Vec<Bind> {
    let (top, clean) = scan(text);
    if !clean {
        return Vec::new();
    }
    bind_children(&top)
        .map(|n| Bind {
            combo: n.name.clone(),
            action: action(text, n).to_string(),
            line: text[..n.start].matches('\n').count() + 1,
        })
        .collect()
}

/// Changes the keys of the bind that has `old` to `new`, or deletes the bind when `new` is empty.
/// The bind's properties and action stay as they are.
pub fn rebind(text: &str, old: &str, new: &str) -> Result<String, String> {
    let (top, clean) = scan(text);
    if !clean {
        return Err(BROKEN.into());
    }
    let wanted = keys::normalize(old);
    let node = bind_children(&top)
        .find(|n| keys::normalize(&n.name) == wanted)
        .ok_or_else(|| format!("config.kdl has no bind on {old}"))?;
    if new.is_empty() {
        if !alone(text, node) {
            return Err(on_one_line(node));
        }
        let (from, to) = lines_of(node, text);
        return Ok(splice(text, from, to, ""));
    }
    if !keys::valid(new) {
        return Err(format!(r#"{new}: expected keys like "Mod+Shift+K""#));
    }
    let taken = keys::normalize(new);
    if let Some(other) =
        bind_children(&top).find(|n| n.start != node.start && keys::normalize(&n.name) == taken)
    {
        return Err(format!(
            "config.kdl binds {new} to {} already",
            action(text, other)
        ));
    }
    Ok(splice(text, node.start, node.name_end, new))
}

/// Where a bind deleted after the node `prev` (or first, with none) goes back: past its lines, or
/// past the block's opening line.
fn anchor(text: &str, block: &Node, prev: Option<&Node>) -> Result<usize, String> {
    if let Some(n) = prev {
        return Ok(lines_of(n, text).1);
    }
    let open = block.name_end + text[block.name_end..].find('{').ok_or(BROKEN)?;
    match text[open..].find('\n') {
        Some(i) if open + i < block.stop => Ok(open + i + 1),
        _ => Err(on_one_line(block)),
    }
}

/// What deleting the bind on `old` takes away, for `restore_bind`: its lines, the name of the
/// node before it in its block (empty when it's the first), and how many lines (comments,
/// blanks) sat between that node and it.
pub fn bind_lines(text: &str, old: &str) -> Option<(String, String, usize)> {
    let (top, clean) = scan(text);
    if !clean {
        return None;
    }
    let wanted = keys::normalize(old);
    let is_it = |n: &Node| !n.skipped && keys::normalize(&n.name) == wanted;
    let block = top
        .iter()
        .filter(|n| !n.skipped && n.name == "binds")
        .find(|n| n.body.as_ref().is_some_and(|b| b.nodes.iter().any(is_it)))?;
    let nodes = &block.body.as_ref()?.nodes;
    let at = nodes.iter().position(is_it)?;
    let prev = at.checked_sub(1).map(|i| &nodes[i]);
    let (from, to) = lines_of(&nodes[at], text);
    let base = anchor(text, block, prev).ok()?;
    let gap = text[base.min(from)..from].matches('\n').count();
    let name = prev.map_or("", |n| n.name.as_str());
    Some((text[from..to].to_string(), name.to_string(), gap))
}

/// Puts back the lines of a bind `rebind` deleted, where `bind_lines` saw them: `gap` comment or
/// blank lines past the node named `after`, or past the start of `binds` when `after` is empty.
/// When that node is gone, it goes last.
pub fn restore_bind(text: &str, lines: &str, after: &str, gap: usize) -> Result<String, String> {
    let (top, clean) = scan(text);
    if !clean {
        return Err(BROKEN.into());
    }
    let combo = scan(lines)
        .0
        .first()
        .map(|n| n.name.clone())
        .ok_or("no bind to put back")?;
    let taken = keys::normalize(&combo);
    if let Some(other) = bind_children(&top).find(|n| keys::normalize(&n.name) == taken) {
        return Err(format!(
            "config.kdl binds {combo} to {} already",
            action(text, other)
        ));
    }
    let blocks: Vec<_> = top
        .iter()
        .filter(|n| !n.skipped && n.name == "binds")
        .collect();
    let found = blocks.iter().find_map(|block| {
        let nodes = &block.body.as_ref()?.nodes;
        match nodes.iter().find(|n| n.name == after) {
            Some(n) => Some((*block, Some(n))),
            None => after.is_empty().then_some((*block, None)),
        }
    });
    let mut at = match (found, blocks.last()) {
        (Some((block, prev)), _) => anchor(text, block, prev)?,
        (None, Some(block)) => {
            let close = line_start(text, block.body.as_ref().ok_or(BROKEN)?.close);
            if close <= block.start {
                return Err(on_one_line(block));
            }
            close
        }
        (None, None) => return Err("config.kdl has no binds block".into()),
    };
    if found.is_some() {
        for _ in 0..gap {
            let line = text[at..].split_inclusive('\n').next().unwrap_or("");
            let rest = line.trim();
            if !(rest.is_empty() || rest.starts_with("//")) {
                break;
            }
            at += line.len();
        }
    }
    Ok(splice(text, at, at, lines))
}

/// An `output` node of config.kdl: what the displays page can change besides mode and scale
/// (those come from niri itself).
#[derive(Debug, PartialEq)]
pub struct OutputConf {
    pub name: String,
    pub vrr: bool,
    pub position: Option<(i64, i64)>,
    /// `focus-at-startup`: the main display.
    pub focus: bool,
}

pub enum OutputField {
    Mode(u32, u32, u32),
    Scale(f64),
    Vrr(bool),
    Position(i64, i64),
    /// `focus-at-startup` here, and nowhere else when on.
    Main(bool),
}

/// A mode as niri prints and reads it: `2560x1600@60.000`, the refresh rate given in mHz.
pub fn mode_arg(w: u32, h: u32, mhz: u32) -> String {
    format!("{w}x{h}@{}.{:03}", mhz / 1000, mhz % 1000)
}

fn output_nodes<'a>(text: &str, top: &'a [Node]) -> Vec<(String, &'a Node)> {
    top.iter()
        .filter(|n| !n.skipped && n.name == "output")
        .map(|n| (unquote(args(text, n)), n))
        .collect()
}

fn inner<'a>(node: &'a Node, name: &str) -> Option<&'a Node> {
    node.body.as_ref().and_then(|b| child(&b.nodes, name))
}

fn position(args: &str) -> Option<(i64, i64)> {
    let get = |axis: &str| {
        args.split_whitespace()
            .find_map(|t| t.strip_prefix(axis)?.strip_prefix('=')?.parse().ok())
    };
    Some((get("x")?, get("y")?))
}

/// The `output` nodes of config.kdl; none when the file doesn't scan.
pub fn outputs(text: &str) -> Vec<OutputConf> {
    let (top, clean) = scan(text);
    if !clean {
        return Vec::new();
    }
    output_nodes(text, &top)
        .into_iter()
        .map(|(name, node)| OutputConf {
            name,
            vrr: inner(node, "variable-refresh-rate").is_some(),
            position: inner(node, "position").and_then(|n| position(args(text, n))),
            focus: inner(node, "focus-at-startup").is_some(),
        })
        .collect()
}

/// Puts `block` on the lines after `node`, behind `gap` (a blank line, or nothing).
fn insert_after(text: &str, node: &Node, block: &str, gap: &str) -> String {
    let (_, end) = lines_of(node, text);
    let nl = if text[..end].ends_with('\n') {
        ""
    } else {
        "\n"
    };
    splice(text, end, end, &format!("{nl}{gap}{block}\n"))
}

/// The text with an `output` node for `name`: a new one goes after the last, else before the
/// include.
fn with_output(text: &str, name: &str) -> Result<String, String> {
    let (top, clean) = scan(text);
    if !clean {
        return Err(BROKEN.into());
    }
    let outputs = output_nodes(text, &top);
    if outputs.iter().any(|(n, _)| n == name) {
        return Ok(text.to_string());
    }
    let block = format!("output {} {{\n}}", quote(name));
    Ok(match outputs.last() {
        Some((_, last)) => insert_after(text, last, &block, "\n"),
        None => insert_top(text, &top, &["include"], &[block]),
    })
}

/// Edits the node `key` of the output `name`, which exists by now.
fn edit_output(
    text: &str,
    name: &str,
    key: &str,
    edit: impl FnOnce(&str, &Node, Option<&Node>) -> Result<String, String>,
) -> Result<String, String> {
    let (top, clean) = scan(text);
    if !clean {
        return Err(BROKEN.into());
    }
    let (_, node) = output_nodes(text, &top)
        .into_iter()
        .find(|(n, _)| n == name)
        .ok_or_else(|| format!("config.kdl has no output {name}"))?;
    edit(text, node, inner(node, key))
}

fn put_in_output(text: &str, name: &str, key: &str, value: &str) -> Result<String, String> {
    edit_output(text, name, key, |text, output, found| match found {
        Some(n) if !alone(text, n) => Err(on_one_line(n)),
        Some(n) => Ok(splice(text, n.name_end, n.end, &format!(" {value}"))),
        None => Ok(insert_child(text, output, &[format!("{key} {value}")])),
    })
}

/// A flag stays as it is when on, so `variable-refresh-rate on-demand=true` keeps its property.
fn flag_in_output(text: &str, name: &str, key: &str, on: bool) -> Result<String, String> {
    edit_output(text, name, key, |text, output, found| match (found, on) {
        (Some(_), true) | (None, false) => Ok(text.to_string()),
        (Some(n), false) if !alone(text, n) => Err(on_one_line(n)),
        (Some(n), false) => {
            let (from, to) = lines_of(n, text);
            Ok(splice(text, from, to, ""))
        }
        (None, true) => Ok(insert_child(text, output, &[key.to_string()])),
    })
}

/// Writes one field of the output `name`, creating its node when the file has none.
pub fn set_output(text: &str, name: &str, field: &OutputField) -> Result<String, String> {
    let text = with_output(text, name)?;
    match field {
        OutputField::Mode(w, h, mhz) => {
            put_in_output(&text, name, "mode", &quote(&mode_arg(*w, *h, *mhz)))
        }
        OutputField::Scale(s) if (0.1..=10.0).contains(s) => {
            put_in_output(&text, name, "scale", &format!("{s:?}"))
        }
        OutputField::Scale(_) => Err("scale: expected a number from 0.1 to 10".into()),
        OutputField::Vrr(on) => flag_in_output(&text, name, "variable-refresh-rate", *on),
        OutputField::Position(x, y) => {
            put_in_output(&text, name, "position", &format!("x={x} y={y}"))
        }
        OutputField::Main(on) => {
            let mut text = flag_in_output(&text, name, "focus-at-startup", *on)?;
            if *on {
                for other in outputs(&text).iter().filter(|o| o.focus && o.name != name) {
                    text = flag_in_output(&text, &other.name, "focus-at-startup", false)?;
                }
            }
            Ok(text)
        }
    }
}

fn workspace_nodes<'a>(text: &str, top: &'a [Node]) -> Vec<(String, &'a Node)> {
    top.iter()
        .filter(|n| !n.skipped && n.name == "workspace")
        .map(|n| (unquote(args(text, n)), n))
        .collect()
}

/// The named workspaces of config.kdl, in order; none when the file doesn't scan.
pub fn workspaces(text: &str) -> Vec<String> {
    let (top, clean) = scan(text);
    if !clean {
        return Vec::new();
    }
    workspace_nodes(text, &top)
        .into_iter()
        .map(|(name, _)| name)
        .collect()
}

/// `{name: output}` for the workspaces that have an `open-on-output`.
fn workspace_outputs(text: &str) -> Value {
    let (top, clean) = scan(text);
    if !clean {
        return json!({});
    }
    workspace_nodes(text, &top)
        .into_iter()
        .filter_map(|(name, n)| {
            let output = unquote(args(text, inner(n, "open-on-output")?));
            Some((name, json!(output)))
        })
        .collect::<Map<_, _>>()
        .into()
}

fn workspace_edit<T>(
    text: &str,
    name: &str,
    edit: impl FnOnce(&[Node], &[(String, &Node)], usize) -> Result<T, String>,
) -> Result<T, String> {
    let (top, clean) = scan(text);
    if !clean {
        return Err(BROKEN.into());
    }
    let nodes = workspace_nodes(text, &top);
    let at = nodes
        .iter()
        .position(|(n, _)| n == name)
        .ok_or_else(|| format!("config.kdl has no workspace named {name}"))?;
    edit(&top, &nodes, at)
}

fn free_name(text: &str, name: &str) -> Result<(), String> {
    if name.is_empty() {
        return Err("A workspace needs a name".into());
    }
    if workspaces(text).iter().any(|w| w == name) {
        return Err(format!("There is a workspace named {name} already"));
    }
    Ok(())
}

/// A new `workspace` node after the last one, else before the include.
pub fn add_workspace(text: &str, name: &str) -> Result<String, String> {
    let (top, clean) = scan(text);
    if !clean {
        return Err(BROKEN.into());
    }
    free_name(text, name)?;
    let line = format!("workspace {}", quote(name));
    Ok(match workspace_nodes(text, &top).last() {
        Some((_, last)) => insert_after(text, last, &line, ""),
        None => insert_top(text, &top, &["include"], &[line]),
    })
}

/// Deletes the node and its body. The binds and rules that name it stay.
pub fn remove_workspace(text: &str, name: &str) -> Result<String, String> {
    workspace_edit(text, name, |_, nodes, at| {
        let node = nodes[at].1;
        if !alone(text, node) {
            return Err(on_one_line(node));
        }
        let (from, to) = lines_of(node, text);
        Ok(splice(text, from, to, ""))
    })
}

/// Puts the node, whole and with its body, at index `to` (clamped to the last): before the
/// workspace that is there now when moving up, after it when moving down.
pub fn move_workspace(text: &str, name: &str, to: usize) -> Result<String, String> {
    workspace_edit(text, name, |_, nodes, at| {
        let to = to.min(nodes.len() - 1);
        if to == at {
            return Ok(text.to_string());
        }
        for n in [nodes[at].1, nodes[to].1] {
            if !alone(text, n) {
                return Err(on_one_line(n));
            }
        }
        let (a, b) = lines_of(nodes[at].1, text);
        let (c, d) = lines_of(nodes[to].1, text);
        let mut moved = text[a..b].to_string();
        if !moved.ends_with('\n') {
            moved.push('\n');
        }
        let rest = format!("{}{}", &text[..a], &text[b..]);
        let landing = if to < at { c } else { d - (b - a) };
        let lead = if landing == rest.len() && !rest.ends_with('\n') {
            "\n"
        } else {
            ""
        };
        Ok(format!(
            "{}{lead}{moved}{}",
            &rest[..landing],
            &rest[landing..]
        ))
    })
}

/// Sets the display the workspace opens on (`open-on-output`), or clears it with "".
pub fn set_workspace_output(text: &str, name: &str, output: &str) -> Result<String, String> {
    workspace_edit(text, name, |_, nodes, at| {
        let node = nodes[at].1;
        match (inner(node, "open-on-output"), output.is_empty()) {
            (None, true) => Ok(text.to_string()),
            (Some(n), _) if !alone(text, n) => Err(on_one_line(n)),
            (Some(n), true) => {
                let (from, to) = lines_of(n, text);
                let out = splice(text, from, to, "");
                let (top, _) = scan(&out);
                let node = workspace_nodes(&out, &top)[at].1;
                if node.body.as_ref().is_some_and(|b| b.nodes.is_empty()) {
                    return Ok(splice(&out, node.end, node.stop, ""));
                }
                Ok(out)
            }
            (Some(n), false) => Ok(splice(
                text,
                n.name_end,
                n.end,
                &format!(" {}", quote(output)),
            )),
            (None, false) => Ok(insert_child(
                text,
                node,
                &[format!("open-on-output {}", quote(output))],
            )),
        }
    })
}

/// The nodes that name a workspace by its first argument.
const WORKSPACE_REFERENCES: &[&str] = &[
    "focus-workspace",
    "move-column-to-workspace",
    "move-window-to-workspace",
    "open-on-workspace",
];

/// The byte range of the quoted first argument of `node`, quotes included.
fn first_string(text: &str, node: &Node) -> Option<(usize, usize)> {
    let rest = &text[node.name_end..node.end];
    let from = node.name_end + rest.len() - rest.trim_start().len();
    if !text[from..node.end].starts_with('"') {
        return None;
    }
    let mut at = from + 1;
    while at < node.end {
        match text.as_bytes()[at] {
            b'\\' => at += 2,
            b'"' => return Some((from, at + 1)),
            _ => at += 1,
        }
    }
    None
}

fn references(text: &str, nodes: &[Node], old: &str, found: &mut Vec<(usize, usize)>) {
    for node in nodes {
        if WORKSPACE_REFERENCES.contains(&node.name.as_str())
            && let Some((from, to)) = first_string(text, node)
            && unquote(&text[from..to]) == old
        {
            found.push((from, to));
        }
        if let Some(body) = &node.body {
            references(text, &body.nodes, old, found);
        }
    }
}

/// Renames the node and the binds and rules that name it by their first argument.
pub fn rename_workspace(text: &str, old: &str, new: &str) -> Result<String, String> {
    if old != new {
        free_name(text, new)?;
    }
    workspace_edit(text, old, |top, nodes, at| {
        let node = nodes[at].1;
        let mut edits = Vec::new();
        references(text, top, old, &mut edits);
        edits.push((node.name_end, node.end));
        edits.sort_unstable();
        let mut out = text.to_string();
        for (from, to) in edits.into_iter().rev() {
            let with = if from == node.name_end {
                format!(" {}", quote(new))
            } else {
                quote(new)
            };
            out = splice(&out, from, to, &with);
        }
        Ok(out)
    })
}

/// The text without the lines of the settings, trimmed, and without lines that only open or
/// close a block, so a block that appears around a new setting isn't a change of its own.
fn rest(text: &str) -> Vec<String> {
    let (top, _) = scan(text);
    let mut cut: Vec<(usize, usize)> = SETTINGS
        .iter()
        .flat_map(|s| {
            let paths = match s.kind {
                Kind::FocusRing => vec![[s.path, &["off"]].concat(), [s.path, &["width"]].concat()],
                _ => vec![s.path.to_vec()],
            };
            paths.into_iter().filter_map(|p| {
                let (found, covered) = locate(&top, &p);
                found
                    .filter(|_| covered == p.len())
                    .map(|n| lines_of(n, text))
            })
        })
        .collect();
    cut.sort_unstable();
    let mut kept = Vec::new();
    let mut at = 0;
    for (from, to) in cut {
        kept.push(&text[at..from.max(at)]);
        at = to.max(at);
    }
    kept.push(&text[at..]);
    kept.concat()
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty() && *l != "}" && !l.ends_with('{'))
        .map(String::from)
        .collect()
}

/// The settings that differ between two versions of config.kdl, by short name ("touchpad tap"),
/// and "niri config" when something else changed too. None when either doesn't scan.
pub fn changed(old: &str, new: &str) -> Option<Vec<String>> {
    if !scan(old).1 || !scan(new).1 {
        return None;
    }
    let (before, after) = (read(old), read(new));
    let mut names: Vec<String> = SETTINGS
        .iter()
        .filter(|s| before[s.key] != after[s.key])
        .map(|s| short(s.key))
        .collect();
    if rest(old) != rest(new) {
        names.push("niri config".into());
    }
    Some(names)
}

#[cfg(test)]
mod tests {
    use super::*;

    const MICHELE: &str = r#"input {
    keyboard {
        xkb {
            layout "us"
            options "compose:rwin"
        }
    }

    touchpad {
        tap
        dwt
        natural-scroll
        accel-speed 0.2
        click-method "clickfinger"
        scroll-method "two-finger"
    }

    focus-follows-mouse
}

layout {
    gaps 8
    border {
        width 2
    }
}

window-rule {
    geometry-corner-radius 4
    clip-to-geometry true
}

window-rule {
    match app-id="foo"
    open-fullscreen true
}

// poco's keys.
include optional=true "poco.kdl"
"#;

    fn set_ok(text: &str, key: &str, value: Value) -> String {
        set(text, key, &value).unwrap()
    }

    #[test]
    fn reads_the_values_of_a_real_config_and_defaults_for_the_rest() {
        let v = read(MICHELE);
        assert_eq!(v["keyboard.compose"], "rwin");
        assert_eq!(v["keyboard.caps"], "");
        assert_eq!(v["touchpad.tap"], true);
        assert_eq!(v["touchpad.speed"], 0.2);
        assert_eq!(v["touchpad.click"], "clickfinger");
        assert_eq!(v["input.focus_follows_mouse"], true);
        assert_eq!(v["layout.gaps"], 8);
        assert_eq!(v["layout.radius"], 4);
        assert_eq!(v["layout.focus_ring"], "bold");
        assert_eq!(v["keyboard.repeat_delay"], 600);
        assert_eq!(v["mouse.accel"], true);
        assert_eq!(v["keyboard.per_window"], false);
    }

    #[test]
    fn setting_a_value_changes_only_its_line() {
        let out = set_ok(MICHELE, "layout.gaps", json!(12));
        assert_eq!(out, MICHELE.replace("gaps 8", "gaps 12"));
        let out = set_ok(MICHELE, "touchpad.speed", json!(-0.35));
        assert_eq!(out, MICHELE.replace("accel-speed 0.2", "accel-speed -0.35"));
        let out = set_ok(MICHELE, "touchpad.speed", json!(0));
        assert!(out.contains("accel-speed 0.0\n"));
    }

    #[test]
    fn every_setting_sets_and_reads_back() {
        let cases = [
            ("keyboard.repeat_delay", json!(300)),
            ("keyboard.repeat_rate", json!(40)),
            ("keyboard.compose", json!("ralt")),
            ("keyboard.caps", json!("escape")),
            ("keyboard.numlock", json!(true)),
            ("keyboard.per_window", json!(true)),
            ("touchpad.speed", json!(0.5)),
            ("touchpad.tap", json!(false)),
            ("touchpad.natural_scroll", json!(false)),
            ("touchpad.click", json!("button-areas")),
            ("touchpad.dwt", json!(false)),
            ("mouse.speed", json!(-0.5)),
            ("mouse.accel", json!(false)),
            ("mouse.natural_scroll", json!(true)),
            ("mouse.left_handed", json!(true)),
            ("layout.gaps", json!(0)),
            ("layout.focus_ring", json!("off")),
            ("layout.center", json!("always")),
            ("layout.radius", json!(12)),
            ("input.focus_follows_mouse", json!(false)),
        ];
        for text in [MICHELE, ""] {
            for (key, value) in &cases {
                let out = set_ok(text, key, value.clone());
                assert_eq!(read(&out)[*key], *value, "{key} from {text:?}");
                assert!(scan(&out).1, "{key} left the file unbalanced");
            }
        }
    }

    #[test]
    fn a_setting_goes_back_to_its_default_when_unset() {
        let on = set_ok("", "mouse.left_handed", json!(true));
        assert_eq!(on, "input {\n    mouse {\n        left-handed\n    }\n}\n");
        assert_eq!(
            set_ok(&on, "mouse.left_handed", json!(false)),
            "input {\n    mouse {\n    }\n}\n"
        );
        let flat = set_ok("", "mouse.accel", json!(false));
        assert_eq!(read(&flat)["mouse.accel"], false);
        assert_eq!(
            read(&set_ok(&flat, "mouse.accel", json!(true)))["mouse.accel"],
            true
        );
        let window = set_ok("", "keyboard.per_window", json!(true));
        assert!(window.contains("track-layout \"window\""));
        assert!(!set_ok(&window, "keyboard.per_window", json!(false)).contains("track-layout"));
    }

    #[test]
    fn a_trailing_comment_and_odd_spacing_survive() {
        let text = "layout {\n\tgaps   8   // tight\n}\n";
        assert_eq!(
            set_ok(text, "layout.gaps", json!(10)),
            "layout {\n\tgaps 10   // tight\n}\n"
        );
    }

    #[test]
    fn a_new_setting_is_added_last_in_its_block_with_its_siblings_indent() {
        let text = "input {\n  touchpad {\n    tap\n  }\n}\n";
        assert_eq!(
            set_ok(text, "touchpad.dwt", json!(true)),
            "input {\n  touchpad {\n    tap\n    dwt\n  }\n}\n"
        );
    }

    #[test]
    fn a_new_section_goes_before_the_include_and_its_comment() {
        let out = set_ok(
            "a 1\n\n// poco's\ninclude \"poco.kdl\"\n",
            "layout.gaps",
            json!(4),
        );
        assert_eq!(
            out,
            "a 1\n\nlayout {\n    gaps 4\n}\n\n// poco's\ninclude \"poco.kdl\"\n"
        );
        let out = set_ok("a 1\n", "layout.gaps", json!(4));
        assert_eq!(out, "a 1\n\nlayout {\n    gaps 4\n}\n");
    }

    #[test]
    fn turning_a_flag_off_deletes_its_line_and_keeps_properties_when_on() {
        let text = "input {\n    focus-follows-mouse max-scroll-amount=\"0%\"\n    x\n}\n";
        assert_eq!(set_ok(text, "input.focus_follows_mouse", json!(true)), text);
        assert_eq!(
            set_ok(text, "input.focus_follows_mouse", json!(false)),
            "input {\n    x\n}\n"
        );
    }

    #[test]
    fn braces_in_strings_and_comments_do_not_count() {
        let text = "spawn \"echo }{\" // }\n/* { */ layout {\n    gaps 1\n}\nr#\"}\"#\n";
        assert!(scan(text).1);
        assert_eq!(read(text)["layout.gaps"], 1);
        assert_eq!(
            set_ok(text, "layout.gaps", json!(2)),
            text.replace("gaps 1", "gaps 2")
        );
    }

    #[test]
    fn a_slashdashed_node_is_ignored() {
        let text = "/- layout {\n    gaps 1\n}\nlayout {\n    gaps 2\n}\n";
        assert_eq!(read(text)["layout.gaps"], 2);
        assert_eq!(
            set_ok(text, "layout.gaps", json!(3)),
            text.replace("gaps 2", "gaps 3")
        );
    }

    #[test]
    fn xkb_options_of_one_group_change_and_the_others_stay() {
        let text = "input {\n    keyboard {\n        xkb {\n            options \"grp:alt_shift_toggle,compose:rwin\"\n        }\n    }\n}\n";
        let out = set_ok(text, "keyboard.compose", json!("caps"));
        assert!(out.contains("options \"grp:alt_shift_toggle,compose:caps\""));
        let out = set_ok(&out, "keyboard.caps", json!("ctrl"));
        assert!(out.contains("options \"grp:alt_shift_toggle,compose:caps,ctrl:nocaps\""));
        assert_eq!(read(&out)["keyboard.compose"], "caps");
        assert_eq!(read(&out)["keyboard.caps"], "ctrl");
        let out = set_ok(&out, "keyboard.compose", json!(""));
        assert!(out.contains("options \"grp:alt_shift_toggle,ctrl:nocaps\""));
    }

    #[test]
    fn layouts_list_round_trips() {
        assert_eq!(read("")["keyboard.layouts"], json!(["us"]));
        assert_eq!(read(MICHELE)["keyboard.layouts"], json!(["us"]));
        let out = set_ok(MICHELE, "keyboard.layouts", json!(["us", "it"]));
        assert!(out.contains("layout \"us,it\""));
        assert_eq!(read(&out)["keyboard.layouts"], json!(["us", "it"]));
        assert_eq!(
            read(&set_ok("", "keyboard.layouts", json!(["de"])))["keyboard.layouts"],
            json!(["de"])
        );
    }

    #[test]
    fn layouts_refused_with_variants() {
        let text = "input {\n    keyboard {\n        xkb {\n            layout \"us\"\n            variant \"intl\"\n        }\n    }\n}\n";
        let err = set(text, "keyboard.layouts", &json!(["us", "it"])).unwrap_err();
        assert_eq!(err, "config.kdl sets xkb variants; change layouts there");
        assert!(set(MICHELE, "keyboard.layouts", &json!([])).is_err());
    }

    #[test]
    fn an_empty_xkb_options_string_drops_the_line() {
        let out = set_ok(MICHELE, "keyboard.compose", json!(""));
        assert_eq!(
            out,
            MICHELE.replace("            options \"compose:rwin\"\n", "")
        );
        assert_eq!(set_ok("", "keyboard.compose", json!("")), "");
    }

    #[test]
    fn the_focus_ring_round_trips_through_off_thin_and_bold() {
        let off = set_ok(MICHELE, "layout.focus_ring", json!("off"));
        assert!(off.contains("focus-ring {\n        off\n    }"));
        assert_eq!(read(&off)["layout.focus_ring"], "off");
        let thin = set_ok(&off, "layout.focus_ring", json!("thin"));
        assert!(!thin.contains("off"));
        assert!(thin.contains("width 2"));
        assert_eq!(read(&thin)["layout.focus_ring"], "thin");
        let bold = set_ok(&thin, "layout.focus_ring", json!("bold"));
        assert_eq!(read(&bold)["layout.focus_ring"], "bold");
    }

    #[test]
    fn the_corner_radius_belongs_to_the_rule_with_no_match() {
        assert_eq!(
            set_ok(MICHELE, "layout.radius", json!(8)),
            MICHELE.replace("radius 4", "radius 8")
        );
        let only_matched = "window-rule {\n    match app-id=\"x\"\n}\n\ninclude \"p.kdl\"\n";
        let out = set_ok(only_matched, "layout.radius", json!(6));
        assert_eq!(
            out,
            "window-rule {\n    geometry-corner-radius 6\n    clip-to-geometry true\n}\n\nwindow-rule {\n    match app-id=\"x\"\n}\n\ninclude \"p.kdl\"\n"
        );
        assert_eq!(read(only_matched)["layout.radius"], 0);
    }

    #[test]
    fn a_node_that_shares_its_line_is_refused() {
        let err = set(
            "layout { gaps 8; center-focused-column \"never\" }\n",
            "layout.gaps",
            &json!(4),
        )
        .unwrap_err();
        assert_eq!(
            err,
            "config.kdl has gaps on one line with others; change it there"
        );
    }

    #[test]
    fn a_broken_file_and_bad_values_are_refused() {
        assert_eq!(
            set("layout {\n", "layout.gaps", &json!(4)).unwrap_err(),
            BROKEN
        );
        assert_eq!(
            set("", "layout.nope", &json!(4)).unwrap_err(),
            "layout.nope: unknown niri setting"
        );
        assert_eq!(
            set("", "layout.gaps", &json!(40)).unwrap_err(),
            "layout.gaps: expected a whole number from 0 to 32"
        );
        assert_eq!(
            set("", "layout.center", &json!("sometimes")).unwrap_err(),
            "layout.center: expected \"never\", \"on-overflow\" or \"always\""
        );
        assert_eq!(
            set("", "touchpad.tap", &json!("yes")).unwrap_err(),
            "touchpad.tap: expected true or false"
        );
    }

    #[test]
    fn changed_names_the_settings_and_notes_other_edits() {
        let new = set_ok(
            &set_ok(MICHELE, "layout.gaps", json!(12)),
            "touchpad.tap",
            json!(false),
        );
        assert_eq!(
            changed(MICHELE, &new).unwrap(),
            ["touchpad tap", "layout gaps"]
        );
        let first = set_ok(MICHELE, "mouse.left_handed", json!(true));
        assert_eq!(changed(MICHELE, &first).unwrap(), ["mouse left handed"]);
        let edited = MICHELE.replace("// poco's keys.", "// poco's keys, edited.");
        assert_eq!(changed(MICHELE, &edited).unwrap(), ["niri config"]);
        assert_eq!(changed(MICHELE, MICHELE).unwrap(), Vec::<String>::new());
        assert!(changed(MICHELE, "layout {").is_none());
    }

    const BINDS: &str = "binds {\n    Mod+T repeat=false { spawn \"ghostty\"; }\n    // a note\n    Mod+Shift+E { quit; }\n    /- Mod+X { close-window; }\n    Print { screenshot; }\n    Mod+Left {\n        focus-column-left\n    }\n}\n";

    #[test]
    fn binds_lists_every_child() {
        let found: Vec<_> = binds(BINDS)
            .into_iter()
            .map(|b| (b.combo, b.action, b.line))
            .collect();
        assert_eq!(
            found,
            [
                ("Mod+T".to_string(), "spawn \"ghostty\"".to_string(), 2),
                ("Mod+Shift+E".to_string(), "quit".to_string(), 4),
                ("Print".to_string(), "screenshot".to_string(), 6),
                ("Mod+Left".to_string(), "focus-column-left".to_string(), 7),
            ]
        );
        assert!(binds("binds {").is_empty());
    }

    #[test]
    fn rebind_keeps_properties_and_action() {
        let out = rebind(BINDS, "Super+t", "Ctrl+Alt+T").unwrap();
        assert!(out.contains("    Ctrl+Alt+T repeat=false { spawn \"ghostty\"; }\n"));
        assert_eq!(out.len(), BINDS.len() + 5);
    }

    #[test]
    fn rebind_to_empty_deletes_the_line() {
        let out = rebind(BINDS, "Mod+Shift+E", "").unwrap();
        assert!(!out.contains("quit"));
        assert!(out.contains("// a note\n    /- Mod+X"));
        let multi = rebind(BINDS, "Mod+Left", "").unwrap();
        assert!(
            !multi.contains("focus-column-left") && multi.ends_with("Print { screenshot; }\n}\n")
        );
    }

    #[test]
    fn a_deleted_bind_comes_back_where_it_was() {
        let commented = BINDS.replace("binds {\n", "binds {\n    // mine\n");
        for text in [BINDS, commented.as_str()] {
            for combo in ["Mod+T", "Mod+Shift+E", "Print", "Mod+Left"] {
                let (lines, after, gap) = bind_lines(text, combo).unwrap();
                let gone = rebind(text, combo, "").unwrap();
                assert_eq!(restore_bind(&gone, &lines, &after, gap).unwrap(), text);
            }
        }
        let (lines, _, _) = bind_lines(BINDS, "Mod+Shift+E").unwrap();
        let gone = rebind(BINDS, "Mod+Shift+E", "").unwrap();
        let moved = restore_bind(&gone, &lines, "Mod+Gone", 1).unwrap();
        assert!(moved.ends_with("    Mod+Shift+E { quit; }\n}\n"));
        assert_eq!(
            restore_bind(BINDS, &lines, "", 0).unwrap_err(),
            "config.kdl binds Mod+Shift+E to quit already"
        );
    }

    #[test]
    fn rebind_refuses_a_clash() {
        assert_eq!(
            rebind(BINDS, "Mod+T", "Mod+Shift+E").unwrap_err(),
            "config.kdl binds Mod+Shift+E to quit already"
        );
        assert!(rebind(BINDS, "Mod+Q", "Mod+K").is_err());
        assert!(rebind(BINDS, "Mod+T", "K").is_err());
    }

    const DESK: &str = r#"input {
    focus-follows-mouse
}

output "eDP-1" {
    mode "2560x1600"
    scale 1.25
    variable-refresh-rate on-demand=true
    focus-at-startup
}

layout {
    gaps 8
}

workspace "term"
workspace "notes"
// the browser
workspace "browser" {
    open-on-output "eDP-1"
}

window-rule {
    match app-id="^zen$"
    open-on-workspace "browser"
}

window-rule {
    match app-id="^notes$"
    open-on-workspace "notes"
}

binds {
    Mod+1 { focus-workspace "term"; }
    Mod+2 { focus-workspace "notes"; }
    Mod+3 { focus-workspace "browser"; }
    Mod+5 { focus-workspace 5; }
    Mod+Shift+1 { move-column-to-workspace "term"; }
    Mod+Shift+2 { move-window-to-workspace "notes"; }
    Mod+T { spawn "term"; }
}

include optional=true "poco.kdl"
"#;

    #[test]
    fn mode_written_with_three_decimals() {
        assert_eq!(mode_arg(2560, 1600, 59_940), "2560x1600@59.940");
        assert_eq!(mode_arg(1920, 1080, 60_000), "1920x1080@60.000");
        let out = set_output(DESK, "eDP-1", &OutputField::Mode(2880, 1800, 120_000)).unwrap();
        assert_eq!(
            out,
            DESK.replace("mode \"2560x1600\"", "mode \"2880x1800@120.000\"")
        );
    }

    #[test]
    fn scale_and_position_are_written_in_the_output_block() {
        let out = set_output(DESK, "eDP-1", &OutputField::Scale(2.0)).unwrap();
        assert_eq!(out, DESK.replace("scale 1.25", "scale 2.0"));
        let out = set_output(DESK, "eDP-1", &OutputField::Position(-2560, 0)).unwrap();
        assert_eq!(outputs(&out)[0].position, Some((-2560, 0)));
        assert!(out.contains("    position x=-2560 y=0\n}"));
        assert!(set_output(DESK, "eDP-1", &OutputField::Scale(0.0)).is_err());
    }

    #[test]
    fn output_block_is_created_before_include() {
        let out = set_output("", "DP-1", &OutputField::Vrr(true)).unwrap();
        assert_eq!(out, "output \"DP-1\" {\n    variable-refresh-rate\n}\n");
        let text =
            "layout {\n    gaps 8\n}\n\n// poco's keys.\ninclude optional=true \"poco.kdl\"\n";
        let out = set_output(text, "DP-1", &OutputField::Scale(1.5)).unwrap();
        assert_eq!(
            out,
            "layout {\n    gaps 8\n}\n\noutput \"DP-1\" {\n    scale 1.5\n}\n\n// poco's keys.\ninclude optional=true \"poco.kdl\"\n"
        );
        let out = set_output(DESK, "DP-1", &OutputField::Scale(1.5)).unwrap();
        assert!(
            out.contains(
                "    focus-at-startup\n}\n\noutput \"DP-1\" {\n    scale 1.5\n}\n\nlayout"
            )
        );
    }

    #[test]
    fn main_moves_between_outputs() {
        let out = set_output(DESK, "DP-1", &OutputField::Main(true)).unwrap();
        let main: Vec<_> = outputs(&out).into_iter().filter(|o| o.focus).collect();
        assert_eq!(main.len(), 1);
        assert_eq!(main[0].name, "DP-1");
        assert_eq!(read(&out)["displays.main"], "DP-1");
        let out = set_output(&out, "DP-1", &OutputField::Main(false)).unwrap();
        assert_eq!(read(&out)["displays.main"], "");
    }

    #[test]
    fn vrr_keeps_on_demand() {
        let out = set_output(DESK, "eDP-1", &OutputField::Vrr(true)).unwrap();
        assert_eq!(out, DESK);
        let off = set_output(DESK, "eDP-1", &OutputField::Vrr(false)).unwrap();
        assert!(!off.contains("variable-refresh-rate"));
        let on = set_output(&off, "eDP-1", &OutputField::Vrr(true)).unwrap();
        assert!(outputs(&on)[0].vrr);
    }

    #[test]
    fn workspaces_are_listed_in_order() {
        assert_eq!(workspaces(DESK), ["term", "notes", "browser"]);
        assert_eq!(
            read(DESK)["workspaces"],
            json!(["term", "notes", "browser"])
        );
    }

    #[test]
    fn adding_a_workspace_goes_after_the_last_or_before_the_include() {
        let out = add_workspace(DESK, "mail").unwrap();
        assert!(out.contains("    open-on-output \"eDP-1\"\n}\nworkspace \"mail\"\n\nwindow-rule"));
        let out = add_workspace("layout {\n}\n\ninclude \"poco.kdl\"\n", "a\"b").unwrap();
        assert_eq!(
            out,
            "layout {\n}\n\nworkspace \"a\\\"b\"\n\ninclude \"poco.kdl\"\n"
        );
        assert_eq!(workspaces(&out), ["a\"b"]);
        assert!(add_workspace(DESK, "").is_err());
        assert!(add_workspace(DESK, "term").is_err());
    }

    #[test]
    fn rename_updates_binds_and_rules() {
        let out = rename_workspace(DESK, "term", "shell").unwrap();
        assert_eq!(
            out,
            DESK.replace("workspace \"term\"", "workspace \"shell\"")
                .replace("focus-workspace \"term\"", "focus-workspace \"shell\"")
                .replace(
                    "move-column-to-workspace \"term\"",
                    "move-column-to-workspace \"shell\""
                )
        );
        let out = rename_workspace(DESK, "browser", "web").unwrap();
        assert!(out.contains("workspace \"web\" {\n    open-on-output"));
        assert!(out.contains("open-on-workspace \"web\""));
        assert!(out.contains("Mod+3 { focus-workspace \"web\"; }"));
        assert!(rename_workspace(DESK, "term", "notes").is_err());
        assert!(rename_workspace(DESK, "term", "").is_err());
        assert!(rename_workspace(DESK, "gone", "x").is_err());
    }

    #[test]
    fn remove_leaves_references() {
        let out = remove_workspace(DESK, "browser").unwrap();
        assert_eq!(workspaces(&out), ["term", "notes"]);
        assert!(!out.contains("open-on-output"));
        assert!(out.contains("open-on-workspace \"browser\""));
        assert!(out.contains("focus-workspace \"browser\""));
        assert!(scan(&out).1);
    }

    #[test]
    fn moving_a_workspace_to_an_index_takes_its_body_along() {
        let out = move_workspace(DESK, "browser", 0).unwrap();
        assert_eq!(workspaces(&out), ["browser", "term", "notes"]);
        assert!(out.contains(
            "workspace \"browser\" {\n    open-on-output \"eDP-1\"\n}\nworkspace \"term\"\n"
        ));
        let down = move_workspace(DESK, "term", 1).unwrap();
        assert_eq!(workspaces(&down), ["notes", "term", "browser"]);
        assert_eq!(move_workspace(DESK, "term", 0).unwrap(), DESK);
        assert!(scan(&out).1);
    }

    #[test]
    fn moving_a_workspace_past_the_end_puts_it_last() {
        let out = move_workspace(DESK, "term", 9).unwrap();
        assert_eq!(workspaces(&out), ["notes", "browser", "term"]);
        assert!(out.contains("    open-on-output \"eDP-1\"\n}\nworkspace \"term\"\n"));
        let bare = "workspace \"a\"\nworkspace \"b\"";
        assert_eq!(
            move_workspace(bare, "a", 1).unwrap(),
            "workspace \"b\"\nworkspace \"a\"\n"
        );
    }

    #[test]
    fn setting_a_workspace_output_turns_a_bare_line_into_a_block() {
        let out = set_workspace_output(DESK, "term", "DP-1").unwrap();
        assert!(
            out.contains(
                "workspace \"term\" {\n    open-on-output \"DP-1\"\n}\nworkspace \"notes\""
            )
        );
        assert_eq!(workspace_outputs(&out)["term"], "DP-1");
        let out = set_workspace_output(DESK, "browser", "DP-1").unwrap();
        assert_eq!(workspace_outputs(&out)["browser"], "DP-1");
        assert!(scan(&out).1);
    }

    #[test]
    fn clearing_a_workspace_output_leaves_a_bare_line() {
        let out = set_workspace_output(DESK, "browser", "").unwrap();
        assert!(out.contains("// the browser\nworkspace \"browser\"\n\nwindow-rule"));
        assert_eq!(set_workspace_output(DESK, "term", "").unwrap(), DESK);
        assert!(workspace_outputs(&out).get("browser").is_none());
    }
}
