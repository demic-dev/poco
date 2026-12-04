//! A Bluetooth headset's sound (board HHeadphones): its A2DP codec, picked among the card's
//! profiles in PipeWire, and which microphone calls use. The AirPods extras come from Tether,
//! in phone.rs.

use serde_json::{Value, json};
use tokio::process::Command;

/// WirePlumber's switch to the headset profile when an app opens the headset's microphone.
/// Off keeps music in A2DP quality and calls use the computer's microphone.
const AUTOSWITCH: &str = "bluetooth.autoswitch-to-headset-profile";

pub async fn handle(op: &str, req: &Value) -> Option<Value> {
    let address = req["address"].as_str().unwrap_or_default();
    let result = match op {
        "headphones.profiles" => match dump().await {
            Ok(objects) => {
                let mic = mic_is_headset().await;
                return Some(match device(&objects, address) {
                    Some(d) => {
                        json!({ "id": d["id"], "current": current(d), "profiles": qualities(d), "mic": if mic { "headset" } else { "computer" } })
                    }
                    None => {
                        json!({ "profiles": [], "mic": if mic { "headset" } else { "computer" } })
                    }
                });
            }
            Err(e) => Err(e),
        },
        "headphones.profile" => match dump().await {
            Ok(objects) => match (device(&objects, address), req["index"].as_u64()) {
                (Some(d), Some(index)) => {
                    let id = d["id"].to_string();
                    wpctl(&["set-profile", &id, &index.to_string()]).await
                }
                _ => Err(format!("no PipeWire card for {address}")),
            },
            Err(e) => Err(e),
        },
        "headphones.mic" => {
            let headset = req["mic"] == "headset";
            wpctl(&["settings", "--save", AUTOSWITCH, &headset.to_string()]).await
        }
        _ => return None,
    };
    Some(match result {
        Ok(()) => json!({ "ok": true }),
        Err(e) => json!({ "error": e }),
    })
}

async fn dump() -> Result<Vec<Value>, String> {
    let out = Command::new("pw-dump")
        .output()
        .await
        .map_err(|e| format!("pw-dump: {e}"))?;
    serde_json::from_slice(&out.stdout).map_err(|e| format!("pw-dump: {e}"))
}

async fn wpctl(args: &[&str]) -> Result<(), String> {
    let out = Command::new("wpctl")
        .args(args)
        .output()
        .await
        .map_err(|e| format!("wpctl: {e}"))?;
    if out.status.success() {
        Ok(())
    } else {
        Err(format!(
            "wpctl: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        ))
    }
}

/// Whether calls take the headset's own microphone. WirePlumber's default is yes.
async fn mic_is_headset() -> bool {
    let out = Command::new("wpctl")
        .args(["settings", AUTOSWITCH])
        .output()
        .await;
    !out.is_ok_and(|o| String::from_utf8_lossy(&o.stdout).contains("false"))
}

/// The PipeWire card of the Bluetooth device at `address`.
fn device<'a>(objects: &'a [Value], address: &str) -> Option<&'a Value> {
    objects.iter().find(|o| {
        o["type"] == "PipeWire:Interface:Device"
            && o["info"]["props"]["api.bluez5.address"]
                .as_str()
                .is_some_and(|a| a.eq_ignore_ascii_case(address))
    })
}

fn current(d: &Value) -> Value {
    d["info"]["params"]["Profile"][0]["index"].clone()
}

/// The card's A2DP profiles, one per codec: "Automatic" for PipeWire's own pick, else the
/// codec its description names, as in "High Fidelity Playback (A2DP Sink, codec AAC)".
fn qualities(d: &Value) -> Vec<Value> {
    d["info"]["params"]["EnumProfile"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|p| {
            p["name"]
                .as_str()
                .is_some_and(|n| n.starts_with("a2dp-sink"))
                && p["available"] != "no"
        })
        .map(|p| {
            let description = p["description"].as_str().unwrap_or_default();
            let label = description
                .split_once("codec ")
                .map_or("Automatic", |(_, codec)| codec.trim_end_matches(')'));
            json!({ "index": p["index"], "label": label })
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sound_quality_lists_a_headsets_a2dp_codecs() {
        let objects = vec![json!({
            "id": 77,
            "type": "PipeWire:Interface:Device",
            "info": {
                "props": { "api.bluez5.address": "AC:80:0A:11:22:33" },
                "params": {
                    "Profile": [{ "index": 2 }],
                    "EnumProfile": [
                        { "index": 0, "name": "off", "description": "Off" },
                        { "index": 1, "name": "a2dp-sink", "description": "High Fidelity Playback (A2DP Sink)" },
                        { "index": 2, "name": "a2dp-sink-aac", "description": "High Fidelity Playback (A2DP Sink, codec AAC)" },
                        { "index": 3, "name": "a2dp-sink-ldac", "description": "High Fidelity Playback (A2DP Sink, codec LDAC)", "available": "no" },
                        { "index": 4, "name": "headset-head-unit", "description": "Headset Head Unit (HSP/HFP)" }
                    ]
                }
            }
        })];
        let d = device(&objects, "ac:80:0a:11:22:33").unwrap();
        assert_eq!(current(d), 2);
        assert_eq!(
            qualities(d),
            [
                json!({ "index": 1, "label": "Automatic" }),
                json!({ "index": 2, "label": "AAC" })
            ]
        );
        assert!(device(&objects, "00:00:00:00:00:00").is_none());
    }
}
