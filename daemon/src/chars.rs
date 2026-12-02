//! Emoji and special characters (board HEmoji): the table the `;` palette searches, built
//! from Unicode's emoji list and character names, CLDR's names in your languages, the
//! Compose tables and HTML's entity names.

use serde_json::{Value, json};
use std::{collections::HashMap, path::Path};

/// emoji-test.txt's names for the five skin tones, as `skin_tone` spells them.
pub const TONES: &[&str] = &["light", "medium-light", "medium", "medium-dark", "dark"];

/// Characters outside emoji, by Unicode block, with the palette category each one goes in.
/// Arrows win over the general category; elsewhere a currency sign is Currency, a maths
/// sign Math and a letter Letters, whatever its block.
const BLOCKS: &[(u32, u32, &str)] = &[
    (0x00A1, 0x00BF, "Symbols"),
    (0x00C0, 0x024F, "Letters"),
    (0x0370, 0x03FF, "Letters"),
    (0x2010, 0x205E, "Symbols"),
    (0x2070, 0x209F, "Math"),
    (0x20A0, 0x20C0, "Currency"),
    (0x2100, 0x214F, "Symbols"),
    (0x2150, 0x218B, "Math"),
    (0x2190, 0x21FF, "Arrows"),
    (0x2200, 0x22FF, "Math"),
    (0x2300, 0x23FF, "Symbols"),
    (0x25A0, 0x25FF, "Symbols"),
    (0x2600, 0x27BF, "Symbols"),
    (0x27F0, 0x27FF, "Arrows"),
    (0x2900, 0x297F, "Arrows"),
];

pub struct Entry {
    pub glyph: String,
    pub name: String,
    pub cat: &'static str,
    pub emoji: bool,
    /// Skin-tone variants, by the tone's name in `TONES`.
    tones: Vec<(&'static str, String)>,
    /// The name and CLDR's keywords in every language, lowercase.
    words: String,
}

pub struct Table {
    pub entries: Vec<Entry>,
    compose: HashMap<String, Vec<String>>,
    entities: HashMap<u32, String>,
}

impl Table {
    /// Reads the files in `dir` (POCO_CHARS): emoji-test.txt, UnicodeData.txt, Compose,
    /// entities.tsv and annotations/<language>.xml. `xcompose` is your own Compose file.
    pub fn load(
        dir: &Path,
        xcompose: Option<String>,
        languages: &[String],
    ) -> Result<Self, String> {
        let read = |name: &str| {
            std::fs::read_to_string(dir.join(name)).map_err(|e| format!("{name}: {e}"))
        };
        let system = read("Compose")?;
        let compose_text = match xcompose {
            Some(own) if own.contains("include \"%L\"") => format!("{own}\n{system}"),
            Some(own) => own,
            None => system,
        };
        let mut words = HashMap::new();
        for lang in languages {
            // A language CLDR doesn't name just adds no words.
            if let Ok(text) = read(&format!("annotations/{lang}.xml")) {
                annotations(&text, &mut words);
            }
        }
        let mut entries = emoji(&read("emoji-test.txt")?);
        let compose = compose(&compose_text);
        entries.extend(characters(&read("UnicodeData.txt")?, &compose));
        for e in &mut entries {
            let key = e.glyph.replace('\u{FE0F}', "");
            e.words = format!(
                "{} {}",
                e.name.to_lowercase(),
                words.get(&key).map_or("", String::as_str)
            );
        }
        Ok(Table {
            entries,
            compose,
            entities: entities(&read("entities.tsv")?),
        })
    }

    /// What the palette lists for `q` in `cat` ("All", "Recent" or a category): characters
    /// first, then emoji, each as the shell draws it. An empty query in All puts
    /// `favourites`, then `recent`, before the rest.
    pub fn search(
        &self,
        q: &str,
        cat: &str,
        recent: &[String],
        favourites: &[String],
        tone: &str,
    ) -> Value {
        let q = q.trim().to_lowercase();
        let pinned: Vec<&String> = match cat {
            "Recent" => recent.iter().collect(),
            "All" if q.is_empty() => favourites.iter().chain(recent).collect(),
            _ => Vec::new(),
        };
        let mut hits: Vec<(f32, usize, usize, &Entry)> = Vec::new();
        for (i, e) in self.entries.iter().enumerate() {
            let pin = pinned.iter().position(|g| **g == e.glyph);
            if cat == "Recent" && pin.is_none() {
                continue;
            }
            if !matches!(cat, "All" | "Recent") && e.cat != cat {
                continue;
            }
            let Some(mut score) = score(e, &q) else {
                continue;
            };
            // What you can also type with Compose is what people look for: → before ⤷.
            if !q.is_empty() && self.compose.contains_key(&e.glyph) {
                score += 0.5;
            }
            // Pinned ones first, in their own order; then by score, the shorter name, and
            // Unicode's order.
            let order = pin.unwrap_or(i + pinned.len());
            let length = if q.is_empty() { 0 } else { e.name.len() };
            hits.push((if pin.is_some() { 1000.0 } else { score }, length, order, e));
        }
        hits.sort_by(|a, b| b.0.total_cmp(&a.0).then(a.1.cmp(&b.1)).then(a.2.cmp(&b.2)));
        let shown = |emoji: bool, max: usize| -> Vec<Value> {
            hits.iter()
                .filter(|(_, _, _, e)| e.emoji == emoji)
                .take(max)
                .map(|(_, _, _, e)| self.row(e, tone))
                .collect()
        };
        // A word typed in All shows four characters, as the board does, so the emoji stay in
        // view; a category lists all of its own.
        let chars = if cat == "All" && !q.is_empty() {
            4
        } else {
            200
        };
        json!({ "chars": shown(false, chars), "emoji": shown(true, 1200) })
    }

    fn row(&self, e: &Entry, tone: &str) -> Value {
        let glyph = e
            .tones
            .iter()
            .find(|(t, _)| *t == tone)
            .map_or(&e.glyph, |(_, g)| g);
        let points: Vec<u32> = glyph
            .chars()
            .map(u32::from)
            .filter(|&c| c != 0xFE0F)
            .collect();
        let code = points
            .iter()
            .map(|c| format!("U+{c:04X}"))
            .collect::<Vec<_>>()
            .join(" ");
        let html = match points[..] {
            [c] => self
                .entities
                .get(&c)
                .map(|n| format!("&{n};"))
                .unwrap_or_default(),
            _ => String::new(),
        };
        json!({
            "g": glyph,
            "base": e.glyph,
            "name": e.name,
            "code": code,
            "html": html,
            "compose": self.compose.get(glyph).cloned().unwrap_or_default(),
        })
    }

    /// The Compose keys for `glyph`, for the tip after the third insert.
    pub fn compose_keys(&self, glyph: &str) -> Option<&Vec<String>> {
        self.compose.get(glyph)
    }
}

/// How well `e` matches `q`: the glyph or its code itself wins; otherwise every word of `q`
/// must start a word of the name (3), start a keyword in any language (2) or sit anywhere in
/// them (1), and a name that is all of `q` gets 1 more. None if it doesn't match.
fn score(e: &Entry, q: &str) -> Option<f32> {
    if q.is_empty() {
        return Some(0.0);
    }
    let code = q.strip_prefix("u+").unwrap_or(q);
    if e.glyph == q
        || (code.len() >= 4
            && u32::from_str_radix(code, 16).ok() == e.glyph.chars().next().map(u32::from)
            && e.glyph.chars().filter(|&c| c != '\u{FE0F}').count() == 1)
    {
        return Some(100.0);
    }
    let name = e.name.to_lowercase();
    let mut total = if name == q { 1.0 } else { 0.0 };
    for word in q.split_whitespace() {
        let starts = |text: &str| {
            text.split(|c: char| !c.is_alphanumeric())
                .any(|w| w.starts_with(word))
        };
        total += if starts(&name) {
            3.0
        } else if starts(&e.words) {
            2.0
        } else if e.words.contains(word) {
            1.0
        } else {
            return None;
        };
    }
    Some(total)
}

/// Sentence case for Unicode's capitals: "LATIN CAPITAL LETTER E WITH ACUTE" reads
/// "Latin capital letter E with acute".
fn sentence(name: &str) -> String {
    let mut out = String::new();
    let mut capital = false;
    for (i, word) in name.split(' ').enumerate() {
        let lower = word.to_lowercase();
        if i > 0 {
            out.push(' ');
        }
        if i == 0 {
            let mut c = lower.chars();
            out.extend(c.next().map(|f| f.to_ascii_uppercase()));
            out.push_str(c.as_str());
        } else if capital && word.chars().count() == 1 {
            out.push_str(word);
        } else {
            out.push_str(&lower);
        }
        capital |= word == "CAPITAL";
    }
    out
}

fn emoji(text: &str) -> Vec<Entry> {
    let mut entries: Vec<Entry> = Vec::new();
    let (mut group, mut subgroup) = ("", "");
    for line in text.lines() {
        if let Some(g) = line.strip_prefix("# group: ") {
            group = g;
        } else if let Some(s) = line.strip_prefix("# subgroup: ") {
            subgroup = s;
        }
        let Some((_, rest)) = line.split_once("; fully-qualified") else {
            continue;
        };
        // "# 👍🏻 E1.0 thumbs up: light skin tone"
        let mut parts = rest
            .trim_start()
            .trim_start_matches('#')
            .trim_start()
            .splitn(3, ' ');
        let (Some(glyph), Some(_version), Some(name)) = (parts.next(), parts.next(), parts.next())
        else {
            continue;
        };
        if let Some((base, qualifier)) = name.split_once(": ") {
            let tone = qualifier
                .strip_suffix(" skin tone")
                .and_then(|t| TONES.iter().find(|&&x| x == t));
            if let Some(tone) = tone {
                if let Some(e) = entries
                    .iter_mut()
                    .rev()
                    .find(|e| e.name.eq_ignore_ascii_case(base))
                {
                    e.tones.push((tone, glyph.to_string()));
                }
                continue;
            }
            // Mixed tones and tone with hair: the base and your one tone cover them.
            if qualifier.contains("skin tone") {
                continue;
            }
        }
        let cat = match (group, subgroup) {
            (_, "arrow") => "Arrows",
            ("Smileys & Emotion", _) => "Smileys",
            ("People & Body", _) => "People",
            ("Animals & Nature", _) => "Nature",
            ("Food & Drink", _) => "Food",
            ("Symbols", _) => "Symbols",
            ("Component", _) => continue,
            // Activities, travel, objects and flags have no tab on the board: All and search.
            _ => "",
        };
        entries.push(Entry {
            glyph: glyph.to_string(),
            name: sentence(&name.to_uppercase()),
            cat,
            emoji: true,
            tones: Vec::new(),
            words: String::new(),
        });
    }
    entries
}

/// The characters in `BLOCKS`, plus anything else a Compose sequence types.
fn characters(text: &str, compose: &HashMap<String, Vec<String>>) -> Vec<Entry> {
    let mut entries = Vec::new();
    for line in text.lines() {
        let f: Vec<&str> = line.split(';').collect();
        let (Some(code), Some(name), Some(gc)) = (f.first(), f.get(1), f.get(2)) else {
            continue;
        };
        let Some(c) = u32::from_str_radix(code, 16).ok().and_then(char::from_u32) else {
            continue;
        };
        if name.starts_with('<') || matches!(*gc, "Mn" | "Me" | "Cc" | "Cf" | "Zs" | "Zl" | "Zp") {
            continue;
        }
        let block = BLOCKS
            .iter()
            .find(|(lo, hi, _)| (*lo..=*hi).contains(&u32::from(c)));
        let composed = compose.contains_key(&c.to_string());
        if block.is_none() && !composed {
            continue;
        }
        let cat = match (block.map(|b| b.2), *gc) {
            (Some("Arrows"), _) => "Arrows",
            (_, "Sc") => "Currency",
            (_, "Sm") => "Math",
            (_, gc) if gc.starts_with('L') => "Letters",
            (Some(cat), _) => cat,
            (None, _) => "Symbols",
        };
        entries.push(Entry {
            glyph: c.to_string(),
            name: sentence(name),
            cat,
            emoji: false,
            tones: Vec::new(),
            words: String::new(),
        });
    }
    entries
}

/// CLDR's keywords and spoken name for each glyph, added to `words`. "↑↑↑" means the
/// parent language's value, which that language's own file already gives.
fn annotations(text: &str, words: &mut HashMap<String, String>) {
    let unescape = |s: &str| {
        s.replace("&lt;", "<")
            .replace("&gt;", ">")
            .replace("&quot;", "\"")
            .replace("&apos;", "'")
            .replace("&amp;", "&")
    };
    for line in text.lines() {
        let Some(rest) = line.trim().strip_prefix("<annotation cp=\"") else {
            continue;
        };
        let Some((cp, rest)) = rest.split_once('"') else {
            continue;
        };
        let Some((_, value)) = rest.split_once('>') else {
            continue;
        };
        let Some(value) = value.strip_suffix("</annotation>") else {
            continue;
        };
        if value == "↑↑↑" {
            continue;
        }
        let w = words.entry(unescape(cp)).or_default();
        w.push('|');
        w.push_str(&unescape(value).to_lowercase().replace(" | ", "|"));
    }
}

/// Compose sequences that start with the Compose key and use only keys with a printable
/// label, shortest first: "→" is ["-", ">"].
fn compose(text: &str) -> HashMap<String, Vec<String>> {
    let mut out: HashMap<String, Vec<String>> = HashMap::new();
    for line in text.lines() {
        let Some(keys) = line.strip_prefix("<Multi_key>") else {
            continue;
        };
        let Some(end) = keys.rfind('>') else { continue };
        let (keys, rest) = keys.split_at(end + 1);
        let Some(value) = rest.split_once('"').map(|(_, v)| v) else {
            continue;
        };
        let Some(value) = quoted(value) else { continue };
        let labels: Option<Vec<String>> = keys
            .split('>')
            .map(|k| k.trim().trim_start_matches('<'))
            .filter(|k| !k.is_empty())
            .map(label)
            .collect();
        let Some(labels) = labels else { continue };
        if out.get(&value).is_none_or(|old| labels.len() < old.len()) {
            out.insert(value, labels);
        }
    }
    out
}

/// The text inside a Compose value's quotes, with `\"` and `\\` read.
fn quoted(s: &str) -> Option<String> {
    let mut out = String::new();
    let mut chars = s.chars();
    while let Some(c) = chars.next() {
        match c {
            '"' => return Some(out),
            '\\' => out.extend(chars.next()),
            c => out.push(c),
        }
    }
    None
}

/// What a keysym's keycap says, or None for keys that aren't one printable character.
fn label(keysym: &str) -> Option<String> {
    let named = [
        ("apostrophe", "'"),
        ("grave", "`"),
        ("quotedbl", "\""),
        ("asciitilde", "~"),
        ("asciicircum", "^"),
        ("minus", "-"),
        ("plus", "+"),
        ("equal", "="),
        ("less", "<"),
        ("greater", ">"),
        ("comma", ","),
        ("period", "."),
        ("slash", "/"),
        ("backslash", "\\"),
        ("bar", "|"),
        ("colon", ":"),
        ("semicolon", ";"),
        ("underscore", "_"),
        ("question", "?"),
        ("exclam", "!"),
        ("at", "@"),
        ("numbersign", "#"),
        ("dollar", "$"),
        ("percent", "%"),
        ("ampersand", "&"),
        ("asterisk", "*"),
        ("parenleft", "("),
        ("parenright", ")"),
        ("bracketleft", "["),
        ("bracketright", "]"),
        ("braceleft", "{"),
        ("braceright", "}"),
        ("space", "␣"),
    ];
    if keysym.len() == 1 && keysym.chars().all(|c| c.is_ascii_alphanumeric()) {
        return Some(keysym.to_string());
    }
    named
        .iter()
        .find(|(n, _)| *n == keysym)
        .map(|(_, l)| l.to_string())
}

/// "8594\trarr" lines: HTML's entity names by code point.
fn entities(text: &str) -> HashMap<u32, String> {
    text.lines()
        .filter_map(|l| l.split_once('\t'))
        .filter_map(|(c, n)| Some((c.parse().ok()?, n.to_string())))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    const EMOJI: &str = "# group: Smileys & Emotion\n# subgroup: face-smiling\n\
1F600 ; fully-qualified # 😀 E1.0 grinning face\n\
# group: People & Body\n# subgroup: hand-fingers-closed\n\
1F44D ; fully-qualified # 👍 E0.6 thumbs up\n\
1F44D 1F3FD ; fully-qualified # 👍🏽 E1.0 thumbs up: medium skin tone\n\
# group: Symbols\n# subgroup: arrow\n\
27A1 FE0F ; fully-qualified # ➡️ E0.6 right arrow\n\
27A1 ; unqualified # ➡ E0.6 right arrow\n";
    const DATA: &str = "2192;RIGHTWARDS ARROW;Sm;0;ON;;;;;N;RIGHT ARROW;;;;\n\
00C9;LATIN CAPITAL LETTER E WITH ACUTE;Lu;0;L;0045 0301;;;;N;;;;00E9;\n\
00E9;LATIN SMALL LETTER E WITH ACUTE;Ll;0;L;0065 0301;;;;N;;;;;\n\
20AC;EURO SIGN;Sc;0;ET;;;;;N;;;;;\n\
0041;LATIN CAPITAL LETTER A;Lu;0;L;;;;;N;;;;0061;\n";
    const COMPOSE: &str = "<Multi_key> <minus> <greater>\t\t: \"→\"\tU2192 # RIGHTWARDS ARROW\n\
<Multi_key> <slash> <rightarrow>\t: \"↛\"\tU219B\n\
<Multi_key> <apostrophe> <e>\t: \"é\"\teacute\n\
<Multi_key> <e> <apostrophe>\t: \"é\"\teacute\n\
<Multi_key> <U2192> <minus> <minus>\t: \"é\"\n\
<Multi_key> <quotedbl> <backslash>\t: \"\\\"\\\\\"\n";

    fn table() -> Table {
        let compose = compose(COMPOSE);
        let mut entries = emoji(EMOJI);
        entries.extend(characters(DATA, &compose));
        let mut words = HashMap::new();
        annotations(
            "<annotation cp=\"→\">arrow | right</annotation>\n<annotation cp=\"→\" type=\"tts\">freccia verso destra</annotation>\n<annotation cp=\"😀\">↑↑↑</annotation>",
            &mut words,
        );
        for e in &mut entries {
            e.words = format!(
                "{} {}",
                e.name.to_lowercase(),
                words
                    .get(&e.glyph.replace('\u{FE0F}', ""))
                    .map_or("", String::as_str)
            );
        }
        Table {
            entries,
            compose,
            entities: entities("8594\trarr\n233\teacute\n"),
        }
    }

    fn glyphs(v: &Value, list: &str) -> Vec<String> {
        v[list]
            .as_array()
            .unwrap()
            .iter()
            .map(|r| r["g"].as_str().unwrap().to_string())
            .collect()
    }

    #[test]
    fn unicode_names_read_in_sentence_case_with_capital_letters_kept() {
        assert_eq!(sentence("RIGHTWARDS ARROW"), "Rightwards arrow");
        assert_eq!(
            sentence("LATIN CAPITAL LETTER E WITH ACUTE"),
            "Latin capital letter E with acute"
        );
        assert_eq!(
            sentence("LATIN SMALL LETTER E WITH ACUTE"),
            "Latin small letter e with acute"
        );
    }

    #[test]
    fn compose_keeps_the_shortest_sequence_of_printable_keys() {
        let c = compose(COMPOSE);
        assert_eq!(c["→"], ["-", ">"]);
        assert_eq!(c["é"], ["'", "e"]);
        assert_eq!(c["\"\\"], ["\"", "\\"]);
        assert!(!c.contains_key("↛"));
    }

    #[test]
    fn skin_tones_fold_into_their_emoji_and_unqualified_ones_are_dropped() {
        let t = table();
        let thumbs: Vec<&Entry> = t.entries.iter().filter(|e| e.name == "Thumbs up").collect();
        assert_eq!(thumbs.len(), 1);
        assert_eq!(
            glyphs(&t.search("thumbs", "All", &[], &[], "medium"), "emoji"),
            ["👍🏽"]
        );
        assert_eq!(
            glyphs(&t.search("thumbs", "All", &[], &[], "none"), "emoji"),
            ["👍"]
        );
        assert_eq!(
            t.entries.iter().filter(|e| e.name == "Right arrow").count(),
            1
        );
    }

    #[test]
    fn a_search_finds_characters_by_name_keyword_other_language_and_code() {
        let t = table();
        let arrow = t.search("arrow", "All", &[], &[], "none");
        assert_eq!(glyphs(&arrow, "chars"), ["→"]);
        assert_eq!(glyphs(&arrow, "emoji"), ["➡️"]);
        assert_eq!(
            glyphs(&t.search("freccia", "All", &[], &[], "none"), "chars"),
            ["→"]
        );
        assert_eq!(
            glyphs(&t.search("U+2192", "All", &[], &[], "none"), "chars"),
            ["→"]
        );
        let row = &arrow["chars"][0];
        assert_eq!(row["code"], "U+2192");
        assert_eq!(row["html"], "&rarr;");
        assert_eq!(row["compose"], json!(["-", ">"]));
    }

    #[test]
    fn categories_sort_arrows_letters_currency_and_skip_plain_ascii() {
        let t = table();
        let cat = |g: &str| t.entries.iter().find(|e| e.glyph == g).map(|e| e.cat);
        assert_eq!(cat("→"), Some("Arrows"));
        assert_eq!(cat("➡️"), Some("Arrows"));
        assert_eq!(cat("é"), Some("Letters"));
        assert_eq!(cat("€"), Some("Currency"));
        assert_eq!(cat("A"), None);
        assert_eq!(
            glyphs(&t.search("", "Letters", &[], &[], "none"), "chars"),
            ["É", "é"]
        );
    }

    #[test]
    fn favourites_then_recent_come_first_before_you_type() {
        let t = table();
        let all = t.search("", "All", &["é".into()], &["€".into()], "none");
        assert_eq!(&glyphs(&all, "chars")[..2], ["€", "é"]);
        let recent = t.search("", "Recent", &["😀".into(), "→".into()], &[], "none");
        assert_eq!(glyphs(&recent, "chars"), ["→"]);
        assert_eq!(glyphs(&recent, "emoji"), ["😀"]);
    }
}
