use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::sync::Arc;

use anyhow::Result;
use flutter_rust_bridge::frb;
use parking_lot::Mutex;
use tokio::sync::mpsc;
use tracing::info;

use crate::api::types::*;
use crate::network;

/// Global node handle — one per app lifetime
static NODE: once_cell::sync::OnceCell<Arc<NodeState>> = once_cell::sync::OnceCell::new();

/// Global tokio runtime for FFI calls
static RUNTIME: once_cell::sync::OnceCell<tokio::runtime::Runtime> = once_cell::sync::OnceCell::new();

fn get_runtime() -> &'static tokio::runtime::Runtime {
    RUNTIME.get_or_init(|| {
        tokio::runtime::Runtime::new().expect("Failed to create tokio runtime")
    })
}

struct NodeState {
    command_tx: Mutex<Option<mpsc::Sender<NodeCommand>>>,
    event_rx: tokio::sync::Mutex<Option<mpsc::Receiver<NodeEvent>>>,
    peer_id: Mutex<Option<String>>,
}

/// Initialize and start the libp2p node.
/// Returns the local PeerId string.
#[frb]
pub async fn start_node(config: NodeConfig) -> Result<String> {
    tracing_subscriber::fmt()
        .with_env_filter("p2p_chat_backend=debug,libp2p=info")
        .try_init()
        .ok();

    let (command_tx, command_rx) = mpsc::channel::<NodeCommand>(256);
    let (event_tx, event_rx) = mpsc::channel::<NodeEvent>(256);

    // Build and start the network node
    let peer_id = network::run_node(config, command_rx, event_tx).await?;

    info!("Node started with PeerId: {}", peer_id);

    let state = Arc::new(NodeState {
        command_tx: Mutex::new(Some(command_tx)),
        event_rx: tokio::sync::Mutex::new(Some(event_rx)),
        peer_id: Mutex::new(Some(peer_id.clone())),
    });

    let _ = NODE.set(state);

    Ok(peer_id)
}

/// Poll for the next event from the node.
/// Returns None if no event is immediately available.
#[frb]
pub async fn poll_event() -> Result<Option<NodeEvent>> {
    let state = NODE
        .get()
        .ok_or_else(|| anyhow::anyhow!("Node not started"))?;

    let mut guard = state.event_rx.lock().await;
    let rx = guard
        .as_mut()
        .ok_or_else(|| anyhow::anyhow!("Node not started"))?;

    match rx.try_recv() {
        Ok(event) => Ok(Some(event)),
        Err(mpsc::error::TryRecvError::Empty) => Ok(None),
        Err(mpsc::error::TryRecvError::Disconnected) => {
            Err(anyhow::anyhow!("Node event channel closed"))
        }
    }
}

/// Wait for the next event from the node (blocking).
#[frb]
pub async fn next_event() -> Result<NodeEvent> {
    let state = NODE
        .get()
        .ok_or_else(|| anyhow::anyhow!("Node not started"))?;

    let mut guard = state.event_rx.lock().await;
    let rx = guard
        .as_mut()
        .ok_or_else(|| anyhow::anyhow!("Node not started"))?;

    rx.recv()
        .await
        .ok_or_else(|| anyhow::anyhow!("Node event channel closed"))
}

/// Send a chat message to a peer
#[frb]
pub async fn send_message(msg: OutgoingMessage) -> Result<()> {
    let state = NODE
        .get()
        .ok_or_else(|| anyhow::anyhow!("Node not started"))?;

    let guard = state.command_tx.lock();
    let tx = guard
        .as_ref()
        .ok_or_else(|| anyhow::anyhow!("Node not started"))?;

    tx.send(NodeCommand::SendMessage {
        recipient: msg.recipient_peer_id,
        message_id: msg.id,
        plaintext: msg.plaintext,
    })
    .await
    .map_err(|_| anyhow::anyhow!("Failed to send command to node"))?;

    Ok(())
}

/// Get our local PeerId
#[frb]
pub fn get_peer_id() -> Result<String> {
    let state = NODE
        .get()
        .ok_or_else(|| anyhow::anyhow!("Node not started"))?;

    state
        .peer_id
        .lock()
        .clone()
        .ok_or_else(|| anyhow::anyhow!("Node not started"))
}

/// Shutdown the node gracefully
#[frb]
pub async fn stop_node() -> Result<()> {
    let state = NODE
        .get()
        .ok_or_else(|| anyhow::anyhow!("Node not started"))?;

    if let Some(tx) = state.command_tx.lock().take() {
        let _ = tx.send(NodeCommand::Shutdown).await;
    }

    Ok(())
}

// =============================================================================
// C-ABI FFI wrappers — called from Dart via dart:ffi
// All data crosses the boundary as JSON strings (caller must free returned strings)
// =============================================================================

/// Helper: allocate a CString and return a raw pointer.
/// The caller (Dart) must free it with `ffi_free_string`.
fn to_c_string(s: &str) -> *mut c_char {
    CString::new(s).unwrap_or_default().into_raw()
}

/// Free a string previously returned by an FFI function.
#[no_mangle]
pub extern "C" fn ffi_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe { drop(CString::from_raw(ptr)); }
    }
}

/// Start the libp2p node.
/// `config_json`: JSON string with fields: listen_port, enable_mdns, enable_dht, relay_addresses, keypair_path
/// Returns: JSON `{"ok": "<peer_id>"}` or `{"error": "<msg>"}`
#[no_mangle]
pub extern "C" fn ffi_start_node(config_json: *const c_char) -> *mut c_char {
    let config_str = unsafe { CStr::from_ptr(config_json) }
        .to_str()
        .unwrap_or("{}");

    let config: NodeConfig = serde_json::from_str(config_str).unwrap_or_default();

    let result = get_runtime().block_on(start_node(config));

    match result {
        Ok(peer_id) => {
            let json = serde_json::json!({"ok": peer_id}).to_string();
            to_c_string(&json)
        }
        Err(e) => {
            let json = serde_json::json!({"error": e.to_string()}).to_string();
            to_c_string(&json)
        }
    }
}

/// Poll for the next event. Returns JSON event or `null` string if none available.
/// Returns: JSON `{"type": "...", ...}` or literal string "null"
#[no_mangle]
pub extern "C" fn ffi_poll_event() -> *mut c_char {
    let result = get_runtime().block_on(poll_event());

    match result {
        Ok(Some(event)) => {
            let json = serde_json::to_string(&event).unwrap_or_else(|_| "null".to_string());
            to_c_string(&json)
        }
        Ok(None) => to_c_string("null"),
        Err(e) => {
            let json = serde_json::json!({"type": "Error", "description": e.to_string()}).to_string();
            to_c_string(&json)
        }
    }
}

/// Send a message to a peer.
/// `msg_json`: JSON with fields: id, recipient_peer_id, plaintext
/// Returns: JSON `{"ok": true}` or `{"error": "<msg>"}`
#[no_mangle]
pub extern "C" fn ffi_send_message(msg_json: *const c_char) -> *mut c_char {
    let msg_str = unsafe { CStr::from_ptr(msg_json) }
        .to_str()
        .unwrap_or("{}");

    let msg: OutgoingMessage = match serde_json::from_str(msg_str) {
        Ok(m) => m,
        Err(e) => {
            let json = serde_json::json!({"error": e.to_string()}).to_string();
            return to_c_string(&json);
        }
    };

    let result = get_runtime().block_on(send_message(msg));

    match result {
        Ok(()) => to_c_string(r#"{"ok":true}"#),
        Err(e) => {
            let json = serde_json::json!({"error": e.to_string()}).to_string();
            to_c_string(&json)
        }
    }
}

/// Get the local PeerId.
/// Returns: JSON `{"ok": "<peer_id>"}` or `{"error": "<msg>"}`
#[no_mangle]
pub extern "C" fn ffi_get_peer_id() -> *mut c_char {
    match get_peer_id() {
        Ok(id) => {
            let json = serde_json::json!({"ok": id}).to_string();
            to_c_string(&json)
        }
        Err(e) => {
            let json = serde_json::json!({"error": e.to_string()}).to_string();
            to_c_string(&json)
        }
    }
}

/// Dial a multiaddr directly (for manual peer connection).
/// `addr_json`: JSON with field: address (a multiaddr string)
/// Returns: JSON `{"ok": true}` or `{"error": "<msg>"}`
#[no_mangle]
pub extern "C" fn ffi_dial_address(addr_json: *const c_char) -> *mut c_char {
    let addr_str = unsafe { CStr::from_ptr(addr_json) }
        .to_str()
        .unwrap_or("{}");

    let parsed: serde_json::Value = match serde_json::from_str(addr_str) {
        Ok(v) => v,
        Err(e) => {
            let json = serde_json::json!({"error": e.to_string()}).to_string();
            return to_c_string(&json);
        }
    };

    let address = match parsed.get("address").and_then(|v| v.as_str()) {
        Some(a) => a.to_string(),
        None => {
            return to_c_string(r#"{"error":"missing 'address' field"}"#);
        }
    };

    let state = match NODE.get() {
        Some(s) => s,
        None => return to_c_string(r#"{"error":"Node not started"}"#),
    };

    let guard = state.command_tx.lock();
    let tx = match guard.as_ref() {
        Some(t) => t,
        None => return to_c_string(r#"{"error":"Node not started"}"#),
    };

    match get_runtime().block_on(tx.send(NodeCommand::DialAddress { address })) {
        Ok(()) => to_c_string(r#"{"ok":true}"#),
        Err(e) => {
            let json = serde_json::json!({"error": e.to_string()}).to_string();
            to_c_string(&json)
        }
    }
}

/// Stop the node.
/// Returns: JSON `{"ok": true}` or `{"error": "<msg>"}`
#[no_mangle]
pub extern "C" fn ffi_stop_node() -> *mut c_char {
    let result = get_runtime().block_on(stop_node());
    match result {
        Ok(()) => to_c_string(r#"{"ok":true}"#),
        Err(e) => {
            let json = serde_json::json!({"error": e.to_string()}).to_string();
            to_c_string(&json)
        }
    }
}
