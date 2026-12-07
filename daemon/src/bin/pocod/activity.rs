//! Activity (board HActivity): what runs, grouped by app, read from /proc and /sys without
//! root. The palette asks for a sample every second while it shows Activity; on its own,
//! pocod samples every 10 s for the alerts: a strip chip for an app that keeps the CPU busy,
//! a notification before memory runs out, one when the machine runs hot.

use crate::{Events, Shared, State, now, post};
use pocod::notifications::Notification;
use serde_json::{Value, json};
use std::{
    collections::{HashMap, HashSet, VecDeque},
    fs,
    os::unix::fs::MetadataExt,
    time::Duration,
};

/// The alerts' sampling period.
const ALERT_TICK: Duration = Duration::from_secs(10);
/// How long End waits before offering Force quit.
const GRACE: Duration = Duration::from_secs(5);
/// Samples kept for the sparklines: a minute at one a second.
const HISTORY: usize = 60;
/// Memory pressure (PSI `some avg10`, in %) that warns before the OOM killer.
const PRESSURE_WARN: f64 = 10.0;
/// PSI updates its averages every 2 s (`PSI_FREQ` in kernel/sched/psi.c).
const PRESSURE_TICK: Duration = Duration::from_secs(2);
/// CPU pressure (`some avg10`, in %) that pauses motion, and the level it must fall under to
/// come back. On satie (8 cores) 8 busy loops read 15 and 16 read 57: 40 is more work than cores.
const CPU_BUSY: f64 = 40.0;
const CPU_CALM: f64 = 20.0;
/// Memory pressure that pauses motion: half the warning, so motion stops first.
const MEMORY_BUSY: f64 = PRESSURE_WARN / 2.0;
const MEMORY_CALM: f64 = 1.0;
/// The shell and compositor end themselves from inside: `> restart shell` instead.
const GUARDED: &[&str] = &["niri", "quickshell", "pocod", "poco"];

#[derive(Clone, Default)]
struct Proc {
    pid: u32,
    ppid: u32,
    comm: String,
    ticks: u64,
    threads: u64,
    start: u64,
    rss: u64,
    uid: u32,
    cgroup: String,
}

/// One reading of the counters that need two readings to become rates.
#[derive(Default)]
struct Counters {
    /// pid → (start, ticks): the start time tells a reused pid from the old one.
    procs: HashMap<u32, (u64, u64)>,
    total: u64,
    idle: u64,
    cores: Vec<(u64, u64)>,
    net: (u64, u64),
    disk: (u64, u64),
    at: Option<std::time::Instant>,
}

#[derive(Default)]
pub struct Sampler {
    last: Counters,
    /// Group key → its CPU over the last minute.
    history: HashMap<String, VecDeque<f64>>,
    /// cpu %, memory GB, network MB/s down, power W, disk MB/s.
    machine: VecDeque<[f64; 5]>,
}

#[derive(Default)]
pub struct Activity {
    pub sampler: Sampler,
    /// Groups stopped with ctrl+p.
    paused: HashSet<String>,
    /// Groups the CPU alert already named, and since when each has been busy.
    busy_since: HashMap<String, u64>,
    pressure_warned: bool,
    heat_warned: bool,
    /// CPU or memory pressure is high: the shell turns motion off.
    pub busy: bool,
}

fn read(path: &str) -> String {
    fs::read_to_string(path).unwrap_or_default()
}

/// `/proc/<pid>/stat`: the name is in parentheses and may hold spaces.
fn parse_stat(line: &str) -> Option<(String, Vec<u64>)> {
    let open = line.find('(')?;
    let close = line.rfind(')')?;
    let comm = line[open + 1..close].to_string();
    // Fields from the state on (field 3), with the state itself as 0.
    let rest: Vec<u64> = line
        .get(close + 2..)?
        .split(' ')
        .map(|f| f.parse().unwrap_or(0))
        .collect();
    (rest.len() > 21).then_some((comm, rest))
}

fn procs() -> Vec<Proc> {
    let page = unsafe { libc::sysconf(libc::_SC_PAGESIZE) }.max(4096) as u64;
    let Ok(dir) = fs::read_dir("/proc") else {
        return Vec::new();
    };
    dir.flatten()
        .filter_map(|e| {
            let pid: u32 = e.file_name().to_str()?.parse().ok()?;
            let (comm, f) = parse_stat(&read(&format!("/proc/{pid}/stat")))?;
            // Kernel threads: children of kthreadd, and kthreadd itself.
            let ppid = f[1] as u32;
            if pid == 2 || ppid == 2 {
                return None;
            }
            let cgroup = read(&format!("/proc/{pid}/cgroup"))
                .lines()
                .find_map(|l| l.strip_prefix("0::"))
                .unwrap_or_default()
                .to_string();
            Some(Proc {
                pid,
                ppid,
                comm,
                ticks: f[11] + f[12],
                threads: f[17],
                start: f[19],
                rss: f[21] * page,
                uid: e.metadata().map(|m| m.uid()).unwrap_or(0),
                cgroup,
            })
        })
        .collect()
}

/// An app's name from its systemd scope or service: `app-niri-foot-4812.scope` is foot.
pub fn app_name(cgroup: &str) -> Option<String> {
    let leaf = cgroup.rsplit('/').next()?;
    let unit = leaf
        .strip_suffix(".scope")
        .or_else(|| leaf.strip_suffix(".service"))?;
    let unit = unit.strip_prefix("app-")?;
    let unit = unit.split('@').next().unwrap_or(unit);
    let unit = ["niri-", "gnome-", "flatpak-"]
        .iter()
        .find_map(|p| unit.strip_prefix(p))
        .unwrap_or(unit);
    let unit = match unit.rsplit_once('-') {
        Some((name, tail)) if tail.chars().all(|c| c.is_ascii_hexdigit()) => name,
        _ => unit,
    };
    Some(unit.to_string())
}

/// A program's own name from its command line: NixOS wraps programs as `.name-wrapped`.
pub fn clean(name: &str) -> String {
    let name = name
        .rsplit('/')
        .next()
        .unwrap_or(name)
        .trim_start_matches('.');
    match name.rsplit_once('-') {
        Some((base, tail)) if tail.len() >= 3 && "wrapped".starts_with(tail) => base.to_string(),
        _ => name.to_string(),
    }
}

/// The first words of a process's command line, programs by their own name: `cargo build`.
fn command(pid: u32, comm: &str) -> String {
    let raw = fs::read(format!("/proc/{pid}/cmdline")).unwrap_or_default();
    let mut words = raw
        .split(|b| *b == 0)
        .filter(|w| !w.is_empty())
        .map(|w| String::from_utf8_lossy(w).to_string());
    let Some(first) = words.next() else {
        return clean(comm);
    };
    let mut out = clean(&first);
    if let Some(arg) = words
        .next()
        .filter(|a| !a.starts_with('-') && !a.contains('/') && a.len() < 24)
    {
        out = format!("{out} {arg}");
    }
    out
}

/// Low, Medium or High: a label from the share of the machine, not a wattage.
pub fn energy(cpu: f64) -> &'static str {
    if cpu >= 15.0 {
        "High"
    } else if cpu >= 5.0 {
        "Medium"
    } else {
        "Low"
    }
}

/// The process whose tree a process belongs to: up the parents while they share its cgroup,
/// stopping below the compositor, which starts apps that have no scope of their own.
fn root_of(pid: u32, by_pid: &HashMap<u32, &Proc>) -> u32 {
    let mut p = pid;
    for _ in 0..64 {
        let Some(me) = by_pid.get(&p) else { break };
        let Some(parent) = by_pid.get(&me.ppid) else {
            break;
        };
        if parent.pid <= 1 || parent.cgroup != me.cgroup || parent.comm == "niri" {
            break;
        }
        p = parent.pid;
    }
    p
}

fn cpu_line(line: &str) -> (u64, u64) {
    let f: Vec<u64> = line
        .split_whitespace()
        .skip(1)
        .map(|x| x.parse().unwrap_or(0))
        .collect();
    let idle = f.get(3).copied().unwrap_or(0) + f.get(4).copied().unwrap_or(0);
    (f.iter().sum(), idle)
}

fn net_bytes() -> (u64, u64) {
    read("/proc/net/dev")
        .lines()
        .skip(2)
        .filter_map(|l| {
            let (name, rest) = l.split_once(':')?;
            if name.trim() == "lo" {
                return None;
            }
            let f: Vec<u64> = rest
                .split_whitespace()
                .map(|x| x.parse().unwrap_or(0))
                .collect();
            Some((f[0], f[8]))
        })
        .fold((0, 0), |a, b| (a.0 + b.0, a.1 + b.1))
}

/// Bytes read and written by whole disks, not their partitions.
fn disk_bytes() -> (u64, u64) {
    read("/proc/diskstats")
        .lines()
        .filter_map(|l| {
            let f: Vec<&str> = l.split_whitespace().collect();
            let name = *f.get(2)?;
            let whole = (name.starts_with("nvme") && !name.contains('p'))
                || (name.starts_with("mmcblk") && !name.contains('p'))
                || ((name.starts_with("sd") || name.starts_with("vd")) && name.len() == 3);
            whole.then(|| {
                let n = |i: usize| f.get(i).and_then(|x| x.parse::<u64>().ok()).unwrap_or(0);
                (n(5) * 512, n(9) * 512)
            })
        })
        .fold((0, 0), |a, b| (a.0 + b.0, a.1 + b.1))
}

fn meminfo() -> HashMap<String, u64> {
    read("/proc/meminfo")
        .lines()
        .filter_map(|l| {
            let (k, v) = l.split_once(':')?;
            Some((
                k.to_string(),
                v.split_whitespace().next()?.parse::<u64>().ok()? * 1024,
            ))
        })
        .collect()
}

/// PSI's `some avg10` for `resource` ("cpu" or "memory"), in %.
fn pressure(resource: &str) -> f64 {
    read(&format!("/proc/pressure/{resource}"))
        .split_whitespace()
        .find_map(|f| f.strip_prefix("avg10="))
        .and_then(|v| v.parse().ok())
        .unwrap_or(0.0)
}

/// The hottest sensor in °C and the fastest fan in rpm.
fn heat() -> (Option<f64>, Option<f64>) {
    let (mut temp, mut fan): (Option<f64>, Option<f64>) = (None, None);
    let Ok(dir) = fs::read_dir("/sys/class/hwmon") else {
        return (None, None);
    };
    for d in dir.flatten() {
        let Ok(files) = fs::read_dir(d.path()) else {
            continue;
        };
        for f in files.flatten() {
            let name = f.file_name().to_string_lossy().to_string();
            let Ok(v) = fs::read_to_string(f.path()) else {
                continue;
            };
            let Ok(v) = v.trim().parse::<f64>() else {
                continue;
            };
            if name.starts_with("temp") && name.ends_with("_input") && v > 0.0 {
                temp = Some(temp.map_or(v / 1000.0, |t: f64| t.max(v / 1000.0)));
            } else if name.starts_with("fan") && name.ends_with("_input") {
                fan = Some(fan.map_or(v, |x: f64| x.max(v)));
            }
        }
    }
    (temp, fan)
}

/// The battery's draw in W, charge in %, hours left at this draw, and whether it discharges.
fn battery() -> Option<(f64, f64, Option<f64>, bool)> {
    let dir = fs::read_dir("/sys/class/power_supply").ok()?;
    for d in dir.flatten() {
        let p = d.path();
        let get = |f: &str| {
            fs::read_to_string(p.join(f))
                .ok()
                .and_then(|v| v.trim().parse::<f64>().ok())
        };
        if fs::read_to_string(p.join("type"))
            .unwrap_or_default()
            .trim()
            != "Battery"
        {
            continue;
        }
        // Apple's SMC reports the current as negative while discharging.
        let watts = get("power_now")
            .or_else(|| Some(get("current_now")? * get("voltage_now")? / 1e6))
            .unwrap_or(0.0)
            .abs()
            / 1e6;
        let energy =
            get("energy_now").or_else(|| Some(get("charge_now")? * get("voltage_now")? / 1e6));
        let discharging = fs::read_to_string(p.join("status"))
            .unwrap_or_default()
            .trim()
            == "Discharging";
        let hours = energy
            .filter(|_| discharging && watts > 0.1)
            .map(|e| e / 1e6 / watts);
        return Some((watts, get("capacity").unwrap_or(0.0), hours, discharging));
    }
    None
}

fn root_usage() -> Option<(u64, u64)> {
    let mut s: libc::statvfs = unsafe { std::mem::zeroed() };
    let ok = unsafe { libc::statvfs(c"/".as_ptr(), &mut s) } == 0;
    ok.then(|| {
        let size = s.f_blocks * s.f_frsize;
        (size - s.f_bfree * s.f_frsize, size)
    })
}

impl Sampler {
    /// Reads everything once. `pids_awake` are processes holding a sleep or idle inhibitor.
    pub fn sample(
        &mut self,
        me: u32,
        pids_awake: &HashSet<u32>,
        paused: &HashSet<String>,
    ) -> Value {
        let stat = read("/proc/stat");
        let mut lines = stat.lines();
        let (total, idle) = lines.next().map(cpu_line).unwrap_or_default();
        let cores: Vec<(u64, u64)> = lines
            .take_while(|l| l.starts_with("cpu"))
            .map(cpu_line)
            .collect();
        let all = procs();
        let by_pid: HashMap<u32, &Proc> = all.iter().map(|p| (p.pid, p)).collect();
        let dt = total.saturating_sub(self.last.total).max(1) as f64;
        let secs = self
            .last
            .at
            .map_or(1.0, |a| a.elapsed().as_secs_f64().max(0.1));
        let share = |p: &Proc| match self.last.procs.get(&p.pid) {
            Some((start, ticks)) if *start == p.start => {
                p.ticks.saturating_sub(*ticks) as f64 / dt * 100.0
            }
            _ => 0.0,
        };

        // Group by tree; each group is named by its scope, else by its first process.
        let mut groups: HashMap<u32, Vec<&Proc>> = HashMap::new();
        for p in &all {
            groups.entry(root_of(p.pid, &by_pid)).or_default().push(p);
        }
        let boot_ticks = read("/proc/uptime")
            .split_whitespace()
            .next()
            .and_then(|u| u.parse::<f64>().ok())
            .unwrap_or(0.0)
            * 100.0;
        let mut apps: Vec<Value> = groups
            .into_iter()
            .map(|(root, list)| {
                let head = by_pid[&root];
                let key = format!("{root}:{}", head.start);
                let cpu: f64 = list.iter().map(|p| share(p)).sum();
                let mut kids: HashMap<&str, (u32, f64)> = HashMap::new();
                for p in list.iter().filter(|p| p.pid != root) {
                    let k = kids.entry(p.comm.trim_start_matches('.')).or_default();
                    k.0 += 1;
                    k.1 += share(p);
                }
                let mut kids: Vec<(&str, (u32, f64))> = kids.into_iter().collect();
                kids.sort_by(|a, b| b.1.1.total_cmp(&a.1.1));
                let history = self.history.entry(key.clone()).or_default();
                history.push_back(cpu);
                if history.len() > HISTORY {
                    history.pop_front();
                }
                let cmd = command(root, &head.comm);
                json!({
                    "key": key,
                    "name": cmd.split(' ').next().unwrap_or_default(),
                    "cmd": cmd,
                    "app": app_name(&head.cgroup),
                    "comm": head.comm,
                    "unit": head.cgroup.rsplit('/').next().unwrap_or_default(),
                    "pids": list.iter().map(|p| p.pid).collect::<Vec<_>>(),
                    "count": list.len(),
                    "cpu": cpu,
                    "mem": list.iter().map(|p| p.rss).sum::<u64>(),
                    "threads": list.iter().map(|p| p.threads).sum::<u64>(),
                    "age": ((boot_ticks - head.start as f64) / 100.0).max(0.0) as u64,
                    "energy": energy(cpu),
                    "awake": list.iter().any(|p| pids_awake.contains(&p.pid)),
                    "paused": paused.contains(&key),
                    "system": head.uid != me,
                    "guarded": GUARDED.contains(&head.comm.as_str()),
                    "children": kids.iter().take(5).map(|(n, (c, cpu))| json!({ "name": n, "count": c, "cpu": cpu })).collect::<Vec<_>>(),
                    "history": history,
                })
            })
            .collect();
        apps.sort_by(|a, b| {
            b["cpu"]
                .as_f64()
                .unwrap_or(0.0)
                .total_cmp(&a["cpu"].as_f64().unwrap_or(0.0))
        });
        let keys: HashSet<&str> = apps.iter().filter_map(|a| a["key"].as_str()).collect();
        self.history.retain(|k, _| keys.contains(k.as_str()));

        // The machine.
        let cpu = 100.0 * (1.0 - idle.saturating_sub(self.last.idle) as f64 / dt);
        let core_use: Vec<f64> = cores
            .iter()
            .enumerate()
            .map(|(i, (t, idle))| {
                let (pt, pi) = self.last.cores.get(i).copied().unwrap_or_default();
                100.0 * (1.0 - idle.saturating_sub(pi) as f64 / t.saturating_sub(pt).max(1) as f64)
            })
            .collect();
        let m = meminfo();
        let mem = |k: &str| m.get(k).copied().unwrap_or(0);
        let cache = mem("Cached") + mem("Buffers") + mem("SReclaimable");
        let used = mem("MemTotal").saturating_sub(mem("MemFree") + cache);
        let apps_mem: u64 = apps
            .iter()
            .filter(|a| a["system"] == false && a["guarded"] == false)
            .filter_map(|a| a["mem"].as_u64())
            .sum::<u64>()
            .min(used);
        let net = net_bytes();
        let disk = disk_bytes();
        let rate = |now: u64, then: u64| now.saturating_sub(then) as f64 / secs;
        let (down, up) = if self.last.at.is_some() {
            (rate(net.0, self.last.net.0), rate(net.1, self.last.net.1))
        } else {
            (0.0, 0.0)
        };
        let (read_b, write_b) = if self.last.at.is_some() {
            (
                rate(disk.0, self.last.disk.0),
                rate(disk.1, self.last.disk.1),
            )
        } else {
            (0.0, 0.0)
        };
        let (temp, fan) = heat();
        let bat = battery();
        let freq: Vec<f64> = (0..cores.len())
            .filter_map(|i| {
                read(&format!(
                    "/sys/devices/system/cpu/cpu{i}/cpufreq/scaling_cur_freq"
                ))
                .trim()
                .parse::<f64>()
                .ok()
            })
            .collect();
        self.machine.push_back([
            cpu,
            used as f64 / 1e9,
            down / 1e6,
            bat.map_or(0.0, |b| b.0),
            (read_b + write_b) / 1e6,
        ]);
        if self.machine.len() > HISTORY {
            self.machine.pop_front();
        }
        let column = |i: usize| self.machine.iter().map(|s| s[i]).collect::<Vec<_>>();
        let machine = json!({
            "cpu": cpu,
            "cores": core_use,
            "ghz": if freq.is_empty() { Value::Null } else { json!(freq.iter().sum::<f64>() / freq.len() as f64 / 1e6) },
            "load": read("/proc/loadavg").split_whitespace().take(3).collect::<Vec<_>>(),
            "memTotal": mem("MemTotal"),
            "memUsed": used,
            "memApps": apps_mem,
            "memCache": cache,
            "memFree": mem("MemFree"),
            "swapUsed": mem("SwapTotal").saturating_sub(mem("SwapFree")),
            "swapTotal": mem("SwapTotal"),
            "pressure": pressure("memory"),
            "down": down,
            "up": up,
            "read": read_b,
            "write": write_b,
            "disk": root_usage().map(|(u, s)| json!({ "used": u, "size": s })),
            "temp": temp,
            "fan": fan,
            "watts": bat.map(|b| b.0),
            "battery": bat.map(|b| json!({ "percent": b.1, "hours": b.2, "discharging": b.3 })),
            "history": { "cpu": column(0), "mem": column(1), "net": column(2), "power": column(3), "disk": column(4) },
        });
        self.last = Counters {
            procs: all.iter().map(|p| (p.pid, (p.start, p.ticks))).collect(),
            total,
            idle,
            cores,
            net,
            disk,
            at: Some(std::time::Instant::now()),
        };
        json!({ "machine": machine, "apps": apps })
    }
}

/// The sleep and idle inhibitors, for `> awake` and the rows' "awake" tag.
async fn inhibitors(bus: Option<zbus::Connection>) -> Vec<Value> {
    let Some(bus) = bus else {
        return Vec::new();
    };
    let Ok(proxy) = zbus::Proxy::new(
        &bus,
        "org.freedesktop.login1",
        "/org/freedesktop/login1",
        "org.freedesktop.login1.Manager",
    )
    .await
    else {
        return Vec::new();
    };
    let list: Vec<(String, String, String, String, u32, u32)> =
        proxy.call("ListInhibitors", &()).await.unwrap_or_default();
    list.into_iter()
        .filter(|i| i.3 == "block" && (i.0.contains("sleep") || i.0.contains("idle")))
        .map(|(what, who, why, _, _, pid)| json!({ "what": what, "who": who, "why": why, "pid": pid }))
        .collect()
}

fn signal(pids: &[u32], sig: i32) -> Result<(), String> {
    let mut failed = None;
    for &pid in pids {
        if unsafe { libc::kill(pid as i32, sig) } != 0 {
            failed = Some(std::io::Error::last_os_error());
        }
    }
    match failed {
        Some(e) if pids.len() == 1 => Err(e.to_string()),
        _ => Ok(()),
    }
}

fn alive(pids: &[u32]) -> bool {
    pids.iter()
        .any(|&p| unsafe { libc::kill(p as i32, 0) } == 0)
}

fn group_pids(req: &Value) -> Vec<u32> {
    req["pids"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|p| p.as_u64().map(|p| p as u32))
        .collect()
}

pub async fn handle(op: &str, req: &Value, state: &Shared, events: &Events) -> Option<Value> {
    Some(match op {
        "activity.list" => {
            let bus = state.lock().await.system.clone();
            let awake: HashSet<u32> = inhibitors(bus)
                .await
                .iter()
                .filter_map(|i| i["pid"].as_u64().map(|p| p as u32))
                .collect();
            let me = unsafe { libc::getuid() };
            let mut st = state.lock().await;
            let paused = st.activity.paused.clone();
            st.activity.sampler.sample(me, &awake, &paused)
        }
        "activity.awake" => {
            let bus = state.lock().await.system.clone();
            json!({ "items": inhibitors(bus).await })
        }
        "activity.end" | "activity.force" => {
            let pids = group_pids(req);
            let name = req["name"].as_str().unwrap_or("it").to_string();
            if req["guarded"] == true {
                return Some(
                    json!({ "error": "poco and niri can't be ended from inside: “> restart shell” instead" }),
                );
            }
            let force = op == "activity.force";
            if req["system"] == true {
                // Other users' processes, as a system service's: administrator access first.
                let mut argv = vec![
                    "pkexec".to_string(),
                    "kill".into(),
                    if force { "-KILL" } else { "-TERM" }.into(),
                ];
                argv.extend(pids.iter().map(|p| p.to_string()));
                return Some(
                    match tokio::process::Command::new(&argv[0])
                        .args(&argv[1..])
                        .status()
                        .await
                    {
                        Ok(s) if s.success() => json!({ "ok": true }),
                        Ok(_) => json!({ "error": "Not ended: administrator access was refused" }),
                        Err(e) => json!({ "error": format!("pkexec: {e}") }),
                    },
                );
            }
            // A paused group must run to hear the signal.
            let _ = signal(&pids, libc::SIGCONT);
            if let Err(e) = signal(&pids, if force { libc::SIGKILL } else { libc::SIGTERM }) {
                return Some(json!({ "error": e }));
            }
            if !force {
                let (state, events, req) = (state.clone(), events.clone(), req.clone());
                tokio::spawn(async move { offer_force(&state, &events, &name, req).await });
            }
            json!({ "ok": true })
        }
        "activity.pause" => {
            let pids = group_pids(req);
            let key = req["key"].as_str().unwrap_or_default().to_string();
            let mut st = state.lock().await;
            // ponytail: SIGSTOP per process, not the board's cgroup freeze; freeze the app's
            // scope once every app runs in one, so children forked meanwhile stop too.
            let resume = st.activity.paused.remove(&key);
            if !resume {
                st.activity.paused.insert(key);
            }
            match signal(&pids, if resume { libc::SIGCONT } else { libc::SIGSTOP }) {
                Ok(()) => json!({ "ok": true, "paused": !resume }),
                Err(e) => json!({ "error": e }),
            }
        }
        _ => return None,
    })
}

/// After End: if the app is still there when the grace runs out, a notification offers Force quit.
async fn offer_force(state: &Shared, events: &Events, name: &str, req: Value) {
    tokio::time::sleep(GRACE).await;
    if !alive(&group_pids(&req)) {
        return;
    }
    let n = Notification {
        app: "poco".into(),
        icon: "timer".into(),
        summary: format!("{name} didn't quit"),
        body: "It may be asking about unsaved work in its own window. Force quit ends it now, without asking.".into(),
        actions: vec![["activity.force".into(), "Force quit now".into()]],
        urgency: 1,
        time: now(),
        unread: true,
        ..Default::default()
    };
    let mut st = state.lock().await;
    let id = post(&mut st, events, n);
    st.activity_force.insert(id, req);
}

/// A notification's action: Force quit, End (from the memory warning), or Open Activity.
pub async fn action(key: &str, id: u32, state: &Shared, events: &Events) {
    if key == "activity.open" {
        let _ = events
            .send(json!({ "event": "ui", "surface": "palette", "mode": "activity" }).to_string());
        return;
    }
    let Some(req) = state.lock().await.activity_force.remove(&id) else {
        return;
    };
    let _ = handle(key, &req, state, events).await;
}

/// Busy past either BUSY level; once busy, until both are under their CALM level.
fn busy(was: bool, cpu: f64, memory: f64) -> bool {
    if was {
        cpu >= CPU_CALM || memory >= MEMORY_CALM
    } else {
        cpu >= CPU_BUSY || memory >= MEMORY_BUSY
    }
}

pub fn pressure_event(st: &State) -> Value {
    json!({ "event": "pressure", "busy": st.activity.busy })
}

/// Motion pauses while the machine is busy (see CPU_BUSY and MEMORY_BUSY).
pub async fn watch_pressure(state: Shared, events: Events) {
    let mut tick = tokio::time::interval(PRESSURE_TICK);
    loop {
        tick.tick().await;
        let (cpu, memory) = (pressure("cpu"), pressure("memory"));
        let mut st = state.lock().await;
        let now = busy(st.activity.busy, cpu, memory);
        if now == st.activity.busy {
            continue;
        }
        st.activity.busy = now;
        let _ = events.send(pressure_event(&st).to_string());
    }
}

/// The alerts, while nothing else asks: every 10 s, a sample of its own.
pub async fn watch(state: Shared, events: Events) {
    let mut sampler = Sampler::default();
    let me = unsafe { libc::getuid() };
    let mut tick = tokio::time::interval(ALERT_TICK);
    let mut hot: Option<String> = None;
    loop {
        tick.tick().await;
        let config = state.lock().await.config["activity"].clone();
        let limit = config["cpu"].as_f64().unwrap_or(80.0);
        let minutes = config["cpu_minutes"].as_u64().unwrap_or(2);
        let heat_limit = config["heat"].as_f64().unwrap_or(90.0);
        let ignore: Vec<String> = config["ignore"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|v| v.as_str().map(String::from))
            .collect();
        let snap = sampler.sample(me, &HashSet::new(), &HashSet::new());
        let t = now();
        let apps: Vec<Value> = snap["apps"].as_array().cloned().unwrap_or_default();
        let mut st = state.lock().await;

        // The busiest app past the limit for long enough gets the strip's chip.
        let busy: Vec<&Value> = apps
            .iter()
            .filter(|g| g["cpu"].as_f64().unwrap_or(0.0) >= limit)
            .filter(|g| {
                !ignore
                    .iter()
                    .any(|i| g["name"] == i.as_str() || g["comm"] == i.as_str())
            })
            .collect();
        let since = &mut st.activity.busy_since;
        since.retain(|k, _| busy.iter().any(|g| g["key"] == k.as_str()));
        for g in &busy {
            since
                .entry(g["key"].as_str().unwrap_or_default().into())
                .or_insert(t);
        }
        let started = |g: &Value| {
            since
                .get(g["key"].as_str().unwrap_or_default())
                .copied()
                .unwrap_or(t)
        };
        let culprit = busy.iter().find(|g| t - started(g) >= minutes * 60);
        let now_hot = culprit.map(|g| g["key"].as_str().unwrap_or_default().to_string());
        if now_hot.is_some() || now_hot != hot {
            let chip = culprit.map(|g| json!({ "key": g["key"], "name": g["name"], "cpu": g["cpu"], "minutes": (t - started(g)) / 60, "history": g["history"] }));
            let _ = events.send(json!({ "event": "activity", "hot": chip }).to_string());
            hot = now_hot;
        }

        // Memory pressure, once until it calms down.
        let pressure = snap["machine"]["pressure"].as_f64().unwrap_or(0.0);
        if pressure >= PRESSURE_WARN && !st.activity.pressure_warned {
            st.activity.pressure_warned = true;
            let top = apps
                .iter()
                .filter(|g| g["system"] == false && g["guarded"] == false)
                .max_by_key(|g| g["mem"].as_u64().unwrap_or(0));
            let mut n = Notification {
                app: "poco".into(),
                icon: "server".into(),
                summary: "Memory is almost full".into(),
                urgency: 2,
                time: t,
                unread: true,
                ..Default::default()
            };
            if let Some(g) = top {
                let gb = g["mem"].as_u64().unwrap_or(0) as f64 / 1e9;
                let name = g["name"].as_str().unwrap_or_default();
                n.body = format!(
                    "{name} is using {gb:.1} GB. Ending it frees most of that before the system starts closing things itself."
                );
                n.actions = vec![
                    ["activity.end".into(), format!("End {name}")],
                    ["activity.open".into(), "Open Activity".into()],
                ];
            }
            let id = post(&mut st, &events, n);
            if let Some(g) = top {
                st.activity_force
                    .insert(id, json!({ "pids": g["pids"], "name": g["name"] }));
            }
        } else if pressure < PRESSURE_WARN / 2.0 {
            st.activity.pressure_warned = false;
        }

        // Heat, once until it cools.
        let temp = snap["machine"]["temp"].as_f64().unwrap_or(0.0);
        if temp >= heat_limit && !st.activity.heat_warned {
            st.activity.heat_warned = true;
            let n = Notification {
                app: "poco".into(),
                icon: "bolt".into(),
                summary: format!("Running hot: {temp:.0} °C"),
                body: "The busiest apps are at the top of Activity.".into(),
                actions: vec![["activity.open".into(), "Open Activity".into()]],
                urgency: 1,
                time: t,
                unread: true,
                ..Default::default()
            };
            post(&mut st, &events, n);
        } else if temp < heat_limit - 10.0 {
            st.activity.heat_warned = false;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn motion_pauses_under_pressure_and_comes_back_once_both_calm() {
        assert!(!busy(false, 30.0, 4.0));
        assert!(busy(false, 45.0, 0.0));
        assert!(busy(false, 0.0, 6.0));
        assert!(busy(true, 25.0, 0.0));
        assert!(busy(true, 0.0, 2.0));
        assert!(!busy(true, 15.0, 0.5));
    }

    #[test]
    fn app_scopes_name_the_app() {
        assert_eq!(
            app_name(
                "/user.slice/user-1000.slice/user@1000.service/app.slice/app-niri-foot-4812.scope"
            )
            .as_deref(),
            Some("foot")
        );
        assert_eq!(
            app_name("/user.slice/app-gnome-firefox-2231.scope").as_deref(),
            Some("firefox")
        );
        assert_eq!(
            app_name("/app.slice/app-org.gnome.Nautilus@3c1f.service").as_deref(),
            Some("org.gnome.Nautilus")
        );
        assert_eq!(app_name("/user.slice/session-2.scope"), None);
    }

    #[test]
    fn a_name_with_spaces_and_parentheses_still_parses() {
        let (comm, f) = parse_stat(
            "42 (Web Content (x)) S 1 42 42 0 -1 4194560 0 0 0 0 7 3 0 0 20 0 9 0 1234 0 50",
        )
        .unwrap();
        assert_eq!(comm, "Web Content (x)");
        assert_eq!(f[1], 1);
        assert_eq!(f[11] + f[12], 10);
        assert_eq!(f[17], 9);
        assert_eq!(f[19], 1234);
    }

    #[test]
    fn wrapped_programs_go_by_their_own_name() {
        assert_eq!(clean("/nix/store/x/bin/.quickshell-wrapped"), "quickshell");
        assert_eq!(clean(".ghostty-wrappe"), "ghostty");
        assert_eq!(clean("foot"), "foot");
        assert_eq!(clean("wl-paste"), "wl-paste");
    }

    #[test]
    fn energy_is_a_label_from_the_share_of_the_machine() {
        assert_eq!(energy(21.0), "High");
        assert_eq!(energy(7.4), "Medium");
        assert_eq!(energy(2.6), "Low");
    }
}
