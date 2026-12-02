//! The Bluetooth pairing agent (org.bluez.Agent1). When BlueZ needs a pairing confirmed or a
//! code shown, the agent sends `bt.agent` to the shell, whose Bluetooth list shows the code;
//! `bt.answer` carries the reply back.

use crate::{Events, Shared};
use serde_json::json;
use std::time::Duration;
use tokio::sync::oneshot;
use zbus::{Connection, Proxy, interface, zvariant::ObjectPath};

const PATH: &str = "/dev/poco/agent";
/// How long a pairing waits for an answer before it is refused.
const ANSWER: Duration = Duration::from_secs(30);

#[derive(Debug, zbus::DBusError)]
#[zbus(prefix = "org.bluez.Error")]
enum AgentError {
    Rejected(String),
}

struct Agent {
    state: Shared,
    events: Events,
}

/// Registers the agent as BlueZ's default, so pairings started anywhere come here.
/// "DisplayYesNo": it can show a code and say yes or no, but can't type one.
pub async fn register(bus: &Connection, state: Shared, events: Events) -> Result<(), String> {
    bus.object_server()
        .at(PATH, Agent { state, events })
        .await
        .map_err(|e| e.to_string())?;
    let manager = Proxy::new(bus, "org.bluez", "/org/bluez", "org.bluez.AgentManager1")
        .await
        .map_err(|e| e.to_string())?;
    let path = ObjectPath::try_from(PATH).map_err(|e| e.to_string())?;
    manager
        .call::<_, _, ()>("RegisterAgent", &(&path, "DisplayYesNo"))
        .await
        .map_err(|e| e.to_string())?;
    manager
        .call::<_, _, ()>("RequestDefaultAgent", &(&path,))
        .await
        .map_err(|e| e.to_string())
}

/// Tells the shell the pairing prompt is over.
pub fn done(events: &Events) {
    let _ = events.send(json!({ "event": "bt.agent", "kind": "done" }).to_string());
}

impl Agent {
    fn show(&self, device: &ObjectPath<'_>, code: String) {
        let _ = self.events.send(
            json!({ "event": "bt.agent", "kind": "show", "device": device.as_str(), "code": code })
                .to_string(),
        );
    }

    /// Asks the shell to confirm, with the code both sides show when there is one.
    async fn ask(&self, device: &ObjectPath<'_>, code: Option<String>) -> Result<(), AgentError> {
        let (tx, rx) = oneshot::channel();
        self.state.lock().await.controls.bt_answer = Some(tx);
        let _ = self.events.send(
            json!({ "event": "bt.agent", "kind": "confirm", "device": device.as_str(), "code": code })
                .to_string(),
        );
        let accepted = matches!(tokio::time::timeout(ANSWER, rx).await, Ok(Ok(true)));
        done(&self.events);
        if accepted {
            Ok(())
        } else {
            Err(AgentError::Rejected("Refused".into()))
        }
    }
}

#[interface(name = "org.bluez.Agent1")]
impl Agent {
    fn release(&self) {}

    fn request_pin_code(&self, _device: ObjectPath<'_>) -> Result<String, AgentError> {
        Err(AgentError::Rejected("poco can't type a PIN".into()))
    }

    fn request_passkey(&self, _device: ObjectPath<'_>) -> Result<u32, AgentError> {
        Err(AgentError::Rejected("poco can't type a passkey".into()))
    }

    fn display_pin_code(&self, device: ObjectPath<'_>, pincode: String) {
        self.show(&device, pincode);
    }

    fn display_passkey(&self, device: ObjectPath<'_>, passkey: u32, _entered: u16) {
        self.show(&device, format!("{passkey:06}"));
    }

    async fn request_confirmation(
        &self,
        device: ObjectPath<'_>,
        passkey: u32,
    ) -> Result<(), AgentError> {
        self.ask(&device, Some(format!("{passkey:06}"))).await
    }

    async fn request_authorization(&self, device: ObjectPath<'_>) -> Result<(), AgentError> {
        self.ask(&device, None).await
    }

    /// BlueZ asks this for a device that isn't trusted yet: only a paired one may connect.
    async fn authorize_service(
        &self,
        #[zbus(connection)] bus: &Connection,
        device: ObjectPath<'_>,
        _uuid: String,
    ) -> Result<(), AgentError> {
        let paired = match Proxy::new(bus, "org.bluez", device, "org.bluez.Device1").await {
            Ok(d) => d.get_property::<bool>("Paired").await.unwrap_or(false),
            Err(_) => false,
        };
        if paired {
            Ok(())
        } else {
            Err(AgentError::Rejected("Not paired".into()))
        }
    }

    async fn cancel(&self) {
        self.state.lock().await.controls.bt_answer = None;
        done(&self.events);
    }
}
