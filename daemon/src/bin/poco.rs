//! poco <op> [key=value ...]: sends one request to pocod. Silent on success,
//! prints a reply only when it carries data. A value is JSON if it parses, else a string.
//! `poco provider check|try|brief` works on provider files (board HProviders).

use pocod::socket_path;
use serde_json::{Value, json};
use std::{
    io::{BufRead, BufReader, Write},
    os::unix::net::UnixStream,
    process::exit,
};

fn fail(msg: impl std::fmt::Display) -> ! {
    eprintln!("poco: {msg}");
    exit(1);
}

fn main() {
    let mut args = std::env::args().skip(1);
    let Some(op) = args.next() else {
        eprintln!("usage: poco <op> [key=value ...]");
        exit(2);
    };
    if op == "provider" {
        return send(provider(args.collect()));
    }
    let mut req = json!({ "id": 1, "op": op });
    for arg in args {
        let Some((k, v)) = arg.split_once('=') else {
            eprintln!("poco: expected key=value, got {arg:?}");
            exit(2);
        };
        req[k] = serde_json::from_str(v).unwrap_or_else(|_| Value::String(v.into()));
    }
    send(req);
}

/// `provider check FILE`, `provider try FILE QUERY` and `provider brief` as requests.
fn provider(args: Vec<String>) -> Value {
    let abs = |f: &str| {
        std::path::absolute(f)
            .unwrap_or_else(|e| fail(format!("{f}: {e}")))
            .to_string_lossy()
            .into_owned()
    };
    match args
        .iter()
        .map(String::as_str)
        .collect::<Vec<_>>()
        .as_slice()
    {
        ["brief"] => {
            print!("{}", pocod::providers::BRIEF);
            exit(0);
        }
        ["check", file] => json!({ "id": 1, "op": "providers.check", "path": abs(file) }),
        ["try", file, query] => {
            json!({ "id": 1, "op": "providers.try", "path": abs(file), "query": query })
        }
        _ => {
            eprintln!("usage: poco provider check FILE | try FILE QUERY | brief");
            exit(2);
        }
    }
}

fn send(req: Value) {
    let path = socket_path().unwrap_or_else(|e| fail(e));
    let mut stream = UnixStream::connect(&path)
        .unwrap_or_else(|e| fail(format!("can't reach pocod at {}: {e}", path.display())));
    writeln!(stream, "{req}").unwrap_or_else(|e| fail(e));
    let mut line = String::new();
    BufReader::new(&stream)
        .read_line(&mut line)
        .unwrap_or_else(|e| fail(e));
    let mut reply: Value =
        serde_json::from_str(&line).unwrap_or_else(|e| fail(format!("bad reply from pocod: {e}")));

    if let Some(e) = reply["error"].as_str() {
        fail(e);
    }
    if let Some(feature) = reply["disabled"].as_str() {
        fail(format!(
            "{feature}: {}",
            reply["why"].as_str().unwrap_or_default()
        ));
    }
    let obj = reply.as_object_mut().expect("pocod replies with an object");
    obj.remove("id");
    obj.remove("ok");
    if !obj.is_empty() {
        println!("{reply}");
    }
}
