//! Online accounts (board HAccounts): poco is a face for GNOME Online Accounts, which keeps
//! the accounts and their secrets; Evolution Data Server reads their calendars and address
//! books, and so does this, for today's events in the panel and the palette's contacts.

use serde_json::{Value, json};
use std::collections::HashMap;
use zbus::zvariant::{OwnedObjectPath, OwnedValue, Value as Var};

const GOA: &str = "org.gnome.OnlineAccounts";
const GOA_PATH: &str = "/org/gnome/OnlineAccounts";
const SOURCES: &str = "org.gnome.evolution.dataserver.Sources5";
const CALENDARS: &str = "org.gnome.evolution.dataserver.Calendar8";
const BOOKS: &str = "org.gnome.evolution.dataserver.AddressBook10";
const SERVICES: &[(&str, &str)] = &[
    ("mail", "Mail"),
    ("calendar", "Calendar"),
    ("contacts", "Contacts"),
    ("files", "Files"),
];

type Objects = HashMap<OwnedObjectPath, HashMap<String, HashMap<String, OwnedValue>>>;

async fn bus() -> Result<zbus::Connection, String> {
    zbus::Connection::session().await.map_err(|e| e.to_string())
}

async fn objects(conn: &zbus::Connection, dest: &str, path: &str) -> Result<Objects, String> {
    let reply = conn
        .call_method(
            Some(dest),
            path,
            Some("org.freedesktop.DBus.ObjectManager"),
            "GetManagedObjects",
            &(),
        )
        .await
        .map_err(|e| e.to_string())?;
    reply.body().deserialize().map_err(|e| e.to_string())
}

fn text(props: &HashMap<String, OwnedValue>, k: &str) -> String {
    props
        .get(k)
        .and_then(|v| v.downcast_ref::<&str>().ok())
        .unwrap_or_default()
        .to_string()
}

fn flag(props: &HashMap<String, OwnedValue>, k: &str) -> bool {
    props
        .get(k)
        .and_then(|v| v.downcast_ref::<bool>().ok())
        .unwrap_or(false)
}

/// Every account goa-daemon keeps, with the services it syncs and which are switched off.
async fn list() -> Value {
    let Ok(conn) = bus().await else {
        return json!({ "running": false, "items": [] });
    };
    let Ok(objs) = objects(&conn, GOA, GOA_PATH).await else {
        return json!({ "running": false, "items": [] });
    };
    let mut items: Vec<Value> = objs
        .iter()
        .filter_map(|(path, ifaces)| {
            let a = ifaces.get("org.gnome.OnlineAccounts.Account")?;
            let services: serde_json::Map<String, Value> = SERVICES
                .iter()
                .filter(|(_, name)| ifaces.contains_key(&format!("org.gnome.OnlineAccounts.{name}")))
                .map(|(key, name)| ((*key).to_string(), json!(!flag(a, &format!("{name}Disabled")))))
                .collect();
            Some(json!({
                "path": path.as_str(), "provider": text(a, "ProviderType"), "name": text(a, "ProviderName"),
                "identity": text(a, "Identity"), "who": text(a, "PresentationIdentity"),
                "attention": flag(a, "AttentionNeeded"), "services": services,
            }))
        })
        .collect();
    items.sort_by_key(|i| i["name"].as_str().unwrap_or_default().to_string());
    json!({ "running": true, "items": items })
}

/// Adds an account that signs in with a password: Nextcloud (an app password), WebDAV, or
/// IMAP and SMTP. goa-daemon stores the password in the keyring.
async fn add(req: &Value) -> Result<String, String> {
    let s = |k: &str| req[k].as_str().unwrap_or_default().trim().to_string();
    let (provider, server, user, password) = (s("provider"), s("server"), s("user"), s("password"));
    if server.is_empty() || user.is_empty() || password.is_empty() {
        return Err("Server, user name and password are all needed".into());
    }
    let uri = if server.contains("://") {
        server.clone()
    } else {
        format!("https://{server}")
    };
    let host = uri
        .split("://")
        .nth(1)
        .unwrap_or(&server)
        .split('/')
        .next()
        .unwrap_or(&server)
        .to_string();
    let identity = format!("{user}@{host}");
    let mut details: HashMap<&str, String> = HashMap::new();
    match provider.as_str() {
        "owncloud" | "webdav" => {
            details.insert("Uri", uri);
            for k in ["CalendarEnabled", "ContactsEnabled", "FilesEnabled"] {
                details.insert(k, "true".into());
            }
            details.insert("AcceptSslErrors", "false".into());
        }
        "imap_smtp" => {
            details.insert("Name", user.clone());
            details.insert("EmailAddress", user.clone());
            details.insert("ImapHost", host.clone());
            details.insert("ImapUserName", user.clone());
            details.insert("ImapUseSsl", "true".into());
            details.insert("SmtpHost", host.replacen("imap.", "smtp.", 1));
            details.insert("SmtpUserName", user.clone());
            details.insert("SmtpUseAuth", "true".into());
            details.insert("SmtpAuthLogin", "true".into());
            details.insert("SmtpUseTls", "true".into());
            details.insert("MailEnabled", "true".into());
        }
        p => {
            return Err(format!(
                "{p} signs in through GNOME's own dialog, which poco can't open"
            ));
        }
    }
    let mut credentials: HashMap<&str, Var> = HashMap::new();
    credentials.insert(
        if provider == "imap_smtp" {
            "imap-password"
        } else {
            "password"
        },
        Var::from(password.clone()),
    );
    if provider == "imap_smtp" {
        credentials.insert("smtp-password", Var::from(password));
    }
    let conn = bus().await?;
    let reply = conn
        .call_method(
            Some(GOA),
            "/org/gnome/OnlineAccounts/Manager",
            Some("org.gnome.OnlineAccounts.Manager"),
            "AddAccount",
            &(provider, &identity, &identity, credentials, details),
        )
        .await
        .map_err(|e| e.to_string())?;
    let path: OwnedObjectPath = reply.body().deserialize().map_err(|e| e.to_string())?;
    Ok(path.to_string())
}

/// EDS's sources that are calendars or address books (`kind`: "Calendar" or "Address Book"),
/// as (uid, display name).
async fn sources(conn: &zbus::Connection, kind: &str) -> Vec<(String, String)> {
    let Ok(objs) = objects(
        conn,
        SOURCES,
        "/org/gnome/evolution/dataserver/SourceManager",
    )
    .await
    else {
        return Vec::new();
    };
    objs.values()
        .filter_map(|ifaces| ifaces.get("org.gnome.evolution.dataserver.Source"))
        .filter_map(|p| {
            let data = text(p, "Data");
            let enabled = !data.lines().any(|l| l.trim() == "Enabled=false");
            (enabled && data.contains(&format!("[{kind}]"))).then(|| {
                let name = data
                    .lines()
                    .find_map(|l| l.strip_prefix("DisplayName="))
                    .unwrap_or_default()
                    .to_string();
                (text(p, "UID"), name)
            })
        })
        .collect()
}

/// Opens one calendar or address book through its factory: (bus name, object path).
async fn open(
    conn: &zbus::Connection,
    factory: &str,
    method: &str,
    uid: &str,
) -> Option<(String, OwnedObjectPath)> {
    let path = format!(
        "/org/gnome/evolution/dataserver/{}",
        if factory == CALENDARS {
            "CalendarFactory"
        } else {
            "AddressBookFactory"
        }
    );
    let iface = format!(
        "org.gnome.evolution.dataserver.{}",
        if factory == CALENDARS {
            "CalendarFactory"
        } else {
            "AddressBookFactory"
        }
    );
    let reply = conn
        .call_method(
            Some(factory),
            path.as_str(),
            Some(iface.as_str()),
            method,
            &(uid,),
        )
        .await
        .ok()?;
    let (obj, name): (OwnedObjectPath, String) = reply.body().deserialize().ok()?;
    Some((name, obj))
}

/// One iCalendar or vCard property's value, unfolded.
fn field<'a>(text: &'a str, key: &str) -> Option<&'a str> {
    text.lines().find_map(|l| {
        let (k, v) = l.split_once(':')?;
        (k == key || k.starts_with(&format!("{key};"))).then_some(v.trim())
    })
}

/// "20261202T150000" or "20261202T150000Z" → 15:00 (in local time when it says Z).
fn clock(stamp: &str) -> String {
    let t = stamp.split('T').nth(1).unwrap_or_default();
    if t.len() < 4 {
        return "All day".into();
    }
    if stamp.ends_with('Z')
        && let Ok(utc) =
            chrono::NaiveDateTime::parse_from_str(stamp.trim_end_matches('Z'), "%Y%m%dT%H%M%S")
    {
        return utc
            .and_utc()
            .with_timezone(&chrono::Local)
            .format("%H:%M")
            .to_string();
    }
    format!("{}:{}", &t[..2], &t[2..4])
}

/// Today's events from every calendar EDS knows, by time.
async fn today() -> Value {
    let Ok(conn) = bus().await else {
        return json!({ "connected": false, "items": [] });
    };
    let cals = sources(&conn, "Calendar").await;
    if cals.is_empty() {
        return json!({ "connected": false, "items": [] });
    }
    let now = chrono::Local::now();
    let start = now.date_naive().and_hms_opt(0, 0, 0).unwrap_or_default();
    let end = start + chrono::Duration::days(1);
    let sexp = format!(
        "(occur-in-time-range? (make-time \"{}\") (make-time \"{}\"))",
        start
            .and_local_timezone(chrono::Local)
            .single()
            .map(|t| t.naive_utc().format("%Y%m%dT%H%M%SZ").to_string())
            .unwrap_or_default(),
        end.and_local_timezone(chrono::Local)
            .single()
            .map(|t| t.naive_utc().format("%Y%m%dT%H%M%SZ").to_string())
            .unwrap_or_default(),
    );
    let mut items = Vec::new();
    for (uid, name) in cals {
        let Some((dest, path)) = open(&conn, CALENDARS, "OpenCalendar", &uid).await else {
            continue;
        };
        let iface = "org.gnome.evolution.dataserver.Calendar";
        let _ = conn
            .call_method(Some(dest.as_str()), path.as_str(), Some(iface), "Open", &())
            .await;
        let Ok(reply) = conn
            .call_method(
                Some(dest.as_str()),
                path.as_str(),
                Some(iface),
                "GetObjectList",
                &(sexp.as_str(),),
            )
            .await
        else {
            continue;
        };
        let objs: Vec<String> = reply.body().deserialize().unwrap_or_default();
        for ics in objs {
            let ics = ics.replace("\r\n ", "").replace("\n ", "");
            let start = field(&ics, "DTSTART").unwrap_or_default();
            items.push(json!({ "title": field(&ics, "SUMMARY").unwrap_or("Event"), "when": clock(start), "sort": start, "source": name }));
        }
    }
    items.sort_by_key(|i| i["sort"].as_str().unwrap_or_default().to_string());
    json!({ "connected": true, "items": items })
}

/// Contacts whose name or email has `q`, from every address book.
async fn contacts(q: &str) -> Value {
    let Ok(conn) = bus().await else {
        return json!({ "items": [] });
    };
    let q = q.replace(['"', '\\'], "");
    let sexp = format!("(or (contains \"full_name\" \"{q}\") (contains \"email\" \"{q}\"))");
    let mut items = Vec::new();
    for (uid, name) in sources(&conn, "Address Book").await {
        let Some((dest, path)) = open(&conn, BOOKS, "OpenAddressBook", &uid).await else {
            continue;
        };
        let iface = "org.gnome.evolution.dataserver.AddressBook";
        let _ = conn
            .call_method(Some(dest.as_str()), path.as_str(), Some(iface), "Open", &())
            .await;
        let Ok(reply) = conn
            .call_method(
                Some(dest.as_str()),
                path.as_str(),
                Some(iface),
                "GetContactList",
                &(sexp.as_str(),),
            )
            .await
        else {
            continue;
        };
        let cards: Vec<String> = reply.body().deserialize().unwrap_or_default();
        for card in cards.iter().take(20) {
            items.push(json!({ "name": field(card, "FN").unwrap_or_default(), "email": field(card, "EMAIL").unwrap_or_default(), "phone": field(card, "TEL").unwrap_or_default(), "source": name }));
        }
    }
    json!({ "items": items })
}

pub async fn handle(op: &str, req: &Value) -> Option<Value> {
    Some(match op {
        "accounts.list" => list().await,
        "accounts.set" => {
            let service = SERVICES
                .iter()
                .find(|(k, _)| Some(*k) == req["service"].as_str())
                .map(|(_, n)| *n);
            let (Some(service), Some(path)) = (service, req["path"].as_str()) else {
                return Some(json!({ "error": "accounts.set needs path and service" }));
            };
            let set = async {
                let conn = bus().await?;
                conn.call_method(
                    Some(GOA),
                    path,
                    Some("org.freedesktop.DBus.Properties"),
                    "Set",
                    &(
                        "org.gnome.OnlineAccounts.Account",
                        format!("{service}Disabled"),
                        Var::from(req["on"] == false),
                    ),
                )
                .await
                .map_err(|e| e.to_string())
            };
            match set.await {
                Ok(_) => json!({ "ok": true }),
                Err(e) => json!({ "error": e }),
            }
        }
        "accounts.remove" => {
            let path = req["path"].as_str().unwrap_or_default();
            let removed = async {
                bus()
                    .await?
                    .call_method(
                        Some(GOA),
                        path,
                        Some("org.gnome.OnlineAccounts.Account"),
                        "Remove",
                        &(),
                    )
                    .await
                    .map_err(|e| e.to_string())
            };
            match removed.await {
                Ok(_) => json!({ "ok": true }),
                Err(e) => json!({ "error": e }),
            }
        }
        "accounts.add" => match add(req).await {
            Ok(path) => json!({ "path": path }),
            Err(e) => json!({ "error": e }),
        },
        "calendar.today" => today().await,
        "contacts.search" => contacts(req["query"].as_str().unwrap_or_default()).await,
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_event_s_start_reads_as_a_clock() {
        assert_eq!(clock("20261202T150000"), "15:00");
        assert_eq!(clock("20261202"), "All day");
    }

    #[test]
    fn a_property_with_parameters_is_found() {
        let ics = "BEGIN:VEVENT\nDTSTART;TZID=Europe/Rome:20261202T150000\nSUMMARY:Design review\nEND:VEVENT";
        assert_eq!(field(ics, "DTSTART"), Some("20261202T150000"));
        assert_eq!(field(ics, "SUMMARY"), Some("Design review"));
    }
}
