//! Settings › Displays: niri's outputs, a resolution or scale tried for 15 s before it is kept,
//! and the `output` blocks of config.kdl that keep it (the text edits are
//! `pocod::niri_config`). Every op needs niri's socket.

use crate::{Events, Shared, niri, niri_config};
use pocod::niri_config::{OutputField, mode_arg};
use serde_json::{Value, json};
use std::time::Duration;
use tokio::process::Command;

const CONFIRM_S: u64 = 15;

#[derive(Clone, Copy, PartialEq, Debug)]
struct Mode {
    w: u32,
    h: u32,
    mhz: u32,
}

#[derive(Clone, Copy, PartialEq, Debug)]
struct Setup {
    mode: Mode,
    scale: f64,
}

/// A mode or scale niri runs now but config.kdl doesn't have yet.
pub struct Pending {
    output: String,
    old: Setup,
    new: Setup,
    until: u64,
    serial: u64,
}

#[derive(Default)]
pub struct Displays {
    pending: Option<Pending>,
    serial: u64,
}

fn mode_json(m: Mode) -> Value {
    json!({ "w": m.w, "h": m.h, "mhz": m.mhz })
}

fn setup_json(s: Setup) -> Value {
    json!({ "mode": mode_json(s.mode), "scale": s.scale })
}

fn mode_of(v: &Value) -> Option<Mode> {
    let field = |k: &str| v[k].as_u64().and_then(|n| u32::try_from(n).ok());
    Some(Mode {
        w: field("w")?,
        h: field("h")?,
        mhz: field("mhz")?,
    })
}

fn pending_json(p: Option<&Pending>) -> Value {
    p.map_or(Value::Null, |p| {
        json!({ "output": p.output, "old": setup_json(p.old), "new": setup_json(p.new), "until": p.until })
    })
}

pub fn event(st: &crate::State) -> Value {
    json!({ "event": "displays", "pending": pending_json(st.displays.pending.as_ref()) })
}

/// Built-in displays have no make worth showing; the others are named as their makers do.
fn label(name: &str, output: &Value) -> String {
    if name.starts_with("eDP") {
        return "Built-in".into();
    }
    let make = output["make"].as_str().unwrap_or_default();
    let model = output["model"].as_str().unwrap_or_default();
    let label = format!("{make} {model}").trim().to_string();
    if label.is_empty() { name.into() } else { label }
}

/// niri's `Outputs` reply as the page reads it, left to right. An output that is off has no
/// logical size and isn't listed.
fn outputs(reply: &Value) -> Vec<Value> {
    let mut list: Vec<Value> = reply["Ok"]["Outputs"]
        .as_object()
        .into_iter()
        .flatten()
        .filter_map(|(name, o)| {
            let logical = o["logical"].as_object()?;
            let modes: Vec<Value> = o["modes"]
                .as_array()
                .into_iter()
                .flatten()
                .map(|m| json!({ "w": m["width"], "h": m["height"], "mhz": m["refresh_rate"], "preferred": m["is_preferred"] }))
                .collect();
            Some(json!({
                "name": name,
                "label": label(name, o),
                "modes": modes,
                "current": o["current_mode"],
                "vrr": { "supported": o["vrr_supported"], "on": o["vrr_enabled"] },
                "x": logical["x"],
                "y": logical["y"],
                "lw": logical["width"],
                "lh": logical["height"],
                "scale": logical["scale"],
            }))
        })
        .collect();
    list.sort_by(|a, b| {
        (a["x"].as_i64(), a["name"].as_str()).cmp(&(b["x"].as_i64(), b["name"].as_str()))
    });
    list
}

/// The mode and scale an output runs now.
fn live(list: &[Value], name: &str) -> Option<Setup> {
    let o = list.iter().find(|o| o["name"] == name)?;
    let mode = mode_of(&o["modes"][o["current"].as_u64()? as usize])?;
    Some(Setup {
        mode,
        scale: o["scale"].as_f64()?,
    })
}

/// The `niri msg output` calls that turn `from` into `to`.
fn msg_args(output: &str, from: &Setup, to: &Setup) -> Vec<Vec<String>> {
    let call = |what: &str, value: String| {
        ["msg", "output", output, what, &value]
            .map(String::from)
            .to_vec()
    };
    let mut calls = Vec::new();
    if from.mode != to.mode {
        calls.push(call("mode", mode_arg(to.mode.w, to.mode.h, to.mode.mhz)));
    }
    if from.scale != to.scale {
        calls.push(call("scale", to.scale.to_string()));
    }
    calls
}

/// The config.kdl fields that turn `from` into `to`.
fn fields(from: &Setup, to: &Setup) -> Vec<OutputField> {
    let mut fields = Vec::new();
    if from.mode != to.mode {
        fields.push(OutputField::Mode(to.mode.w, to.mode.h, to.mode.mhz));
    }
    if from.scale != to.scale {
        fields.push(OutputField::Scale(to.scale));
    }
    fields
}

/// A second try restarts the countdown and still goes back to what the first one left.
fn tried(
    prev: Option<&Pending>,
    output: &str,
    live: Setup,
    new: Setup,
    until: u64,
    serial: u64,
) -> Result<Pending, String> {
    if prev.is_some_and(|p| p.output != output) {
        return Err("Answer “Keep these settings?” first".into());
    }
    Ok(Pending {
        output: output.into(),
        old: prev.map_or(live, |p| p.old),
        new,
        until,
        serial,
    })
}

async fn run(args: &[String]) -> Result<(), String> {
    let out = Command::new("niri")
        .args(args)
        .output()
        .await
        .map_err(|e| format!("niri: {e}"))?;
    if out.status.success() {
        return Ok(());
    }
    Err(format!(
        "niri says: {}",
        niri_config::complaint(&String::from_utf8_lossy(&out.stderr))
    ))
}

async fn run_all(calls: Vec<Vec<String>>) -> Result<(), String> {
    for args in calls {
        run(&args).await?;
    }
    Ok(())
}

async fn list() -> Value {
    match niri::ask("Outputs").await {
        Err(e) => json!({ "error": e }),
        Ok(reply) => json!({ "outputs": outputs(&reply) }),
    }
}

async fn try_change(req: &Value, state: &Shared, events: &Events) -> Value {
    let Some(name) = req["output"].as_str() else {
        return json!({ "error": "displays.try needs an output" });
    };
    let list = match niri::ask("Outputs").await {
        Ok(reply) => outputs(&reply),
        Err(e) => return json!({ "error": e }),
    };
    let Some(now) = live(&list, name) else {
        return json!({ "error": format!("{name} isn't connected") });
    };
    let new = Setup {
        mode: mode_of(&req["mode"]).unwrap_or(now.mode),
        scale: req["scale"].as_f64().unwrap_or(now.scale),
    };
    let pending = {
        let mut st = state.lock().await;
        st.displays.serial += 1;
        let until = crate::now() + CONFIRM_S;
        match tried(
            st.displays.pending.as_ref(),
            name,
            now,
            new,
            until,
            st.displays.serial,
        ) {
            Ok(p) => p,
            Err(e) => return json!({ "error": e }),
        }
    };
    if let Err(e) = run_all(msg_args(name, &now, &new)).await {
        return json!({ "error": e });
    }
    let serial = pending.serial;
    let _ = events
        .send(json!({ "event": "displays", "pending": pending_json(Some(&pending)) }).to_string());
    state.lock().await.displays.pending = Some(pending);
    let (state, events) = (state.clone(), events.clone());
    tokio::spawn(async move {
        tokio::time::sleep(Duration::from_secs(CONFIRM_S)).await;
        revert(&state, &events, Some(serial)).await;
    });
    json!({ "ok": true })
}

/// Puts the output back, now (`serial` None) or only if that try is still the pending one.
async fn revert(state: &Shared, events: &Events, serial: Option<u64>) -> Value {
    let pending = {
        let mut st = state.lock().await;
        match &st.displays.pending {
            Some(p) if serial.is_none_or(|s| s == p.serial) => st.displays.pending.take(),
            _ => None,
        }
    };
    let Some(p) = pending else {
        return json!({ "ok": true });
    };
    let done = run_all(msg_args(&p.output, &p.new, &p.old)).await;
    let _ = events.send(json!({ "event": "displays", "pending": null }).to_string());
    match done {
        Ok(()) => json!({ "ok": true }),
        Err(e) => json!({ "error": e }),
    }
}

async fn keep(state: &Shared, events: &Events) -> Value {
    let (output, wrote) = {
        let st = state.lock().await;
        let Some(p) = &st.displays.pending else {
            return json!({ "error": "Nothing to keep" });
        };
        (p.output.clone(), fields(&p.old, &p.new))
    };
    let reply = niri_config::output(&output, &wrote, events).await;
    if reply.get("error").is_none() {
        state.lock().await.displays.pending = None;
        let _ = events.send(json!({ "event": "displays", "pending": null }).to_string());
    }
    reply
}

/// What Settings changes without asking: vrr, position and main display (and mode and scale when
/// they are put back by undo).
async fn set(req: &Value, events: &Events) -> Value {
    let Some(name) = req["output"].as_str() else {
        return json!({ "error": "displays.set needs an output" });
    };
    let mut wrote = Vec::new();
    if let Some(m) = mode_of(&req["mode"]) {
        wrote.push(OutputField::Mode(m.w, m.h, m.mhz));
    }
    if let Some(s) = req["scale"].as_f64() {
        wrote.push(OutputField::Scale(s));
    }
    if let Some(on) = req["vrr"].as_bool() {
        wrote.push(OutputField::Vrr(on));
    }
    if let (Some(x), Some(y)) = (req["position"]["x"].as_i64(), req["position"]["y"].as_i64()) {
        wrote.push(OutputField::Position(x, y));
    }
    if let Some(on) = req["main"].as_bool() {
        wrote.push(OutputField::Main(on));
    }
    if wrote.is_empty() {
        return json!({ "error": "displays.set needs something to set" });
    }
    niri_config::output(name, &wrote, events).await
}

/// The requests that put back what `displays.keep` or `displays.set` is about to write.
pub fn undo(req: &Value, st: &crate::State) -> Option<Vec<Value>> {
    if req["op"] == "displays.keep" {
        let p = st.displays.pending.as_ref()?;
        let (mode, scale) = (mode_json(p.old.mode), p.old.scale);
        return Some(vec![
            json!({ "op": "displays.set", "output": p.output, "mode": mode, "scale": scale }),
        ]);
    }
    let name = req["output"].as_str()?;
    let conf = niri_config::outputs();
    let here = conf.iter().find(|o| o.name == name);
    let mut back = json!({ "op": "displays.set", "output": name });
    if req["vrr"].is_boolean() {
        back["vrr"] = here.is_some_and(|o| o.vrr).into();
    } else if req["position"].is_object() {
        let (x, y) = here?.position?;
        back["position"] = json!({ "x": x, "y": y });
    } else if req["main"].is_boolean() {
        match conf.iter().find(|o| o.focus) {
            Some(main) => {
                back["output"] = main.name.clone().into();
                back["main"] = true.into();
            }
            None => back["main"] = false.into(),
        }
    } else {
        return None;
    }
    Some(vec![back])
}

/// What running `displays.keep` again writes: the pending values, as `displays.set`.
pub fn redo(st: &crate::State) -> Option<Value> {
    let p = st.displays.pending.as_ref()?;
    Some(
        json!({ "op": "displays.set", "output": p.output, "mode": mode_json(p.new.mode), "scale": p.new.scale }),
    )
}

pub async fn handle(op: &str, req: &Value, state: &Shared, events: &Events) -> Option<Value> {
    if !op.starts_with("displays.") {
        return None;
    }
    if std::env::var_os("NIRI_SOCKET").is_none() {
        return Some(json!({ "error": "niri isn't running" }));
    }
    Some(match op {
        "displays.list" => list().await,
        "displays.try" => try_change(req, state, events).await,
        "displays.keep" => keep(state, events).await,
        "displays.revert" => revert(state, events, None).await,
        "displays.set" => set(req, events).await,
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const REPLY: &str = r#"{"Ok":{"Outputs":{
        "eDP-1":{"name":"eDP-1","make":"Apple Computer Inc","model":"Color LCD","serial":null,
            "physical_size":[301,188],
            "modes":[{"width":2560,"height":1600,"refresh_rate":60000,"is_preferred":true},
                     {"width":1920,"height":1200,"refresh_rate":60000,"is_preferred":false}],
            "current_mode":0,"vrr_supported":false,"vrr_enabled":false,
            "logical":{"x":2560,"y":0,"width":2048,"height":1280,"scale":1.25,"transform":"Normal"}},
        "DP-1":{"name":"DP-1","make":"Dell Inc.","model":"U2723QE","serial":"X",
            "physical_size":[600,340],
            "modes":[{"width":3840,"height":2160,"refresh_rate":59940,"is_preferred":true}],
            "current_mode":0,"vrr_supported":true,"vrr_enabled":true,
            "logical":{"x":0,"y":0,"width":2560,"height":1440,"scale":1.5,"transform":"Normal"}},
        "HDMI-A-1":{"name":"HDMI-A-1","make":"","model":"","serial":null,"physical_size":null,
            "modes":[],"current_mode":null,"vrr_supported":false,"vrr_enabled":false,"logical":null}
    }}}"#;

    fn reply() -> Value {
        serde_json::from_str(REPLY).unwrap()
    }

    fn setup(w: u32, h: u32, mhz: u32, scale: f64) -> Setup {
        Setup {
            mode: Mode { w, h, mhz },
            scale,
        }
    }

    #[test]
    fn outputs_reply_normalizes() {
        let list = outputs(&reply());
        let names: Vec<_> = list.iter().map(|o| o["name"].as_str().unwrap()).collect();
        assert_eq!(names, ["DP-1", "eDP-1"]);
        assert_eq!(list[0]["label"], "Dell Inc. U2723QE");
        assert_eq!(list[1]["label"], "Built-in");
        assert_eq!(list[0]["vrr"], json!({ "supported": true, "on": true }));
        assert_eq!(
            list[1]["modes"][0],
            json!({ "w": 2560, "h": 1600, "mhz": 60000, "preferred": true })
        );
        assert_eq!(list[1]["lw"], 2048);
        assert_eq!(list[1]["scale"], 1.25);
        assert_eq!(live(&list, "eDP-1"), Some(setup(2560, 1600, 60_000, 1.25)));
        assert_eq!(live(&list, "HDMI-A-1"), None);
    }

    #[test]
    fn msg_args_match_niri_cli() {
        let from = setup(2560, 1600, 60_000, 1.25);
        let to = setup(1920, 1200, 59_940, 2.0);
        assert_eq!(
            msg_args("eDP-1", &from, &to),
            [
                ["msg", "output", "eDP-1", "mode", "1920x1200@59.940"],
                ["msg", "output", "eDP-1", "scale", "2"]
            ]
        );
        assert_eq!(
            msg_args("eDP-1", &from, &setup(2560, 1600, 60_000, 1.5)),
            [["msg", "output", "eDP-1", "scale", "1.5"]]
        );
        assert!(msg_args("eDP-1", &from, &from).is_empty());
    }

    #[test]
    fn only_what_changed_is_written_to_the_config() {
        let from = setup(2560, 1600, 60_000, 1.25);
        let fields = fields(&from, &setup(2560, 1600, 60_000, 2.0));
        assert!(matches!(fields[..], [OutputField::Scale(s)] if s == 2.0));
    }

    #[test]
    fn a_second_try_goes_back_to_what_the_first_found() {
        let first = tried(
            None,
            "eDP-1",
            setup(2560, 1600, 60_000, 1.25),
            setup(1920, 1200, 60_000, 1.25),
            100,
            1,
        )
        .unwrap();
        let second = tried(
            Some(&first),
            "eDP-1",
            first.new,
            setup(1920, 1200, 60_000, 2.0),
            120,
            2,
        )
        .unwrap();
        assert_eq!(second.old, setup(2560, 1600, 60_000, 1.25));
        assert_eq!(second.until, 120);
        assert!(tried(Some(&first), "DP-1", first.new, first.new, 120, 3).is_err());
    }

    #[test]
    fn a_pending_change_says_who_and_until_when() {
        let p = tried(
            None,
            "eDP-1",
            setup(2560, 1600, 60_000, 1.25),
            setup(2560, 1600, 60_000, 2.0),
            115,
            1,
        )
        .unwrap();
        let v = pending_json(Some(&p));
        assert_eq!(v["output"], "eDP-1");
        assert_eq!(v["old"]["scale"], 1.25);
        assert_eq!(
            v["new"]["mode"],
            json!({ "w": 2560, "h": 1600, "mhz": 60000 })
        );
        assert_eq!(v["until"], 115);
        assert!(pending_json(None).is_null());
    }
}
