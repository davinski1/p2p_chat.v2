use flutter_rust_bridge::frb;
use serde::{Deserialize, Serialize};

/// Commands sent from Flutter to the Rust node
pub enum NodeCommand {
    SendMessage {
        recipient: String,
        message_id: String,
        plaintext: String,
    },
    InitiateKeyExchange {
        peer_id: String,
    },
    DialAddress {
        address: String,
    },
    Shutdown,
}

/// Unique peer identity
#[frb(dart_metadata=("freezed"))]
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PeerInfo {
    pub peer_id: String,
    pub addresses: Vec<String>,
}

/// Message to send via the network
#[frb(dart_metadata=("freezed"))]
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct OutgoingMessage {
    pub id: String,
    pub recipient_peer_id: String,
    pub plaintext: String,
}

/// Message received from the network
#[frb(dart_metadata=("freezed"))]
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct IncomingMessage {
    pub id: String,
    pub sender_peer_id: String,
    pub plaintext: String,
    pub timestamp_ms: u64,
}

/// Delivery acknowledgement
#[frb(dart_metadata=("freezed"))]
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DeliveryReceipt {
    pub message_id: String,
    pub status: DeliveryStatus,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub enum DeliveryStatus {
    Sent,
    Delivered,
    Read,
    Failed,
}

/// Events emitted from the Rust node to Flutter
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(tag = "type")]
pub enum NodeEvent {
    /// Node started successfully
    NodeStarted { peer_id: String },
    /// New listen address available
    NewListenAddr { address: String },
    /// A new peer discovered on the network
    PeerDiscovered { peer_id: String },
    /// A peer went offline
    PeerLost { peer_id: String },
    /// Incoming chat message
    MessageReceived { message: IncomingMessage },
    /// Delivery receipt for a sent message
    DeliveryReceiptReceived { receipt: DeliveryReceipt },
    /// Key exchange completed with peer
    KeyExchangeCompleted { peer_id: String },
    /// An error occurred
    Error { description: String },
}

/// Configuration for starting the node
#[frb(dart_metadata=("freezed"))]
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NodeConfig {
    /// Port to listen on (0 = random)
    pub listen_port: u16,
    /// Enable mDNS for LAN discovery
    pub enable_mdns: bool,
    /// Enable Kademlia DHT for internet discovery
    pub enable_dht: bool,
    /// Bootstrap relay server addresses
    pub relay_addresses: Vec<String>,
    /// Path to store keypair
    pub keypair_path: String,
}

impl Default for NodeConfig {
    fn default() -> Self {
        Self {
            listen_port: 0,
            enable_mdns: true,
            enable_dht: true,
            relay_addresses: vec![],
            keypair_path: String::new(),
        }
    }
}
