//! WordNet 3.0 from `POCO_WORDNET` and DICT or StarDict files, read in place.

use serde::{Deserialize, Serialize};
use std::{
    fs::File,
    io::{BufRead, BufReader, Read, Seek, SeekFrom},
    path::{Path, PathBuf},
};

const MAX_SENSES: usize = 6;
const MAX_SIMILAR: usize = 5;
const MAX_OPPOSITE: usize = 4;

#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct Sense {
    pub pos: String,
    pub def: String,
    pub ex: String,
    pub similar: Vec<String>,
    pub opposite: Vec<String>,
}

/// What one headword of a bilingual dictionary says: `senses` hold the translations and,
/// where the dictionary has one, a gloss in the source language.
#[derive(Debug, Default, PartialEq)]
pub struct Entry {
    pub pron: String,
    pub pos: String,
    pub senses: Vec<Translation>,
}

#[derive(Debug, Default, PartialEq)]
pub struct Translation {
    pub tr: String,
    pub gloss: String,
}

/// wndb(5WN) names: the index and data file suffix and the part of speech shown.
const POS: [(char, &str, &str); 4] = [
    ('n', "noun", "noun"),
    ('v', "verb", "verb"),
    ('a', "adj", "adjective"),
    ('r', "adv", "adverb"),
];

const NOUN_RULES: &[(&str, &str)] = &[
    ("s", ""),
    ("ses", "s"),
    ("xes", "x"),
    ("zes", "z"),
    ("ches", "ch"),
    ("shes", "sh"),
    ("men", "man"),
    ("ies", "y"),
];
const VERB_RULES: &[(&str, &str)] = &[
    ("s", ""),
    ("ies", "y"),
    ("es", "e"),
    ("es", ""),
    ("ed", "e"),
    ("ed", ""),
    ("ing", "e"),
    ("ing", ""),
];
const ADJ_RULES: &[(&str, &str)] = &[("er", ""), ("est", ""), ("er", "e"), ("est", "e")];

pub struct WordNet {
    dir: PathBuf,
    index: [String; 4],
}

struct Synset {
    ss_type: char,
    words: Vec<String>,
    /// Pointer symbol, target offset, target part of speech and source/target word numbers.
    ptrs: Vec<(String, u64, char, String)>,
    gloss: String,
}

/// A `data.<pos>` line: `offset lex ss_type w_cnt [word lex_id]× p_cnt [sym offset pos
/// src_dst]× [frames] | gloss`, where w_cnt is hex.
fn parse_synset(line: &str) -> Option<Synset> {
    let (fields, gloss) = line.split_once('|')?;
    let mut f = fields.split_whitespace().skip(2);
    let ss_type = f.next()?.chars().next()?;
    let count = usize::from_str_radix(f.next()?, 16).ok()?;
    let words = (0..count)
        .map(|_| {
            let w = f.next()?;
            f.next()?;
            Some(clean(w))
        })
        .collect::<Option<Vec<_>>>()?;
    let ptr_count: usize = f.next()?.parse().ok()?;
    let ptrs = (0..ptr_count)
        .map(|_| {
            Some((
                f.next()?.to_string(),
                f.next()?.parse().ok()?,
                f.next()?.chars().next()?,
                f.next()?.to_string(),
            ))
        })
        .collect::<Option<Vec<_>>>()?;
    Some(Synset {
        ss_type,
        words,
        ptrs,
        gloss: gloss.trim().to_string(),
    })
}

/// A synset word as shown: no `(a)` or `(p)` marker, spaces for underscores.
fn clean(word: &str) -> String {
    let word = word.rsplit_once('(').map_or(word, |(w, _)| w);
    word.replace('_', " ")
}

/// A gloss as its definition (a capitalised sentence) and its first quoted example.
fn split_gloss(gloss: &str) -> (String, String) {
    let (def, rest) = gloss.split_once("; \"").unwrap_or((gloss, ""));
    let def = def.trim();
    let mut def = def.chars().next().map_or(String::new(), |c| {
        c.to_uppercase().chain(def.chars().skip(1)).collect()
    });
    if !def.ends_with(['.', '?', '!']) {
        def.push('.');
    }
    let ex = rest.split('"').next().unwrap_or_default().to_string();
    (def, ex)
}

/// The words to look for in an index: the word, its irregular bases from `exc`, then the
/// bases the suffix rules give.
fn candidates(word: &str, exc: &str, rules: &[(&str, &str)]) -> Vec<String> {
    let mut out = vec![word.to_string()];
    for line in exc.lines() {
        if let Some((inflected, base)) = line.split_once(' ')
            && inflected == word
        {
            out.push(base.to_string());
        }
    }
    for (suffix, with) in rules {
        if let Some(stem) = word.strip_suffix(suffix)
            && !stem.is_empty()
        {
            out.push(format!("{stem}{with}"));
        }
    }
    out
}

/// An index line `lemma pos synset_cnt p_cnt [ptr]× sense_cnt tagsense_cnt offset×`:
/// its tagsense_cnt and offsets.
fn index_line(index: &str, lemma: &str) -> Option<(u32, Vec<u64>)> {
    let line = index
        .lines()
        .find(|l| l.strip_prefix(lemma).is_some_and(|r| r.starts_with(' ')))?;
    let mut f = line.split_whitespace().skip(2);
    let synsets: usize = f.next()?.parse().ok()?;
    let pointers: usize = f.next()?.parse().ok()?;
    let mut f = f.skip(pointers + 1);
    let tagged = f.next()?.parse().ok()?;
    let offsets = f.take(synsets).filter_map(|o| o.parse().ok()).collect();
    Some((tagged, offsets))
}

impl WordNet {
    pub fn load(dir: &Path) -> Self {
        WordNet {
            dir: dir.to_path_buf(),
            index: POS.map(|(_, file, _)| {
                std::fs::read_to_string(dir.join(format!("index.{file}"))).unwrap_or_default()
            }),
        }
    }

    fn synset(&self, pos: char, offset: u64) -> Option<Synset> {
        let file = POS
            .iter()
            .find(|p| p.0 == pos || (pos == 's' && p.0 == 'a'))?
            .1;
        let mut data = BufReader::new(File::open(self.dir.join(format!("data.{file}"))).ok()?);
        data.seek(SeekFrom::Start(offset)).ok()?;
        let mut line = String::new();
        data.read_line(&mut line).ok()?;
        parse_synset(&line)
    }

    /// The words an antonym pointer of `s` names, or for a satellite adjective those of
    /// its head.
    fn opposite(&self, s: &Synset) -> Vec<String> {
        let antonyms = |s: &Synset| -> Vec<String> {
            s.ptrs
                .iter()
                .filter(|p| p.0 == "!")
                .filter_map(|(_, offset, pos, src_dst)| {
                    let target = self.synset(*pos, *offset)?;
                    let word = usize::from_str_radix(src_dst.get(2..)?, 16).ok()?;
                    target.words.get(word.saturating_sub(1)).cloned()
                })
                .collect()
        };
        let mut out = antonyms(s);
        if out.is_empty() && s.ss_type == 's' {
            for (_, offset, pos, _) in s.ptrs.iter().filter(|p| p.0 == "&") {
                out.extend(self.synset(*pos, *offset).iter().flat_map(antonyms));
            }
        }
        out.dedup();
        out.truncate(MAX_OPPOSITE);
        out
    }

    fn sense(&self, s: &Synset, pos_name: &str, lemma: &str) -> Sense {
        let others = |s: &Synset| -> Vec<String> {
            s.words.iter().filter(|w| *w != lemma).cloned().collect()
        };
        let mut similar = others(s);
        if similar.is_empty() && s.ss_type != 'n' {
            for (_, offset, pos, _) in s.ptrs.iter().filter(|p| p.0 == "&") {
                similar.extend(self.synset(*pos, *offset).iter().flat_map(others));
            }
        }
        similar.truncate(MAX_SIMILAR);
        let (def, ex) = split_gloss(&s.gloss);
        Sense {
            pos: pos_name.to_string(),
            def,
            ex,
            similar,
            opposite: self.opposite(s),
        }
    }

    /// The senses of `word`, the most used part of speech first (ties: noun, verb,
    /// adjective, adverb). Inflected forms find their base.
    pub fn define(&self, word: &str) -> Vec<Sense> {
        let word = word.trim().to_lowercase().replace(' ', "_");
        let mut groups = Vec::new();
        for (i, (_, file, name)) in POS.iter().enumerate() {
            let exc =
                std::fs::read_to_string(self.dir.join(format!("{file}.exc"))).unwrap_or_default();
            let rules = [NOUN_RULES, VERB_RULES, ADJ_RULES, &[]][i];
            let found = candidates(&word, &exc, rules)
                .into_iter()
                .find_map(|c| Some((index_line(&self.index[i], &c)?, c)));
            if let Some(((tagged, offsets), lemma)) = found {
                groups.push((tagged, i, name, clean(&lemma), offsets));
            }
        }
        groups.sort_by_key(|g| std::cmp::Reverse(g.0));
        let mut out = Vec::new();
        for (_, i, name, lemma, offsets) in groups {
            for offset in offsets {
                if let Some(s) = self.synset(POS[i].0, offset) {
                    out.push(self.sense(&s, name, &lemma));
                }
            }
        }
        out.truncate(MAX_SENSES);
        out
    }
}

/// A dictd offset or length: base64 digits `A-Za-z0-9+/`, most significant first.
pub fn b64(s: &str) -> u64 {
    s.bytes().fold(0, |n, c| {
        let digit = match c {
            b'A'..=b'Z' => c - b'A',
            b'a'..=b'z' => c - b'a' + 26,
            b'0'..=b'9' => c - b'0' + 52,
            b'+' => 62,
            _ => 63,
        };
        n * 64 + u64::from(digit)
    })
}

/// Where each headword's entry lies in the `.dict`, ignoring case: every homograph.
pub fn entries(index: &str, word: &str) -> Vec<(u64, u64)> {
    let word = word.to_lowercase();
    index
        .lines()
        .filter_map(|line| {
            let mut f = line.split('\t');
            let (head, off, len) = (f.next()?, f.next()?, f.next()?);
            (head.to_lowercase() == word).then(|| (b64(off), b64(len)))
        })
        .collect()
}

pub fn read(dict: &Path, offset: u64, len: u64) -> std::io::Result<String> {
    let mut file = File::open(dict)?;
    file.seek(SeekFrom::Start(offset))?;
    let mut bytes = vec![0; len as usize];
    file.read_exact(&mut bytes)?;
    Ok(String::from_utf8_lossy(&bytes).into_owned())
}

/// `N.` alone on a line, which numbers the gloss after it.
fn number_only(line: &str) -> bool {
    line.strip_suffix('.')
        .is_some_and(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()))
}

/// A translations line without the `N.` the template leaves at its end ("house, home 2.").
fn without_number(line: &str) -> &str {
    match line.rsplit_once(' ') {
        Some((head, tail)) if number_only(tail) => head,
        _ => line,
    }
}

/// A DICT entry: `headword //ipa// <pos>`, then per sense a line of translations (with
/// `N. ` first when there are several) and gloss lines in the source language. FreeDict's
/// WikDict builds also leave a bare `N.` line before a gloss that has no translations.
pub fn parse(entry: &str) -> Entry {
    let mut lines = entry.lines();
    let header = lines.next().unwrap_or_default();
    let pron = header
        .split("//")
        .nth(1)
        .map(|p| format!("/{p}/"))
        .unwrap_or_default();
    let pos = header
        .rsplit_once('<')
        .and_then(|(_, p)| p.strip_suffix('>'))
        .unwrap_or_default()
        .to_string();
    let mut senses: Vec<Translation> = Vec::new();
    let sense = |tr: &str| Translation {
        tr: without_number(tr).to_string(),
        gloss: String::new(),
    };
    for line in lines.map(str::trim).filter(|l| !l.is_empty()) {
        let numbered = line
            .split_once(". ")
            .filter(|(n, _)| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()));
        if number_only(line) {
            senses.push(sense(""));
        } else if let Some((_, tr)) = numbered {
            senses.push(sense(tr));
        } else if let Some(last) = senses.last_mut() {
            if !last.gloss.is_empty() {
                last.gloss.push(' ');
            }
            last.gloss.push_str(line);
        } else {
            senses.push(sense(line));
        }
    }
    Entry { pron, pos, senses }
}

/// StarDict's `.idx`: `word \0, u32 BE offset, u32 BE size`, repeated.
pub fn stardict_idx(idx: &[u8]) -> Vec<(String, u32, u32)> {
    let mut rows = Vec::new();
    let mut rest = idx;
    while let Some(end) = rest.iter().position(|&b| b == 0) {
        let Some(numbers) = rest.get(end + 1..end + 9) else {
            break;
        };
        let be = |b: &[u8]| u32::from_be_bytes([b[0], b[1], b[2], b[3]]);
        rows.push((
            String::from_utf8_lossy(&rest[..end]).to_lowercase(),
            be(&numbers[..4]),
            be(&numbers[4..]),
        ));
        rest = &rest[end + 9..];
    }
    rows
}

/// StarDict's `.syn`: `word \0, u32 BE index of the idx row`, as rows of that entry.
pub fn stardict_syn(syn: &[u8], rows: &[(String, u32, u32)]) -> Vec<(String, u32, u32)> {
    let mut out = Vec::new();
    let mut rest = syn;
    while let Some(end) = rest.iter().position(|&b| b == 0) {
        let Some(n) = rest.get(end + 1..end + 5) else {
            break;
        };
        let at = u32::from_be_bytes([n[0], n[1], n[2], n[3]]) as usize;
        if let Some((_, offset, size)) = rows.get(at) {
            out.push((
                String::from_utf8_lossy(&rest[..end]).to_lowercase(),
                *offset,
                *size,
            ));
        }
        rest = &rest[end + 5..];
    }
    out
}

enum Tok {
    Open(String, String),
    Close(String),
    Text(String),
}

fn unescape(s: &str) -> String {
    s.replace("&nbsp;", " ")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&amp;", "&")
}

fn tokens(html: &str) -> Vec<Tok> {
    let mut out = Vec::new();
    let mut rest = html;
    while !rest.is_empty() {
        let (text, tag) = match rest.find('<') {
            Some(i) => (&rest[..i], &rest[i..]),
            None => (rest, ""),
        };
        let text = unescape(text);
        if !text.trim().is_empty() {
            out.push(Tok::Text(text.trim().to_string()));
        }
        let Some(end) = tag.find('>') else { break };
        let inner = &tag[1..end];
        rest = &tag[end + 1..];
        if let Some(name) = inner.strip_prefix('/') {
            out.push(Tok::Close(name.trim().to_string()));
        } else if !inner.ends_with('/') {
            let (name, attrs) = inner.split_once(' ').unwrap_or((inner, ""));
            out.push(Tok::Open(name.to_string(), attrs.to_string()));
        }
    }
    out
}

/// A WikDict (StarDict, HTML) entry: the pronunciation is the gray `font`, the part of
/// speech the `grammar` one. A top-level `<li>` is a sense: its own text before the first
/// `<div>` or `<ol>` is the gloss and every `<div>` text is a translation. Without an
/// `<ol>` the body is one sense.
pub fn parse_html(entry: &str) -> Entry {
    let toks = tokens(entry);
    let mut out = Entry::default();
    let (mut font, mut divs, mut ols, mut base) = (None, 0, 0, 0);
    let mut current: Option<Translation> = None;
    let mut loose: Vec<String> = Vec::new();
    let mut seen_child = false;
    for tok in toks {
        match tok {
            Tok::Open(name, attrs) => match name.as_str() {
                "font" => {
                    font = Some(if attrs.contains("gray") {
                        "pron"
                    } else if attrs.contains("grammar") {
                        "pos"
                    } else {
                        "other"
                    })
                }
                "div" => {
                    divs += 1;
                    seen_child = true;
                }
                "ol" => {
                    ols += 1;
                    seen_child = true;
                }
                "li" if ols == 1 => {
                    if let Some(s) = current.take() {
                        out.senses.push(s);
                    }
                    current = Some(Translation::default());
                    seen_child = false;
                    base = divs;
                }
                _ => {}
            },
            Tok::Close(name) => match name.as_str() {
                "font" => font = None,
                "div" => divs -= 1,
                "ol" => ols -= 1,
                "li" if ols == 1 => {
                    if let Some(s) = current.take() {
                        out.senses.push(s);
                    }
                }
                _ => {}
            },
            Tok::Text(text) => match font {
                Some("pron") => out.pron = format!("/{text}/"),
                Some("pos") => out.pos = text,
                Some(_) => {}
                None if text == "/" => {}
                None => {
                    if let Some(sense) = current.as_mut() {
                        let target = if divs > base {
                            &mut sense.tr
                        } else if ols == 1 && !seen_child {
                            &mut sense.gloss
                        } else {
                            continue;
                        };
                        if !target.is_empty() {
                            target.push_str(if divs > base { ", " } else { " " });
                        }
                        target.push_str(&text);
                    } else if divs > 0 && ols == 0 {
                        loose.push(text);
                    }
                }
            },
        }
    }
    if out.senses.is_empty() && !loose.is_empty() {
        out.senses.push(Translation {
            tr: loose.join(", "),
            gloss: String::new(),
        });
    }
    out
}

/// The row of a StarDict index: lowercase word, offset, size.
pub type Row = (String, u32, u32);

/// A dictionary's index, held in memory: DICT's `.index` text or StarDict's rows (with its
/// synonyms).
pub enum Index {
    Dict(String),
    Star(Vec<Row>),
}

impl Index {
    pub fn find(&self, word: &str) -> Vec<(u64, u64)> {
        match self {
            Index::Dict(text) => entries(text, word),
            Index::Star(rows) => {
                let word = word.to_lowercase();
                rows.iter()
                    .filter(|r| r.0 == word)
                    .map(|r| (u64::from(r.1), u64::from(r.2)))
                    .collect()
            }
        }
    }
}

#[derive(Deserialize)]
struct KEntry {
    word: String,
    #[serde(default)]
    senses: Vec<KSense>,
    #[serde(default)]
    forms: Vec<KForm>,
}

#[derive(Deserialize)]
struct KSense {
    #[serde(default)]
    form_of: Vec<KWord>,
    #[serde(default)]
    alt_of: Vec<KWord>,
}

#[derive(Deserialize)]
struct KWord {
    word: String,
}

#[derive(Deserialize)]
struct KForm {
    form: String,
    #[serde(default)]
    tags: Vec<String>,
}

/// Adds the `form\tlemma` rows of one kaikki.org JSONL line (a Wiktionary entry): the entry
/// is a form of its senses' `form_of`/`alt_of` words, and its own `forms` are forms of it.
/// Forms are lowercased; kaikki's table rows (`table-tags` and the like) are skipped.
pub fn forms_of(line: &str, out: &mut Vec<String>) {
    const SKIP: [&str; 4] = ["table-tags", "inflection-template", "class", "romanization"];
    let Ok(entry) = serde_json::from_str::<KEntry>(line) else {
        return;
    };
    let word = entry.word.to_lowercase();
    for lemma in entry
        .senses
        .iter()
        .flat_map(|s| s.form_of.iter().chain(&s.alt_of))
        .filter(|l| l.word != entry.word)
    {
        out.push(format!("{word}\t{}", lemma.word));
    }
    for form in entry.forms.iter().filter(|f| {
        f.form != entry.word
            && f.form != "-"
            && !f.form.contains(' ')
            && !f.tags.iter().any(|t| SKIP.contains(&t.as_str()))
    }) {
        out.push(format!("{}\t{}", form.form.to_lowercase(), entry.word));
    }
}

/// The lemmas of `word` in a sorted `form\tlemma` file, in the file's order.
// ponytail: binary search per query; a cached reader if latency shows
pub fn forms(path: &Path, word: &str) -> Vec<String> {
    let Ok(mut file) = File::open(path) else {
        return Vec::new();
    };
    let Ok(size) = file.metadata().map(|m| m.len()) else {
        return Vec::new();
    };
    let key = format!("{}\t", word.to_lowercase());
    // The start of the first line at or after `pos` (`pos` itself when it starts a line).
    let line_start = |file: &mut File, pos: u64| -> Option<u64> {
        if pos == 0 {
            return Some(0);
        }
        file.seek(SeekFrom::Start(pos - 1)).ok()?;
        let mut reader = BufReader::new(&mut *file);
        let mut skipped = Vec::new();
        let n = reader.read_until(b'\n', &mut skipped).ok()?;
        Some(pos - 1 + n as u64)
    };
    // Bisect on the first line that is not smaller than the key.
    let (mut low, mut high) = (0, size);
    while low < high {
        let mid = low + (high - low) / 2;
        let Some(start) = line_start(&mut file, mid) else {
            return Vec::new();
        };
        if start >= high {
            high = mid;
            continue;
        }
        let mut line = String::new();
        let read = file
            .seek(SeekFrom::Start(start))
            .ok()
            .and_then(|_| BufReader::new(&mut file).read_line(&mut line).ok());
        let Some(read) = read else {
            return Vec::new();
        };
        if line.as_bytes() < key.as_bytes() {
            low = start + read as u64;
        } else {
            high = mid;
        }
    }
    let Ok(_) = file.seek(SeekFrom::Start(low)) else {
        return Vec::new();
    };
    BufReader::new(file)
        .lines()
        .map_while(Result::ok)
        .take_while(|l| l.starts_with(&key))
        .map(|l| l[key.len()..].to_string())
        .collect()
}

/// What `word` is once its attached object pronouns are taken off: Italian `mangiarlo` is
/// `mangiar` and `mangiare`, Spanish `cómpralo` is `cómpra` and `compra`.
pub fn clitic_bases(lang: &str, word: &str) -> Vec<String> {
    const IT: [&str; 19] = [
        "glielo", "gliela", "glieli", "gliele", "gliene", "mene", "telo", "tela", "celo", "velo",
        "selo", "mi", "ti", "ci", "vi", "si", "lo", "la", "li",
    ];
    const IT_MORE: [&str; 3] = ["le", "ne", "gli"];
    const ES: [&str; 11] = [
        "nos", "los", "las", "les", "os", "me", "te", "se", "lo", "la", "le",
    ];
    // The longest of `list` that ends `word`, taken off, leaving at least `min` letters.
    let strip = |word: &str, list: &[&str], min: usize| -> Option<String> {
        list.iter()
            .filter(|c| word.ends_with(*c))
            .max_by_key(|c| c.len())
            .map(|c| word[..word.len() - c.len()].to_string())
            .filter(|rest| rest.chars().count() >= min)
    };
    let word = word.to_lowercase();
    match lang {
        "it" => strip(&word, &[&IT[..], &IT_MORE[..]].concat(), 3)
            .into_iter()
            .flat_map(|rest| {
                let long = rest.ends_with('r').then(|| format!("{rest}e"));
                [Some(rest), long].into_iter().flatten()
            })
            .collect(),
        "es" => {
            let mut out = Vec::new();
            let mut rest = word;
            for _ in 0..2 {
                let Some(next) = strip(&rest, &ES, 2) else {
                    break;
                };
                let plain: String = next
                    .chars()
                    .map(|c| match c {
                        'á' => 'a',
                        'é' => 'e',
                        'í' => 'i',
                        'ó' => 'o',
                        'ú' => 'u',
                        c => c,
                    })
                    .collect();
                out.push(next.clone());
                if plain != next {
                    out.push(plain);
                }
                rest = next;
            }
            out
        }
        _ => Vec::new(),
    }
}

/// ISO 639-3 (FreeDict's names) to ISO 639-1; other codes keep their first two letters.
pub fn iso1(code: &str) -> String {
    match code {
        "eng" => "en".into(),
        "ita" => "it".into(),
        "fra" => "fr".into(),
        "spa" => "es".into(),
        "dan" => "da".into(),
        "deu" => "de".into(),
        _ => code.chars().take(2).collect(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const EPHEMERAL: &str = r#"01756292 00 s 06 ephemeral 0 passing 0 short-lived 0 transient 0 transitory 0 fugacious 0 002 & 01755627 a 0000 + 14234567 n 0101 | lasting a very short time; "the ephemeral joys of childhood"; "a passing fancy""#;

    #[test]
    fn a_data_line_gives_its_words_pointers_and_gloss() {
        let s = parse_synset(EPHEMERAL).unwrap();
        assert_eq!(s.ss_type, 's');
        assert_eq!(s.words[0], "ephemeral");
        assert_eq!(s.words.len(), 6);
        assert_eq!(s.ptrs[0], ("&".into(), 1755627, 'a', "0000".into()));
        assert_eq!(s.ptrs[1].2, 'n');
        assert!(s.gloss.starts_with("lasting a very short time;"));
    }

    #[test]
    fn a_gloss_splits_into_a_sentence_and_its_first_example() {
        let (def, ex) =
            split_gloss(r#"lasting a very short time; "the ephemeral joys"; "a fancy""#);
        assert_eq!(def, "Lasting a very short time.");
        assert_eq!(ex, "the ephemeral joys");
        assert_eq!(split_gloss("a plant").1, "");
    }

    #[test]
    fn inflected_words_find_their_base_by_exception_and_by_rule() {
        assert!(candidates("ran", "ran run\n", VERB_RULES).contains(&"run".to_string()));
        assert!(candidates("flowers", "", NOUN_RULES).contains(&"flower".to_string()));
        assert!(candidates("happier", "happier happy\n", ADJ_RULES).contains(&"happy".to_string()));
        assert!(candidates("making", "", VERB_RULES).contains(&"make".to_string()));
    }

    #[test]
    fn a_satellite_adjective_gets_its_head_s_antonym() {
        let dir = std::env::temp_dir().join(format!("poco-wordnet-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        // Synset i sits at byte 300 * i: every line is padded to 300 bytes.
        let lines = [
            "00000000 00 s 01 fleeting 0 001 & 00000300 a 0000 | lasting a very short time",
            "00000300 00 a 01 temporary 0 001 ! 00000600 a 0101 | not permanent",
            "00000600 00 a 01 permanent 0 001 ! 00000300 a 0101 | lasting",
        ];
        let data: String = lines.iter().map(|l| format!("{l:<299}\n")).collect();
        std::fs::write(dir.join("data.adj"), data).unwrap();
        std::fs::write(dir.join("index.adj"), "fleeting a 1 1 & 1 0 00000000  \n").unwrap();
        let senses = WordNet::load(&dir).define("Fleeting");
        std::fs::remove_dir_all(&dir).unwrap();
        assert_eq!(senses.len(), 1);
        assert_eq!(senses[0].pos, "adjective");
        assert_eq!(senses[0].opposite, ["permanent"]);
        assert_eq!(senses[0].similar, ["temporary"]);
    }

    #[test]
    fn define_reads_the_real_wordnet() {
        let dir = std::env::var_os("POCO_WORDNET").expect("the dev shell and the package set it");
        let wn = WordNet::load(Path::new(&dir));
        let senses = wn.define("ephemeral");
        assert_eq!(senses[0].pos, "adjective");
        assert!(senses[0].similar.contains(&"transient".to_string()));
        assert!(senses[0].opposite.contains(&"permanent".to_string()));
        assert_eq!(wn.define("ran")[0].pos, "verb");
    }

    #[test]
    fn dictd_offsets_decode_from_base64() {
        assert_eq!(b64("A"), 0);
        assert_eq!(b64("B"), 1);
        assert_eq!(b64("BA"), 64);
        assert_eq!(b64("/"), 63);
        assert_eq!(b64("+"), 62);
    }

    #[test]
    fn an_index_finds_every_homograph_ignoring_case() {
        let index = "ca\tA\tB\nCasa\tB\tC\ncasa\tC\tD\ncasale\tD\tE\n";
        assert_eq!(entries(index, "CASA"), [(1, 2), (2, 3)]);
        assert!(entries(index, "cas").is_empty());
    }

    #[test]
    fn an_entry_gives_its_pronunciation_part_of_speech_and_senses() {
        let casa = parse(
            "casa //ˈkasa// //ˈkaza// <n>\n1. home, house\ndomicilio\n2. house, home\nedificio destinato all'abitazione\n",
        );
        assert_eq!(casa.pron, "/ˈkasa/");
        assert_eq!(casa.pos, "n");
        assert_eq!(casa.senses.len(), 2);
        assert_eq!(casa.senses[0].tr, "home, house");
        assert_eq!(casa.senses[1].gloss, "edificio destinato all'abitazione");
        let one = parse(
            "ephemeral //əˈfɛ.mə.ɹəl// <adj>\neffimero, fugace\nlasting for a short period of time\n",
        );
        assert_eq!(one.senses.len(), 1);
        assert_eq!(one.senses[0].tr, "effimero, fugace");
        assert_eq!(one.senses[0].gloss, "lasting for a short period of time");
    }

    #[test]
    fn stardict_idx_and_syn_rows_read_big_endian() {
        let mut idx = b"Casa\0".to_vec();
        idx.extend([0, 0, 1, 0, 0, 0, 0, 9]);
        idx.extend(b"hus\0");
        idx.extend([0, 0, 0, 5, 0, 0, 0, 2]);
        let rows = stardict_idx(&idx);
        assert_eq!(rows, [("casa".into(), 256, 9), ("hus".into(), 5, 2)]);
        let mut syn = b"Maison\0".to_vec();
        syn.extend([0, 0, 0, 1]);
        assert_eq!(stardict_syn(&syn, &rows), [("maison".into(), 5, 2)]);
        assert_eq!(Index::Star(rows).find("CASA"), [(256, 9)]);
    }

    #[test]
    fn a_wikdict_html_entry_gives_glosses_and_translations() {
        let e = parse_html(
            r#"<div>/<font color="gray">ʁa.pid</font>/<br><div><font class="grammar" color="green">adjective</font></div><ol><li>Animé, vif, entrainant<div>lively</div></li><li>Qui se meut avec vitesse<ol><li><div>quick</div></li><li><div>fast</div></li></ol></li></ol></div>"#,
        );
        assert_eq!(e.pron, "/ʁa.pid/");
        assert_eq!(e.pos, "adjective");
        assert_eq!(e.senses.len(), 2);
        assert_eq!(e.senses[0].gloss, "Animé, vif, entrainant");
        assert_eq!(e.senses[0].tr, "lively");
        assert_eq!(e.senses[1].gloss, "Qui se meut avec vitesse");
        assert_eq!(e.senses[1].tr, "quick, fast");
        let flat = parse_html("<div><div>house</div><div>home</div></div>");
        assert_eq!(flat.senses[0].tr, "house, home");
    }

    #[test]
    fn a_kaikki_line_gives_form_of_and_inflection_rows() {
        let line = r#"{"word":"Fossi","senses":[{"form_of":[{"word":"essere"}]},{"alt_of":[{"word":"fosso"}]},{"form_of":[{"word":"Fossi"}]}],"forms":[{"form":"fossa","tags":["feminine"]},{"form":"fosse","tags":["table-tags"]},{"form":"-"},{"form":"a b"},{"form":"Fossi"}]}"#;
        let mut out = Vec::new();
        forms_of(line, &mut out);
        assert_eq!(out, ["fossi\tessere", "fossi\tfosso", "fossa\tFossi"]);
        forms_of("not json", &mut out);
        assert_eq!(out.len(), 3);
    }

    #[test]
    fn forms_finds_every_lemma_of_a_form_by_binary_search() {
        let rows = [
            "abbaiare\tabbaiare2",
            "casa\tcasa2",
            "case\tcasa",
            "fossi\tessere",
            "fossi\tfosso",
            "fosso\tfossa",
            "zebra\tzebre",
        ];
        let dir = std::env::temp_dir().join(format!("poco-forms-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("forms.tsv");
        std::fs::write(&path, rows.join("\n") + "\n").unwrap();
        assert_eq!(forms(&path, "fossi"), ["essere", "fosso"]);
        assert_eq!(forms(&path, "Case"), ["casa"]);
        assert_eq!(forms(&path, "abbaiare"), ["abbaiare2"]);
        assert_eq!(forms(&path, "zebra"), ["zebre"]);
        assert!(forms(&path, "fos").is_empty());
        assert!(forms(&path, "zzz").is_empty());
        assert!(forms(&path, "aaa").is_empty());
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn italian_and_spanish_clitics_strip_to_their_bases() {
        assert_eq!(clitic_bases("it", "calpestami"), ["calpesta"]);
        assert_eq!(clitic_bases("it", "mangiarlo"), ["mangiar", "mangiare"]);
        assert_eq!(clitic_bases("it", "dimmelo"), ["dimme"]);
        assert_eq!(clitic_bases("es", "cómpralo"), ["cómpra", "compra"]);
        assert_eq!(clitic_bases("es", "dámelo"), ["dáme", "dame", "dá", "da"]);
        assert!(clitic_bases("fr", "donne-le").is_empty());
    }
}
