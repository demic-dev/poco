//! `?` and the dictionaries behind it (board HLauncherGlass): downloads what
//! `define.dictionaries` lists, removes the rest and answers `define` from WordNet and
//! the files, read in place.

use crate::{Events, Shared, greeter, run::curl_error};
use pocod::dictionary::{self, Entry, Index, Sense, WordNet};
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    path::{Path, PathBuf},
    process::Stdio,
    sync::{Arc, LazyLock, Mutex, OnceLock},
    time::Duration,
};
use tokio::{io::AsyncReadExt, process::Command};

const CATALOGUE_URL: &str = "https://freedict.org/freedict-database.json";
const FREEDICT_HOST: &str = "freedict.org";
const WIKDICT_HOST: &str = "download.wikdict.com";
const MAX_SENSES: usize = 6;
const KAIKKI_HOST: &str = "kaikki.org";
/// The most lemmas a form card names besides the one it shows.
const MAX_ALSO: usize = 2;
/// FreeDict's ISO 639-3 names for the languages Settings offers, with their ISO 639-1 and
/// kaikki.org's name for them.
const LANGUAGES: [(&str, &str, &str); 5] = [
    ("ita", "it", "Italian"),
    ("fra", "fr", "French"),
    ("spa", "es", "Spanish"),
    ("dan", "da", "Danish"),
    ("deu", "de", "German"),
];

#[derive(Default)]
pub struct Dictionaries {
    /// In the order of `define.dictionaries`.
    items: Vec<(String, Item)>,
    catalogue: Option<Arc<Value>>,
    working: bool,
}

#[derive(Clone)]
struct Item {
    state: &'static str,
    percent: u32,
    error: String,
    words: u64,
    bytes: u64,
}

impl Item {
    fn new(state: &'static str) -> Self {
        Item {
            state,
            percent: 0,
            error: String::new(),
            words: 0,
            bytes: 0,
        }
    }
}

static WORDNET: OnceLock<Option<WordNet>> = OnceLock::new();
static INDEXES: LazyLock<Mutex<HashMap<String, Arc<Index>>>> = LazyLock::new(Mutex::default);

fn wordnet() -> Option<&'static WordNet> {
    WORDNET
        .get_or_init(|| {
            let dir = std::env::var_os("POCO_WORDNET")?;
            Some(WordNet::load(Path::new(&dir)))
        })
        .as_ref()
}

fn root() -> PathBuf {
    std::env::var_os("XDG_DATA_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join(".local/share")
        })
        .join("poco/dictionaries")
}

/// The folder a dictionary lives in: `wikdict:fr-en` is `wikdict-fr-en`.
fn folder_name(name: &str) -> String {
    name.replace(':', "-")
}

/// `fr` and `en` of `wikdict:fr-en`, or `it` and `en` of `ita-eng`.
fn pair(name: &str) -> (String, String) {
    let (names, pair) = name
        .strip_prefix("wikdict:")
        .map_or((true, name), |p| (false, p));
    let (a, b) = pair.split_once('-').unwrap_or_default();
    if names {
        (dictionary::iso1(a), dictionary::iso1(b))
    } else {
        (a.to_string(), b.to_string())
    }
}

/// `list` and the `forms:xx` of every language, other than English, that a name in it reads
/// from: `?fossi` resolves through the Italian dictionaries, so their language needs forms.
fn with_forms(list: &[String]) -> Vec<String> {
    let mut all = list.to_vec();
    for name in list {
        let from = pair(name).0;
        let forms = format!("forms:{from}");
        if LANGUAGES.iter().any(|l| l.1 == from) && !all.contains(&forms) {
            all.push(forms);
        }
    }
    all
}

/// What to download (names) and what to remove (folders), given what is listed and what is
/// installed (folders).
fn plan(wanted: &[String], installed: &[String]) -> (Vec<String>, Vec<String>) {
    let folders: Vec<String> = wanted.iter().map(|n| folder_name(n)).collect();
    let add = wanted
        .iter()
        .filter(|n| !installed.contains(&folder_name(n)))
        .cloned()
        .collect();
    let remove = installed
        .iter()
        .filter(|f| !folders.contains(f))
        .cloned()
        .collect();
    (add, remove)
}

fn wikdict_zip(name: &str) -> Option<String> {
    let pair = name.strip_prefix("wikdict:")?;
    Some(format!(
        "https://download.wikdict.com/dictionaries/stardict/wikdict-{pair}.zip"
    ))
}

/// The dictd release of `name` in FreeDict's catalogue: URL, size and sha512.
fn dictd_release(catalogue: &Value, name: &str) -> Option<(String, u64, String)> {
    let entry = catalogue.as_array()?.iter().find(|e| e["name"] == name)?;
    let release = entry["releases"]
        .as_array()?
        .iter()
        .find(|r| r["platform"] == "dictd")?;
    Some((
        release["URL"].as_str()?.to_string(),
        release["size"].as_str()?.parse().ok()?,
        release["checksum"].as_str()?.to_string(),
    ))
}

/// What a Settings chip adds for `free` (a FreeDict name): FreeDict's own when its build is
/// WikDict's current one (its `sourceURL` is wikdict.com), else WikDict's.
fn chip_name(catalogue: Option<&Value>, free: &str) -> String {
    let current = catalogue
        .and_then(Value::as_array)
        .and_then(|c| c.iter().find(|e| e["name"] == free))
        .is_some_and(|e| {
            e["sourceURL"]
                .as_str()
                .is_some_and(|u| u.contains("wikdict.com"))
        });
    if current {
        return free.to_string();
    }
    let (a, b) = free.split_once('-').unwrap_or_default();
    format!("wikdict:{}-{}", dictionary::iso1(a), dictionary::iso1(b))
}

/// The languages that have the word, English first, then in the order of the list.
fn answer_order(english: bool, listed: &[String]) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for lang in english
        .then(|| "en".to_string())
        .into_iter()
        .chain(listed.iter().cloned())
    {
        if !out.contains(&lang) {
            out.push(lang);
        }
    }
    out
}

fn installed(root: &Path) -> Vec<String> {
    std::fs::read_dir(root)
        .into_iter()
        .flatten()
        .flatten()
        .filter(|e| e.path().is_dir())
        .filter_map(|e| e.file_name().into_string().ok())
        .filter(|f| !f.starts_with(".tmp-"))
        .collect()
}

/// Words and bytes on disk of one dictionary's folder.
fn stats(folder: &Path) -> (u64, u64) {
    let bytes = std::fs::read_dir(folder)
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|e| e.metadata().ok())
        .map(|m| m.len())
        .sum();
    if let Ok(forms) = std::fs::read(folder.join("forms.tsv")) {
        return (forms.iter().filter(|b| **b == b'\n').count() as u64, bytes);
    }
    let ifo = std::fs::read_to_string(folder.join("stardict.ifo")).unwrap_or_default();
    let words = match ifo.lines().find_map(|l| l.strip_prefix("wordcount=")) {
        Some(n) => n.parse().unwrap_or(0),
        None => folder
            .file_name()
            .and_then(|f| {
                std::fs::read_to_string(folder.join(format!("{}.index", f.to_str()?))).ok()
            })
            .map_or(0, |index| {
                index.lines().filter(|l| !l.starts_with("00")).count() as u64
            }),
    };
    (words, bytes)
}

fn send_items(state: &crate::State, events: &Events) {
    let _ = events.send(event(state).to_string());
}

pub fn event(st: &crate::State) -> Value {
    let items: Vec<Value> = st
        .dictionaries
        .items
        .iter()
        .map(|(name, i)| {
            json!({ "name": name, "state": i.state, "percent": i.percent, "error": i.error, "words": i.words, "bytes": i.bytes })
        })
        .collect();
    json!({ "event": "dictionaries", "items": items })
}

/// Downloads the dictionaries the config lists that aren't here and removes the others.
/// Called at start and on every config change.
pub async fn refresh(state: Shared, events: Events) {
    if greeter::active() {
        return;
    }
    let listed: Vec<String> =
        serde_json::from_value(state.lock().await.config["define"]["dictionaries"].clone())
            .unwrap_or_default();
    let wanted = with_forms(&listed);
    let root = root();
    let here = installed(&root);
    let (_, remove) = plan(&wanted, &here);
    for folder in &remove {
        let _ = std::fs::remove_dir_all(root.join(folder));
        INDEXES.lock().unwrap().remove(folder);
    }
    let mut st = state.lock().await;
    let mut old = std::mem::take(&mut st.dictionaries.items);
    st.dictionaries.items = wanted
        .iter()
        .map(|name| {
            let folder = folder_name(name);
            let item = if here.contains(&folder) {
                let (words, bytes) = stats(&root.join(&folder));
                Item {
                    words,
                    bytes,
                    ..Item::new("ready")
                }
            } else {
                old.iter()
                    .position(|(n, _)| n == name)
                    .map(|i| old.swap_remove(i).1)
                    .unwrap_or_else(|| Item::new("queued"))
            };
            (name.clone(), item)
        })
        .collect();
    send_items(&st, &events);
    start_work(&mut st, &state, &events);
}

/// Starts the download loop unless it runs, when something waits.
fn start_work(st: &mut crate::State, state: &Shared, events: &Events) {
    if st.dictionaries.working
        || !st
            .dictionaries
            .items
            .iter()
            .any(|(_, i)| i.state == "queued")
    {
        return;
    }
    st.dictionaries.working = true;
    tokio::spawn(work(state.clone(), events.clone()));
}

/// At start: what a download left half way.
pub fn clean() {
    for entry in std::fs::read_dir(root()).into_iter().flatten().flatten() {
        if entry.file_name().to_string_lossy().starts_with(".tmp-") {
            let _ = std::fs::remove_dir_all(entry.path());
        }
    }
}

async fn work(state: Shared, events: Events) {
    loop {
        let name = {
            let mut st = state.lock().await;
            let next = st
                .dictionaries
                .items
                .iter_mut()
                .find(|(_, i)| i.state == "queued");
            let Some((name, item)) = next else {
                st.dictionaries.working = false;
                return;
            };
            *item = Item::new("downloading");
            let name = name.clone();
            send_items(&st, &events);
            name
        };
        let result = download(&state, &events, &name).await;
        let mut st = state.lock().await;
        let folder = root().join(folder_name(&name));
        match st.dictionaries.items.iter_mut().find(|(n, _)| *n == name) {
            Some((_, item)) => {
                *item = match result {
                    Ok(()) => {
                        let (words, bytes) = stats(&folder);
                        Item {
                            words,
                            bytes,
                            ..Item::new("ready")
                        }
                    }
                    Err(error) => Item {
                        error,
                        ..Item::new("failed")
                    },
                }
            }
            None => {
                let _ = std::fs::remove_dir_all(&folder);
            }
        }
        send_items(&st, &events);
    }
}

async fn catalogue(state: &Shared) -> Result<Arc<Value>, String> {
    if let Some(c) = &state.lock().await.dictionaries.catalogue {
        return Ok(c.clone());
    }
    let out = Command::new("curl")
        .args(["-fsSL", "--max-time", "60", CATALOGUE_URL])
        .output()
        .await
        .map_err(|e| format!("curl: {e}"))?;
    if !out.status.success() {
        return Err(curl_error(&out, FREEDICT_HOST));
    }
    let value: Value = serde_json::from_slice(&out.stdout)
        .map_err(|_| "FreeDict's catalogue isn't JSON".to_string())?;
    let value = Arc::new(value);
    state.lock().await.dictionaries.catalogue = Some(value.clone());
    Ok(value)
}

async fn run(program: &str, args: &[&Path], dir: &Path) -> Result<std::process::Output, String> {
    Command::new(program)
        .args(args)
        .current_dir(dir)
        .output()
        .await
        .map_err(|e| format!("{program}: {e}"))
}

async fn download(state: &Shared, events: &Events, name: &str) -> Result<(), String> {
    let root = root();
    let tmp = root.join(format!(".tmp-{}", folder_name(name)));
    let _ = tokio::fs::remove_dir_all(&tmp).await;
    tokio::fs::create_dir_all(tmp.join("out"))
        .await
        .map_err(|e| format!("{}: {e}", tmp.display()))?;
    let fetched = if name.starts_with("wikdict:") {
        wikdict(state, events, name, &tmp).await
    } else if name.starts_with("forms:") {
        kaikki(state, events, name, &tmp).await
    } else {
        freedict(state, events, name, &tmp).await
    };
    let placed = match fetched {
        Ok(()) => tokio::fs::rename(tmp.join("out"), root.join(folder_name(name)))
            .await
            .map_err(|e| e.to_string()),
        Err(e) => Err(e),
    };
    let _ = tokio::fs::remove_dir_all(&tmp).await;
    placed
}

async fn freedict(state: &Shared, events: &Events, name: &str, tmp: &Path) -> Result<(), String> {
    let (url, size, checksum) = dictd_release(&*catalogue(state).await?, name)
        .ok_or_else(|| format!("FreeDict has no {name}"))?;
    let archive = tmp.join("x.tar.xz");
    curl(state, events, name, &url, &archive, size, FREEDICT_HOST).await?;
    let sum = run("sha512sum", &[&archive], tmp).await?;
    if !String::from_utf8_lossy(&sum.stdout).starts_with(&checksum) {
        return Err("The download didn't match its checksum".into());
    }
    let unpacked = run("tar", &[Path::new("-xJf"), &archive], tmp).await?;
    if !unpacked.status.success() {
        return Err("The archive is damaged".into());
    }
    let inner = tmp.join(name);
    let dz = inner.join(format!("{name}.dict.dz"));
    let plain = tokio::fs::File::create(tmp.join("out").join(format!("{name}.dict")))
        .await
        .map_err(|e| e.to_string())?;
    let status = Command::new("gzip")
        .arg("-dc")
        .arg(&dz)
        .stdout(plain.into_std().await)
        .status()
        .await
        .map_err(|e| format!("gzip: {e}"))?;
    if !status.success() {
        return Err("The archive is damaged".into());
    }
    tokio::fs::rename(
        inner.join(format!("{name}.index")),
        tmp.join("out").join(format!("{name}.index")),
    )
    .await
    .map_err(|e| e.to_string())
}

/// The `Content-Length` of `url`, or `missing()` when the server answers 404.
async fn content_length(
    url: &str,
    host: &str,
    missing: impl FnOnce() -> String,
) -> Result<u64, String> {
    let head = Command::new("curl")
        .args(["-fsSIL", "--max-time", "30", url])
        .output()
        .await
        .map_err(|e| format!("curl: {e}"))?;
    if !head.status.success() {
        return Err(if head.status.code() == Some(22) {
            missing()
        } else {
            curl_error(&head, host)
        });
    }
    Ok(String::from_utf8_lossy(&head.stdout)
        .lines()
        .filter_map(|l| {
            l.to_lowercase()
                .strip_prefix("content-length:")
                .map(str::to_string)
        })
        .next_back()
        .and_then(|n| n.trim().parse().ok())
        .unwrap_or(0))
}

/// Builds `forms.tsv` of a language from kaikki.org's Wiktionary extract: downloads the
/// gzipped JSONL, then reads it once into sorted `form\tlemma` rows.
async fn kaikki(state: &Shared, events: &Events, name: &str, tmp: &Path) -> Result<(), String> {
    let code = &name["forms:".len()..];
    let language = LANGUAGES
        .iter()
        .find(|l| l.1 == code)
        .map(|l| l.2)
        .ok_or("kaikki.org has no such language")?;
    let url = format!(
        "https://{KAIKKI_HOST}/dictionary/{language}/kaikki.org-dictionary-{language}.jsonl.gz"
    );
    let size = content_length(&url, KAIKKI_HOST, || {
        format!("kaikki.org has no {language}")
    })
    .await?;
    let gz = tmp.join("x.jsonl.gz");
    curl(state, events, name, &url, &gz, size, KAIKKI_HOST).await?;
    {
        let mut st = state.lock().await;
        if let Some((_, item)) = st.dictionaries.items.iter_mut().find(|(n, _)| n == name) {
            *item = Item::new("building");
        }
        send_items(&st, events);
    }
    let out = tmp.join("out").join("forms.tsv");
    tokio::task::spawn_blocking(move || build_forms(&gz, &out))
        .await
        .map_err(|e| e.to_string())?
}

fn build_forms(gz: &Path, out: &Path) -> Result<(), String> {
    use std::io::{BufRead, Write};
    let mut gzip = std::process::Command::new("gzip")
        .arg("-dc")
        .arg(gz)
        .stdout(Stdio::piped())
        .spawn()
        .map_err(|e| format!("gzip: {e}"))?;
    let stdout = gzip.stdout.take().ok_or("gzip: no output")?;
    let mut rows = Vec::new();
    for line in std::io::BufReader::new(stdout).lines() {
        let Ok(line) = line else { break };
        dictionary::forms_of(&line, &mut rows);
    }
    if !gzip.wait().is_ok_and(|s| s.success()) {
        return Err("The download is damaged".into());
    }
    rows.sort_unstable();
    rows.dedup();
    let mut file = std::io::BufWriter::new(std::fs::File::create(out).map_err(|e| e.to_string())?);
    for row in &rows {
        writeln!(file, "{row}").map_err(|e| e.to_string())?;
    }
    file.flush().map_err(|e| e.to_string())
}

async fn wikdict(state: &Shared, events: &Events, name: &str, tmp: &Path) -> Result<(), String> {
    let url = wikdict_zip(name).ok_or("not a WikDict name")?;
    let size = content_length(&url, WIKDICT_HOST, || {
        format!("WikDict has no {}", &name["wikdict:".len()..])
    })
    .await?;
    let zip = tmp.join("x.zip");
    curl(state, events, name, &url, &zip, size, WIKDICT_HOST).await?;
    let tested = run("unzip", &[Path::new("-tq"), &zip], tmp).await?;
    if !tested.status.success() {
        return Err("The zip is damaged".into());
    }
    let out = tmp.join("out");
    run(
        "unzip",
        &[Path::new("-qj"), &zip, Path::new("-d"), &out],
        tmp,
    )
    .await?;
    let dz = out.join("stardict.dict.dz");
    if dz.exists() {
        let plain = std::fs::File::create(out.join("stardict.dict")).map_err(|e| e.to_string())?;
        let status = Command::new("gzip")
            .arg("-dc")
            .arg(&dz)
            .stdout(plain)
            .status()
            .await
            .map_err(|e| format!("gzip: {e}"))?;
        if !status.success() {
            return Err("The zip is damaged".into());
        }
        let _ = std::fs::remove_file(dz);
    }
    Ok(())
}

/// `curl` to `to`, with the percent of `total` bytes in the item twice a second.
async fn curl(
    state: &Shared,
    events: &Events,
    name: &str,
    url: &str,
    to: &Path,
    total: u64,
    host: &str,
) -> Result<(), String> {
    let mut child = Command::new("curl")
        .args(["-fsSL", "--max-time", "600", "-o"])
        .arg(to)
        .arg(url)
        .stderr(Stdio::piped())
        .kill_on_drop(true)
        .spawn()
        .map_err(|e| format!("curl: {e}"))?;
    let mut stderr = child.stderr.take();
    let said = tokio::spawn(async move {
        let mut text = String::new();
        if let Some(e) = stderr.as_mut() {
            let _ = e.read_to_string(&mut text).await;
        }
        text
    });
    let mut tick = tokio::time::interval(Duration::from_millis(500));
    let wait = child.wait();
    tokio::pin!(wait);
    let status = loop {
        tokio::select! {
            status = &mut wait => break status.map_err(|e| format!("curl: {e}"))?,
            _ = tick.tick() => {
                let done = std::fs::metadata(to).map_or(0, |m| m.len());
                let percent = (done * 100).checked_div(total).map_or(0, |p| p.min(99) as u32);
                let mut st = state.lock().await;
                if let Some((_, item)) = st.dictionaries.items.iter_mut().find(|(n, _)| n == name) {
                    item.percent = percent;
                }
                send_items(&st, events);
            }
        }
    };
    if status.success() {
        return Ok(());
    }
    let stderr = said.await.unwrap_or_default();
    Err(curl_error(
        &std::process::Output {
            status,
            stdout: Vec::new(),
            stderr: stderr.into_bytes(),
        },
        host,
    ))
}

pub async fn handle(op: &str, req: &Value, state: &Shared, events: &Events) -> Option<Value> {
    Some(match op {
        "define" => define(req, state).await,
        "dict.list" => {
            let catalogue = catalogue(state).await.ok();
            let pairs: serde_json::Map<String, Value> = LANGUAGES
                .iter()
                .map(|(three, two, _)| {
                    let names = [format!("{three}-eng"), format!("eng-{three}")]
                        .map(|free| chip_name(catalogue.as_deref(), &free));
                    (two.to_string(), json!(names))
                })
                .collect();
            json!({ "pairs": pairs })
        }
        "dict.retry" => {
            let name = req["name"].as_str().unwrap_or_default();
            let mut st = state.lock().await;
            if let Some((_, item)) = st
                .dictionaries
                .items
                .iter_mut()
                .find(|(n, i)| n == name && i.state == "failed")
            {
                *item = Item::new("queued");
            }
            send_items(&st, events);
            start_work(&mut st, state, events);
            json!({ "ok": true })
        }
        _ => return None,
    })
}

struct Source {
    name: String,
    from: String,
    to: String,
    index: Arc<Index>,
    dict: PathBuf,
    html: bool,
}

fn load(name: &str) -> Option<Source> {
    let folder = folder_name(name);
    let dir = root().join(&folder);
    let html = name.starts_with("wikdict:");
    let cached = INDEXES.lock().unwrap().get(&folder).cloned();
    let (from, to) = pair(name);
    let index = match cached {
        Some(index) => index,
        None => {
            let index = if html {
                let rows = dictionary::stardict_idx(&std::fs::read(dir.join("stardict.idx")).ok()?);
                let syn = std::fs::read(dir.join("stardict.syn")).unwrap_or_default();
                let mut all = dictionary::stardict_syn(&syn, &rows);
                all.extend(rows);
                Index::Star(all)
            } else {
                let bytes = std::fs::read(dir.join(format!("{folder}.index"))).ok()?;
                Index::Dict(String::from_utf8_lossy(&bytes).into_owned())
            };
            let index = Arc::new(index);
            INDEXES
                .lock()
                .unwrap()
                .insert(folder.clone(), index.clone());
            index
        }
    };
    let dict = dir.join(if html {
        "stardict.dict".to_string()
    } else {
        format!("{folder}.dict")
    });
    Some(Source {
        name: name.to_string(),
        from,
        to,
        index,
        dict,
        html,
    })
}

impl Source {
    fn entries(&self, word: &str) -> Vec<Entry> {
        self.index
            .find(word)
            .into_iter()
            .filter_map(|(offset, len)| dictionary::read(&self.dict, offset, len).ok())
            .map(|text| {
                if self.html {
                    dictionary::parse_html(&text)
                } else {
                    dictionary::parse(&text)
                }
            })
            .collect()
    }
}

fn pos_name(pos: &str) -> String {
    match pos {
        "n" => "noun",
        "v" => "verb",
        "adj" => "adjective",
        "adv" => "adverb",
        other => other,
    }
    .to_string()
}

/// The lemma a form card shows, and the other lemmas of the same form.
struct Form {
    lemma: String,
    also: Vec<String>,
}

/// The lemma of `word` in the language of `forms` (a `forms.tsv`) that `has` knows, trying
/// the word, then its clitic bases. `None` when `word` is a lemma itself or nothing fits.
fn resolve(lang: &str, forms: &Path, word: &str, has: impl Fn(&str) -> bool) -> Option<Form> {
    if has(word) {
        return None;
    }
    let bases = dictionary::clitic_bases(lang, word);
    let mut found: Vec<String> = Vec::new();
    for candidate in std::iter::once(word.to_string()).chain(bases.iter().cloned()) {
        let own = (candidate != word).then(|| candidate.clone());
        for lemma in own.into_iter().chain(dictionary::forms(forms, &candidate)) {
            if !found.contains(&lemma) && has(&lemma) {
                found.push(lemma);
            }
        }
        if !found.is_empty() {
            break;
        }
    }
    let mut found = found.into_iter();
    let lemma = found.next()?;
    Some(Form {
        lemma,
        also: found.take(MAX_ALSO).collect(),
    })
}

/// The card for `word`: WordNet's senses for English, a dictionary's for any other language.
/// `forms` are the `forms.tsv` files by language, to find the lemma of an inflected word.
fn lookup(
    sources: &[Source],
    forms: &[(String, PathBuf)],
    word: &str,
    lang: Option<&str>,
) -> Value {
    let wordnet_senses: Vec<Sense> = wordnet().map(|w| w.define(word)).unwrap_or_default();
    let resolved: HashMap<&str, Form> = forms
        .iter()
        .filter_map(|(code, path)| {
            let has = |w: &str| {
                sources
                    .iter()
                    .any(|s| s.from == *code && !s.entries(w).is_empty())
            };
            Some((code.as_str(), resolve(code, path, word, has)?))
        })
        .collect();
    let hits: Vec<(&Source, Vec<Entry>)> = sources
        .iter()
        .map(|s| {
            let w = resolved.get(s.from.as_str()).map_or(word, |f| &f.lemma);
            (s, s.entries(w))
        })
        .filter(|(_, e)| !e.is_empty())
        .collect();
    let listed: Vec<String> = hits.iter().map(|(s, _)| s.from.clone()).collect();
    let present = answer_order(
        !wordnet_senses.is_empty() || listed.iter().any(|l| l == "en"),
        &listed,
    );
    let Some(lang) = lang
        .filter(|l| present.iter().any(|p| p == l))
        .or(present.first().map(String::as_str))
    else {
        return json!({ "word": word, "lang": "en", "source": "", "pron": "", "senses": [], "translations": [], "others": [] });
    };
    let mine: Vec<&(&Source, Vec<Entry>)> = hits.iter().filter(|(s, _)| s.from == lang).collect();
    let main = mine
        .iter()
        .find(|(s, _)| s.to == "en")
        .or(mine.first())
        .copied();
    let (source, senses): (String, Vec<Sense>) = if lang == "en" && !wordnet_senses.is_empty() {
        ("WordNet".into(), wordnet_senses)
    } else if let Some((s, entries)) = main {
        let senses = entries
            .iter()
            .flat_map(|e| {
                e.senses.iter().map(|t| Sense {
                    pos: pos_name(&e.pos),
                    def: if t.gloss.is_empty() {
                        t.tr.clone()
                    } else {
                        t.gloss.clone()
                    },
                    ex: if t.gloss.is_empty() {
                        String::new()
                    } else {
                        t.tr.clone()
                    },
                    ..Default::default()
                })
            })
            .take(MAX_SENSES)
            .collect();
        (s.name.clone(), senses)
    } else {
        (String::new(), Vec::new())
    };
    let pron = mine
        .iter()
        .flat_map(|(_, entries)| entries)
        .map(|e| e.pron.clone())
        .find(|p| !p.is_empty())
        .unwrap_or_default();
    let mut translations: Vec<Value> = Vec::new();
    for (s, entries) in &mine {
        let text = entries
            .iter()
            .flat_map(|e| &e.senses)
            .map(|t| t.tr.as_str())
            .find(|t| !t.is_empty());
        if let (Some(text), true) = (
            text,
            s.to != lang && !translations.iter().any(|t| t["to"] == s.to.as_str()),
        ) {
            translations.push(json!({ "to": s.to, "text": text, "dict": s.name }));
        }
    }
    let others: Vec<&String> = present.iter().filter(|p| *p != lang).collect();
    let form = resolved.get(lang);
    let shown = form.map_or(word, |f| &f.lemma);
    let mut card = json!({ "word": shown, "lang": lang, "source": source, "pron": pron, "senses": senses, "translations": translations, "others": others });
    if let Some(f) = form {
        card["form"] = json!({ "of": f.lemma, "also": f.also });
    }
    card
}

async fn define(req: &Value, state: &Shared) -> Value {
    let word = req["word"].as_str().unwrap_or_default().trim().to_string();
    let lang = req["lang"].as_str().map(String::from);
    let ready: Vec<String> = state
        .lock()
        .await
        .dictionaries
        .items
        .iter()
        .filter(|(_, i)| i.state == "ready")
        .map(|(n, _)| n.clone())
        .collect();
    let looked = tokio::task::spawn_blocking(move || {
        let sources: Vec<Source> = ready
            .iter()
            .filter(|n| !n.starts_with("forms:"))
            .filter_map(|n| load(n))
            .collect();
        let forms: Vec<(String, PathBuf)> = ready
            .iter()
            .filter_map(|n| n.strip_prefix("forms:"))
            .map(|code| {
                let path = root().join(folder_name(&format!("forms:{code}")));
                (code.to_string(), path.join("forms.tsv"))
            })
            .collect();
        if wordnet().is_none() && sources.is_empty() {
            return json!({ "disabled": "define", "why": "Define needs WordNet or a dictionary: add one in Settings › Region & language" });
        }
        lookup(&sources, &forms, &word, lang.as_deref())
    })
    .await;
    looked.unwrap_or_else(|e| json!({ "error": e.to_string() }))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn names(list: &[&str]) -> Vec<String> {
        list.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn wanted_names_download_and_unlisted_ones_go() {
        let (add, remove) = plan(
            &names(&["ita-eng", "wikdict:fr-en", "eng-spa"]),
            &names(&["ita-eng", "wikdict-da-en", "wikdict-fr-en"]),
        );
        assert_eq!(add, ["eng-spa"]);
        assert_eq!(remove, ["wikdict-da-en"]);
    }

    #[test]
    fn the_dictd_release_comes_from_the_catalogue() {
        let catalogue = json!([
            { "releases": [] },
            { "name": "ita-eng", "sourceURL": "http://www.wikdict.com/", "releases": [
                { "platform": "slob", "URL": "https://x/ita-eng.slob", "size": "1", "checksum": "a" },
                { "platform": "dictd", "URL": "https://x/ita-eng.dictd.tar.xz", "size": "929528", "checksum": "5d4d" }
            ] },
            { "name": "fra-eng", "sourceURL": "https://freedict.org/", "releases": [] }
        ]);
        assert_eq!(
            dictd_release(&catalogue, "ita-eng"),
            Some((
                "https://x/ita-eng.dictd.tar.xz".into(),
                929528,
                "5d4d".into()
            ))
        );
        assert_eq!(dictd_release(&catalogue, "fra-eng"), None);
        assert_eq!(chip_name(Some(&catalogue), "ita-eng"), "ita-eng");
        assert_eq!(chip_name(Some(&catalogue), "fra-eng"), "wikdict:fr-en");
        assert_eq!(chip_name(None, "eng-dan"), "wikdict:en-da");
    }

    #[test]
    fn a_wikdict_name_maps_to_its_zip_url_and_folder() {
        assert_eq!(
            wikdict_zip("wikdict:fr-en").unwrap(),
            "https://download.wikdict.com/dictionaries/stardict/wikdict-fr-en.zip"
        );
        assert_eq!(wikdict_zip("ita-eng"), None);
        assert_eq!(folder_name("wikdict:fr-en"), "wikdict-fr-en");
        assert_eq!(pair("wikdict:fr-en"), ("fr".into(), "en".into()));
        assert_eq!(pair("ita-eng"), ("it".into(), "en".into()));
    }

    #[test]
    fn english_answers_first_then_the_listed_order() {
        assert_eq!(
            answer_order(true, &names(&["it", "fr"])),
            ["en", "it", "fr"]
        );
        assert_eq!(
            answer_order(false, &names(&["fr", "it", "fr"])),
            ["fr", "it"]
        );
        assert_eq!(answer_order(true, &names(&["it", "en"])), ["en", "it"]);
    }

    #[test]
    fn a_language_with_dictionaries_also_wants_its_forms() {
        assert_eq!(
            with_forms(&names(&["ita-eng", "eng-spa", "wikdict:fr-en"])),
            [
                "ita-eng",
                "eng-spa",
                "wikdict:fr-en",
                "forms:it",
                "forms:fr"
            ]
        );
        assert!(with_forms(&names(&["eng-eng"])).len() == 1);
    }

    #[test]
    fn an_inflected_word_resolves_to_the_lemma_a_dictionary_has() {
        let dir = std::env::temp_dir().join(format!("poco-resolve-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("forms.tsv");
        std::fs::write(
            &path,
            "calpesta\tcalpestare\ncase\tcasa\nfossi\tessere\nfossi\tfosso\nfossi\tfossi2\nmangiare\tmangiare\n",
        )
        .unwrap();
        let has = |w: &str| ["essere", "fosso", "casa", "calpestare", "mangiare"].contains(&w);
        let of = |w: &str| resolve("it", &path, w, has).map(|f| (f.lemma, f.also));
        assert_eq!(of("fossi"), Some(("essere".into(), vec!["fosso".into()])));
        assert_eq!(of("case"), Some(("casa".into(), vec![])));
        assert_eq!(of("calpestami"), Some(("calpestare".into(), vec![])));
        assert_eq!(of("mangiarlo"), Some(("mangiare".into(), vec![])));
        assert_eq!(of("casa"), None);
        assert_eq!(of("dimmelo"), None);
        std::fs::remove_dir_all(dir).unwrap();
    }
}
