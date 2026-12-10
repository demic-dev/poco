//! The control center's writes (board HControl): NetworkManager, BlueZ, logind and
//! power-profiles-daemon over the system bus, PipeWire through wpctl.

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use tokio::process::Command;
use zbus::{
    Connection, Proxy,
    zvariant::{ObjectPath, OwnedFd, OwnedObjectPath, OwnedValue, Value},
};

const NM: &str = "org.freedesktop.NetworkManager";
const NM_PATH: &str = "/org/freedesktop/NetworkManager";
const NM_WIFI_DEVICE: u32 = 2;
/// How often `wifi.scan` looks for the results, and when it stops waiting: after 15 s.
const SCAN_POLL: std::time::Duration = std::time::Duration::from_millis(500);
const SCAN_POLLS: u32 = 30;
const DISCOVERY: std::time::Duration = std::time::Duration::from_secs(30);

fn err(e: impl std::fmt::Display) -> String {
    e.to_string()
}

async fn proxy(
    bus: &Connection,
    dest: &str,
    path: &str,
    iface: &str,
) -> Result<Proxy<'static>, String> {
    Proxy::new(bus, dest.to_owned(), path.to_owned(), iface.to_owned())
        .await
        .map_err(err)
}

pub async fn wifi_enable(bus: &Connection, on: bool) -> Result<(), String> {
    proxy(bus, NM, NM_PATH, NM)
        .await?
        .set_property("WirelessEnabled", on)
        .await
        .map_err(err)
}

async fn wifi_devices(bus: &Connection) -> Result<Vec<OwnedObjectPath>, String> {
    let nm = proxy(bus, NM, NM_PATH, NM).await?;
    let mut wifi = Vec::new();
    for path in nm
        .call::<_, _, Vec<OwnedObjectPath>>("GetDevices", &())
        .await
        .map_err(err)?
    {
        let device = proxy(
            bus,
            NM,
            path.as_str(),
            "org.freedesktop.NetworkManager.Device",
        )
        .await?;
        if device
            .get_property::<u32>("DeviceType")
            .await
            .map_err(err)?
            == NM_WIFI_DEVICE
        {
            wifi.push(path);
        }
    }
    Ok(wifi)
}

/// Scans and returns once NetworkManager has the results: its `LastScan` changes.
pub async fn wifi_scan(bus: &Connection) -> Result<(), String> {
    for path in wifi_devices(bus).await? {
        let wireless = proxy(
            bus,
            NM,
            path.as_str(),
            "org.freedesktop.NetworkManager.Device.Wireless",
        )
        .await?;
        let last = |w: Proxy<'static>| async move { w.get_property::<i64>("LastScan").await };
        let before = last(wireless.clone()).await.map_err(err)?;
        wireless
            .call::<_, _, ()>("RequestScan", &(HashMap::<&str, Value>::new(),))
            .await
            .map_err(err)?;
        for _ in 0..SCAN_POLLS {
            tokio::time::sleep(SCAN_POLL).await;
            if last(wireless.clone()).await.map_err(err)? != before {
                break;
            }
        }
    }
    Ok(())
}

type ConnectionSettings = HashMap<String, HashMap<String, OwnedValue>>;

/// Every saved Wi-Fi connection with its settings.
async fn wifi_connections(
    bus: &Connection,
) -> Result<Vec<(OwnedObjectPath, ConnectionSettings)>, String> {
    let settings = proxy(
        bus,
        NM,
        "/org/freedesktop/NetworkManager/Settings",
        "org.freedesktop.NetworkManager.Settings",
    )
    .await?;
    let mut found = Vec::new();
    for path in settings
        .call::<_, _, Vec<OwnedObjectPath>>("ListConnections", &())
        .await
        .map_err(err)?
    {
        let conn = proxy(
            bus,
            NM,
            path.as_str(),
            "org.freedesktop.NetworkManager.Settings.Connection",
        )
        .await?;
        let s: ConnectionSettings = conn.call("GetSettings", &()).await.map_err(err)?;
        if ssid_of(&s).is_some() {
            found.push((path, s));
        }
    }
    Ok(found)
}

fn ssid_of(s: &ConnectionSettings) -> Option<Vec<u8>> {
    s.get("802-11-wireless")
        .and_then(|w| w.get("ssid"))
        .and_then(|v| Vec::<u8>::try_from(v.try_clone().ok()?).ok())
}

/// The saved connections for `ssid`.
async fn saved(bus: &Connection, ssid: &str) -> Result<Vec<OwnedObjectPath>, String> {
    Ok(wifi_connections(bus)
        .await?
        .into_iter()
        .filter(|(_, s)| ssid_of(s).as_deref() == Some(ssid.as_bytes()))
        .map(|(path, _)| path)
        .collect())
}

/// The saved Wi-Fi networks as `{ssid, autojoin, uuid}`.
pub async fn wifi_saved(bus: &Connection) -> Result<Vec<serde_json::Value>, String> {
    let text = |s: &ConnectionSettings, key: &str| {
        s.get("connection")
            .and_then(|c| c.get(key))
            .and_then(|v| String::try_from(v.try_clone().ok()?).ok())
            .unwrap_or_default()
    };
    Ok(wifi_connections(bus)
        .await?
        .iter()
        .map(|(_, s)| {
            let autojoin = s
                .get("connection")
                .and_then(|c| c.get("autoconnect"))
                .and_then(|v| bool::try_from(v).ok())
                .unwrap_or(true);
            serde_json::json!({
                "ssid": String::from_utf8_lossy(&ssid_of(s).unwrap_or_default()),
                "autojoin": autojoin,
                "uuid": text(s, "uuid"),
            })
        })
        .collect())
}

/// nmcli's arguments to let NetworkManager join a saved connection by itself, or not. An
/// `Update` over D-Bus would need the secrets sent back too.
fn autojoin_args(uuid: &str, on: bool) -> Vec<String> {
    [
        "connection",
        "modify",
        uuid,
        "connection.autoconnect",
        if on { "yes" } else { "no" },
    ]
    .map(String::from)
    .to_vec()
}

pub async fn wifi_autojoin(bus: &Connection, ssid: &str, on: bool) -> Result<(), String> {
    let uuids: Vec<String> = wifi_saved(bus)
        .await?
        .iter()
        .filter(|n| n["ssid"] == ssid)
        .filter_map(|n| n["uuid"].as_str().map(String::from))
        .collect();
    if uuids.is_empty() {
        return Err(format!("{ssid} isn't saved"));
    }
    for uuid in uuids {
        let out = Command::new("nmcli")
            .args(autojoin_args(&uuid, on))
            .output()
            .await
            .map_err(|e| format!("nmcli: {e}"))?;
        if !out.status.success() {
            return Err(String::from_utf8_lossy(&out.stderr).trim().to_string());
        }
    }
    Ok(())
}

/// Joins `ssid`: its saved connection if there is one, else a new one with `psk`.
pub async fn wifi_connect(bus: &Connection, ssid: &str, psk: Option<&str>) -> Result<(), String> {
    let device = wifi_devices(bus)
        .await?
        .into_iter()
        .next()
        .ok_or("no Wi-Fi device")?;
    let nm = proxy(bus, NM, NM_PATH, NM).await?;
    let root = ObjectPath::try_from("/").map_err(err)?;
    // A new password replaces the saved one, which was wrong.
    if psk.is_some() {
        wifi_forget(bus, ssid).await?;
    }
    if let (Some(conn), None) = (saved(bus, ssid).await?.into_iter().next(), psk) {
        nm.call::<_, _, OwnedObjectPath>("ActivateConnection", &(conn, device, root))
            .await
            .map_err(err)?;
        return Ok(());
    }
    let wireless = proxy(
        bus,
        NM,
        device.as_str(),
        "org.freedesktop.NetworkManager.Device.Wireless",
    )
    .await?;
    let mut access_point = OwnedObjectPath::from(root.clone());
    for ap in wireless
        .get_property::<Vec<OwnedObjectPath>>("AccessPoints")
        .await
        .map_err(err)?
    {
        let p = proxy(
            bus,
            NM,
            ap.as_str(),
            "org.freedesktop.NetworkManager.AccessPoint",
        )
        .await?;
        if p.get_property::<Vec<u8>>("Ssid").await.map_err(err)? == ssid.as_bytes() {
            access_point = ap;
            break;
        }
    }
    // NetworkManager picks key-mgmt (wpa-psk or WPA3's sae) from the access point when it is
    // left out, as Quickshell's connectWithPsk does. Enterprise networks need nmcli.
    let mut settings: HashMap<&str, HashMap<&str, Value>> = HashMap::from([(
        "802-11-wireless",
        HashMap::from([("ssid", Value::from(ssid.as_bytes().to_vec()))]),
    )]);
    if let Some(psk) = psk {
        settings.insert(
            "802-11-wireless-security",
            HashMap::from([("psk", Value::from(psk))]),
        );
    }
    nm.call::<_, _, (OwnedObjectPath, OwnedObjectPath)>(
        "AddAndActivateConnection",
        &(settings, device, access_point),
    )
    .await
    .map_err(err)?;
    Ok(())
}

pub async fn wifi_forget(bus: &Connection, ssid: &str) -> Result<(), String> {
    for path in saved(bus, ssid).await? {
        let conn = proxy(
            bus,
            NM,
            path.as_str(),
            "org.freedesktop.NetworkManager.Settings.Connection",
        )
        .await?;
        conn.call::<_, _, ()>("Delete", &()).await.map_err(err)?;
    }
    Ok(())
}

pub async fn bt_power(bus: &Connection, adapter: &str, on: bool) -> Result<(), String> {
    proxy(bus, "org.bluez", adapter, "org.bluez.Adapter1")
        .await?
        .set_property("Powered", on)
        .await
        .map_err(err)
}

pub async fn bt_connect(bus: &Connection, device: &str, on: bool) -> Result<(), String> {
    let device = proxy(bus, "org.bluez", device, "org.bluez.Device1").await?;
    device
        .call::<_, _, ()>(if on { "Connect" } else { "Disconnect" }, &())
        .await
        .map_err(err)
}

/// Looks for devices nearby for `DISCOVERY`, then stops: BlueZ lists what it finds as it goes.
pub async fn bt_discover(bus: &Connection, adapter: &str) -> Result<(), String> {
    let adapter = proxy(bus, "org.bluez", adapter, "org.bluez.Adapter1").await?;
    match adapter.call::<_, _, ()>("StartDiscovery", &()).await {
        Ok(()) => {}
        // A search already running from pocod ends on its own.
        Err(e) if e.to_string().contains("InProgress") => return Ok(()),
        Err(e) => return Err(err(e)),
    }
    tokio::time::sleep(DISCOVERY).await;
    let _ = adapter.call::<_, _, ()>("StopDiscovery", &()).await;
    Ok(())
}

/// Pairs (the agent shows or confirms a code meanwhile), trusts so the device may reconnect
/// by itself, then connects.
pub async fn bt_pair(bus: &Connection, device: &str) -> Result<(), String> {
    let device = proxy(bus, "org.bluez", device, "org.bluez.Device1").await?;
    match device.call::<_, _, ()>("Pair", &()).await {
        Ok(()) => {}
        Err(e) if e.to_string().contains("AlreadyExists") => {}
        Err(e) => return Err(err(e)),
    }
    device.set_property("Trusted", true).await.map_err(err)?;
    device.call::<_, _, ()>("Connect", &()).await.map_err(err)
}

/// Removes the pairing from BlueZ, through the adapter the device hangs under.
pub async fn bt_forget(bus: &Connection, device: &str) -> Result<(), String> {
    let adapter = device
        .rsplit_once('/')
        .map(|(a, _)| a)
        .ok_or("bt.forget needs device")?;
    let path = zbus::zvariant::ObjectPath::try_from(device).map_err(|e| e.to_string())?;
    let adapter = proxy(bus, "org.bluez", adapter, "org.bluez.Adapter1").await?;
    adapter
        .call::<_, _, ()>("RemoveDevice", &(path,))
        .await
        .map_err(err)
}

/// Connected audio devices with a battery BlueZ knows: path, name and percent. BlueZ only
/// reports headset batteries with `General.Experimental = true` in its settings.
pub async fn headset_batteries(bus: &Connection) -> Result<Vec<(String, String, u8)>, String> {
    let objects: HashMap<OwnedObjectPath, HashMap<String, HashMap<String, OwnedValue>>> =
        proxy(bus, "org.bluez", "/", "org.freedesktop.DBus.ObjectManager")
            .await?
            .call("GetManagedObjects", &())
            .await
            .map_err(err)?;
    let mut found = Vec::new();
    for (path, ifaces) in objects {
        let (Some(device), Some(battery)) = (
            ifaces.get("org.bluez.Device1"),
            ifaces.get("org.bluez.Battery1"),
        ) else {
            continue;
        };
        let text = |k: &str| {
            device
                .get(k)
                .and_then(|v| String::try_from(v.try_clone().ok()?).ok())
                .unwrap_or_default()
        };
        let connected = device
            .get("Connected")
            .and_then(|v| bool::try_from(v).ok())
            .unwrap_or(false);
        let percent = battery.get("Percentage").and_then(|v| u8::try_from(v).ok());
        if let (true, true, Some(percent)) = (connected, text("Icon").starts_with("audio"), percent)
        {
            let name = Some(text("Alias"))
                .filter(|a| !a.is_empty())
                .unwrap_or_else(|| text("Name"));
            found.push((path.to_string(), name, percent));
        }
    }
    Ok(found)
}

pub async fn bt_discoverable(bus: &Connection, adapter: &str, on: bool) -> Result<(), String> {
    proxy(bus, "org.bluez", adapter, "org.bluez.Adapter1")
        .await?
        .set_property("Discoverable", on)
        .await
        .map_err(err)
}

/// The profile power-profiles-daemon runs now.
pub async fn active_profile(bus: &Connection) -> Result<String, String> {
    proxy(
        bus,
        "net.hadess.PowerProfiles",
        "/net/hadess/PowerProfiles",
        "net.hadess.PowerProfiles",
    )
    .await?
    .get_property("ActiveProfile")
    .await
    .map_err(err)
}

pub async fn power_profile(bus: &Connection, profile: &str) -> Result<(), String> {
    let ppd = proxy(
        bus,
        "net.hadess.PowerProfiles",
        "/net/hadess/PowerProfiles",
        "net.hadess.PowerProfiles",
    )
    .await?;
    ppd.set_property("ActiveProfile", profile)
        .await
        .map_err(err)
}

/// A logind inhibitor held as long as the returned fd lives: `idle:sleep`, plus
/// `handle-lid-switch` for Double espresso.
pub async fn inhibit(bus: &Connection, lid: bool) -> Result<OwnedFd, String> {
    let logind = proxy(
        bus,
        "org.freedesktop.login1",
        "/org/freedesktop/login1",
        "org.freedesktop.login1.Manager",
    )
    .await?;
    let what = if lid {
        "idle:sleep:handle-lid-switch"
    } else {
        "idle:sleep"
    };
    logind
        .call("Inhibit", &(what, "poco", "Espresso", "block"))
        .await
        .map_err(err)
}

/// The screen's backlight (`backlight`) or the keyboard's (`leds`).
pub fn backlight(subsystem: &str) -> Option<PathBuf> {
    let dir = Path::new("/sys/class").join(subsystem);
    let mut found: Vec<PathBuf> = std::fs::read_dir(dir)
        .ok()?
        .filter_map(|e| e.ok().map(|e| e.path()))
        .collect();
    found.sort();
    if subsystem == "leds" {
        found.retain(|p| p.to_string_lossy().contains("kbd_backlight"));
    }
    found.into_iter().next()
}

fn read_number(path: &Path) -> Option<u32> {
    std::fs::read_to_string(path).ok()?.trim().parse().ok()
}

/// The level in percent.
pub fn backlight_level(device: &Path) -> Option<u32> {
    let max = read_number(&device.join("max_brightness"))?.max(1);
    Some((read_number(&device.join("brightness"))? * 100 + max / 2) / max)
}

/// Sets the level in percent through logind, which lets the session user write it.
pub async fn set_backlight(
    bus: &Connection,
    subsystem: &str,
    device: &Path,
    percent: u32,
) -> Result<u32, String> {
    let max = read_number(&device.join("max_brightness")).ok_or("no max_brightness")?;
    let percent = percent.min(100);
    let name = device
        .file_name()
        .and_then(|n| n.to_str())
        .ok_or("bad device name")?;
    let session = proxy(
        bus,
        "org.freedesktop.login1",
        "/org/freedesktop/login1/session/auto",
        "org.freedesktop.login1.Session",
    )
    .await?;
    session
        .call::<_, _, ()>("SetBrightness", &(subsystem, name, max * percent / 100))
        .await
        .map_err(err)?;
    Ok(percent)
}

/// Runs wpctl and returns what it prints.
pub async fn wpctl(args: &[&str]) -> Result<String, String> {
    let out = Command::new("wpctl")
        .args(args)
        .output()
        .await
        .map_err(|e| format!("wpctl: {e}"))?;
    if out.status.success() {
        Ok(String::from_utf8_lossy(&out.stdout).into_owned())
    } else {
        Err(format!(
            "wpctl: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        ))
    }
}

/// The level in percent and the mute from `wpctl get-volume`, which prints
/// `Volume: 0.45`, with ` [MUTED]` after it while muted.
pub fn volume_level(text: &str) -> Option<(u32, bool)> {
    let rest = text.trim().strip_prefix("Volume: ")?;
    let mut words = rest.split_whitespace();
    let volume: f64 = words.next()?.parse().ok()?;
    Some((
        (volume * 100.0).round() as u32,
        words.next() == Some("[MUTED]"),
    ))
}

/// Charge in percent and whether the charger is in, from /sys/class/power_supply.
pub fn power() -> (Option<u32>, bool) {
    let Ok(entries) = std::fs::read_dir("/sys/class/power_supply") else {
        return (None, true);
    };
    let (mut charge, mut plugged) = (None, false);
    for entry in entries.flatten() {
        let path = entry.path();
        match std::fs::read_to_string(path.join("type"))
            .unwrap_or_default()
            .trim()
        {
            "Battery" => charge = read_number(&path.join("capacity")),
            "Mains" | "USB" => plugged |= read_number(&path.join("online")) == Some(1),
            _ => {}
        }
    }
    (charge, plugged || charge.is_none())
}

/// Whether pocod serves a niri session. The headless checks share this laptop's battery,
/// backlight and logind, and must never change them, so writers to the system wait for this.
pub fn in_session() -> bool {
    std::env::var_os("NIRI_SOCKET").is_some()
}

/// The first battery under `root` (`/sys/class/power_supply`) that has a charge limit.
pub fn charge_limit_file(root: &Path) -> Option<PathBuf> {
    let mut batteries: Vec<PathBuf> = std::fs::read_dir(root)
        .ok()?
        .flatten()
        .map(|e| e.path())
        .filter(|p| std::fs::read_to_string(p.join("type")).is_ok_and(|t| t.trim() == "Battery"))
        .collect();
    batteries.sort();
    batteries
        .into_iter()
        .map(|p| p.join("charge_control_end_threshold"))
        .find(|f| f.exists())
}

/// The programs holding a camera open, by name. Browsers mostly open it over V4L2, never
/// through PipeWire; for the apps that do use PipeWire it is pipewire holding it, and the
/// shell names those from PipeWire's links. A camera is a /dev/video* device that udev marks
/// `:capture:`, which leaves out decoders such as Apple's avd.
pub fn camera_users() -> Vec<String> {
    let cameras: Vec<PathBuf> = std::fs::read_dir("/sys/class/video4linux")
        .into_iter()
        .flatten()
        .flatten()
        .filter(|e| {
            let dev = std::fs::read_to_string(e.path().join("dev")).unwrap_or_default();
            std::fs::read_to_string(format!("/run/udev/data/c{}", dev.trim()))
                .is_ok_and(|data| data.contains("ID_V4L_CAPABILITIES=:capture:"))
        })
        .map(|e| Path::new("/dev").join(e.file_name()))
        .collect();
    let mut names = Vec::new();
    if cameras.is_empty() {
        return names;
    }
    for process in std::fs::read_dir("/proc").into_iter().flatten().flatten() {
        let Ok(fds) = std::fs::read_dir(process.path().join("fd")) else {
            continue;
        };
        let holds = fds
            .flatten()
            .any(|fd| std::fs::read_link(fd.path()).is_ok_and(|to| cameras.contains(&to)));
        if !holds {
            continue;
        }
        let cmdline = std::fs::read(process.path().join("cmdline")).unwrap_or_default();
        let name = program_name(&cmdline);
        if !name.is_empty()
            && !["pipewire", "wireplumber"].contains(&name.as_str())
            && !names.contains(&name)
        {
            names.push(name);
        }
    }
    names.sort();
    names
}

/// A program's name from its /proc cmdline: its first argument's file name, unwrapped.
fn program_name(cmdline: &[u8]) -> String {
    let argv0 = String::from_utf8_lossy(cmdline.split(|&b| b == 0).next().unwrap_or_default());
    // Nix wraps programs as .<name>-wrapped.
    argv0
        .rsplit('/')
        .next()
        .unwrap_or_default()
        .trim_start_matches('.')
        .trim_end_matches("-wrapped")
        .to_string()
}

/// The hottest thermal zone, in °C.
pub fn hottest() -> Option<u32> {
    std::fs::read_dir("/sys/class/thermal")
        .ok()?
        .flatten()
        .filter(|e| e.file_name().to_string_lossy().starts_with("thermal_zone"))
        .filter_map(|e| read_number(&e.path().join("temp")))
        .max()
        .map(|milli| milli / 1000)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_charge_limit_file_is_the_batterys_not_the_chargers() {
        let root = std::env::temp_dir().join(format!("poco-supply-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        for (name, kind, limit) in [
            ("ADP1", "Mains", true),
            ("BAT0", "Battery", true),
            ("BAT1", "Battery", false),
        ] {
            let dir = root.join(name);
            std::fs::create_dir_all(&dir).unwrap();
            std::fs::write(dir.join("type"), format!("{kind}\n")).unwrap();
            if limit {
                std::fs::write(dir.join("charge_control_end_threshold"), "100\n").unwrap();
            }
        }
        let found = charge_limit_file(&root);
        assert_eq!(found, Some(root.join("BAT0/charge_control_end_threshold")));
        std::fs::remove_file(root.join("BAT0/charge_control_end_threshold")).unwrap();
        assert_eq!(charge_limit_file(&root), None);
        std::fs::remove_dir_all(&root).unwrap();
    }

    #[test]
    fn a_wpctl_volume_line_reads_as_a_level_and_a_mute() {
        assert_eq!(volume_level("Volume: 0.45\n"), Some((45, false)));
        assert_eq!(volume_level("Volume: 0.29 [MUTED]\n"), Some((29, true)));
        assert_eq!(volume_level("Volume: 1.00"), Some((100, false)));
        assert_eq!(volume_level("Could not connect to PipeWire"), None);
    }

    #[test]
    fn autojoin_runs_nmcli_modify_on_the_connection_s_uuid() {
        assert_eq!(
            autojoin_args("1234", false),
            [
                "connection",
                "modify",
                "1234",
                "connection.autoconnect",
                "no"
            ]
        );
        assert_eq!(autojoin_args("1234", true)[4], "yes");
    }

    #[test]
    fn a_program_is_named_by_its_first_argument_without_the_nix_wrapper() {
        assert_eq!(
            program_name(b"/nix/store/abc-firefox/bin/.firefox-wrapped\0--new-window\0"),
            "firefox"
        );
        assert_eq!(program_name(b"chromium\0--type=utility\0"), "chromium");
        assert_eq!(program_name(b""), "");
    }

    #[test]
    fn backlight_level_is_a_rounded_percentage_of_the_maximum() {
        let dir = std::env::temp_dir().join(format!("poco-backlight-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("max_brightness"), "487\n").unwrap();
        std::fs::write(dir.join("brightness"), "242\n").unwrap();
        assert_eq!(backlight_level(&dir), Some(50));
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
