pub mod behaviour;
pub mod protocol;
pub mod transport;

use std::str::FromStr;

use anyhow::Result;
use futures::StreamExt;
use libp2p::{identity::Keypair, request_response, Multiaddr, PeerId, Swarm};
use tokio::sync::mpsc;
use tracing::{debug, error, info, warn};

use crate::api::crypto;
use crate::api::keystore::Keystore;
use crate::api::types::*;
use crate::messages::proto::{
    chat_message, ChatMessage, ChatRequest, ChatResponse, KeyExchangePayload, TextContent,
};
use libp2p::kad;

use behaviour::{ChatBehaviour, ChatBehaviourEvent};

/// Start the libp2p event loop.
/// Returns the local PeerId and spawns the swarm loop in the background.
pub async fn run_node(
    config: NodeConfig,
    command_rx: mpsc::Receiver<NodeCommand>,
    event_tx: mpsc::Sender<NodeEvent>,
) -> Result<String> {
    // Load or generate keypair
    let keypair = load_or_generate_keypair(&config.keypair_path)?;
    let peer_id = keypair.public().to_peer_id();

    let mut swarm = transport::build_swarm(keypair)?;

    // Listen on TCP
    let listen_addr: Multiaddr = format!("/ip4/0.0.0.0/tcp/{}", config.listen_port)
        .parse()
        .unwrap();
    swarm.listen_on(listen_addr)?;

    let peer_id_str = peer_id.to_string();

    // Connect to relay servers for NAT traversal
    for relay_addr in &config.relay_addresses {
        if let Ok(addr) = relay_addr.parse::<Multiaddr>() {
            info!("Connecting to relay: {relay_addr}");
            if let Err(e) = swarm.dial(addr.clone()) {
                warn!("Failed to dial relay {relay_addr}: {e}");
            } else {
                // Listen via relay for incoming connections
                let relay_listen = addr
                    .clone()
                    .with(libp2p::multiaddr::Protocol::P2pCircuit);
                if let Err(e) = swarm.listen_on(relay_listen) {
                    warn!("Failed to listen via relay: {e}");
                }
            }
        }
    }

    // Bootstrap Kademlia if DHT is enabled
    if config.enable_dht {
        if let Err(e) = swarm.behaviour_mut().kademlia.bootstrap() {
            debug!("Kademlia bootstrap not ready yet (need peers): {e}");
        }
    }

    // Notify Flutter that the node started
    let _ = event_tx
        .send(NodeEvent::NodeStarted {
            peer_id: peer_id_str.clone(),
        })
        .await;

    // Spawn the event loop
    tokio::spawn(async move {
        event_loop(swarm, command_rx, event_tx).await;
    });

    Ok(peer_id_str)
}

async fn event_loop(
    mut swarm: Swarm<ChatBehaviour>,
    mut command_rx: mpsc::Receiver<NodeCommand>,
    event_tx: mpsc::Sender<NodeEvent>,
) {
    let keystore = Keystore::new();

    loop {
        tokio::select! {
            // Handle commands from Flutter
            cmd = command_rx.recv() => {
                match cmd {
                    Some(NodeCommand::SendMessage { recipient, message_id, plaintext }) => {
                        if let Err(e) = handle_send_message(
                            &mut swarm, &recipient, &message_id, &plaintext, &keystore
                        ) {
                            let _ = event_tx.send(NodeEvent::Error {
                                description: format!("Send failed: {}", e),
                            }).await;
                        }
                    }
                    Some(NodeCommand::InitiateKeyExchange { peer_id }) => {
                        if let Err(e) = send_key_exchange(&mut swarm, &peer_id, &keystore) {
                            let _ = event_tx.send(NodeEvent::Error {
                                description: format!("Key exchange failed: {}", e),
                            }).await;
                        }
                    }
                    Some(NodeCommand::DialAddress { address }) => {
                        match address.parse::<Multiaddr>() {
                            Ok(addr) => {
                                // Extract PeerId from the multiaddr if present (e.g. /p2p/12D3KooW...)
                                let maybe_peer_id = addr.iter().find_map(|proto| {
                                    if let libp2p::multiaddr::Protocol::P2p(peer_id) = proto {
                                        Some(peer_id)
                                    } else {
                                        None
                                    }
                                });

                                info!("Dialing address: {addr}");
                                if let Err(e) = swarm.dial(addr) {
                                    let _ = event_tx.send(NodeEvent::Error {
                                        description: format!("Dial failed: {e}"),
                                    }).await;
                                } else if let Some(peer_id) = maybe_peer_id {
                                    // Emit PeerDiscovered and auto key-exchange
                                    let _ = event_tx.send(NodeEvent::PeerDiscovered {
                                        peer_id: peer_id.to_string(),
                                    }).await;

                                    if !keystore.has_peer_key(&peer_id.to_string()) {
                                        if let Err(e) = send_key_exchange(&mut swarm, &peer_id.to_string(), &keystore) {
                                            warn!("Auto key exchange with {peer_id} failed: {e}");
                                        }
                                    }
                                }
                            }
                            Err(e) => {
                                let _ = event_tx.send(NodeEvent::Error {
                                    description: format!("Invalid multiaddr '{address}': {e}"),
                                }).await;
                            }
                        }
                    }
                    Some(NodeCommand::Shutdown) | None => {
                        info!("Node shutting down");
                        break;
                    }
                }
            }

            // Handle swarm events
            event = swarm.select_next_some() => {
                match event {
                    libp2p::swarm::SwarmEvent::Behaviour(behaviour_event) => {
                        handle_behaviour_event(behaviour_event, &mut swarm, &event_tx, &keystore).await;
                    }
                    libp2p::swarm::SwarmEvent::NewListenAddr { address, .. } => {
                        let full_addr = format!("{}/p2p/{}", address, swarm.local_peer_id());
                        info!("Listening on {full_addr}");
                        let _ = event_tx.send(NodeEvent::NewListenAddr {
                            address: full_addr,
                        }).await;
                    }
                    libp2p::swarm::SwarmEvent::ConnectionEstablished { peer_id, .. } => {
                        debug!("Connected to {peer_id}");
                    }
                    libp2p::swarm::SwarmEvent::ConnectionClosed { peer_id, .. } => {
                        debug!("Disconnected from {peer_id}");
                    }
                    _ => {}
                }
            }
        }
    }
}

async fn handle_behaviour_event(
    event: ChatBehaviourEvent,
    swarm: &mut Swarm<ChatBehaviour>,
    event_tx: &mpsc::Sender<NodeEvent>,
    keystore: &Keystore,
) {
    match event {
        ChatBehaviourEvent::RequestResponse(rr_event) => match rr_event {
            request_response::Event::Message { peer, message } => match message {
                request_response::Message::Request {
                    request, channel, ..
                } => {
                    info!("Received message from {peer}");

                    // Process the incoming message
                    if let Some(msg) = request.message {
                        match &msg.payload {
                            Some(chat_message::Payload::KeyExchange(ke)) => {
                                handle_key_exchange_received(
                                    swarm, event_tx, keystore, &peer, ke,
                                ).await;
                            }
                            Some(chat_message::Payload::Text(_)) => {
                                let plaintext = extract_plaintext(&msg, keystore);
                                let incoming = IncomingMessage {
                                    id: msg.id.clone(),
                                    sender_peer_id: msg.sender_peer_id.clone(),
                                    plaintext,
                                    timestamp_ms: msg.timestamp_ms,
                                };

                                let _ = event_tx
                                    .send(NodeEvent::MessageReceived { message: incoming })
                                    .await;
                            }
                            _ => {}
                        }

                        // Send ACK
                        let response = ChatResponse {
                            success: true,
                            error: String::new(),
                        };
                        let _ = swarm
                            .behaviour_mut()
                            .request_response
                            .send_response(channel, response);
                    }
                }
                request_response::Message::Response { response, .. } => {
                    if response.success {
                        debug!("Message delivery confirmed by {peer}");
                    } else {
                        warn!("Message rejected by {peer}: {}", response.error);
                    }
                }
            },
            request_response::Event::OutboundFailure { peer, error, .. } => {
                let _ = event_tx
                    .send(NodeEvent::Error {
                        description: format!("Outbound to {peer} failed: {error}"),
                    })
                    .await;
            }
            request_response::Event::InboundFailure { peer, error, .. } => {
                warn!("Inbound from {peer} failed: {error}");
            }
            _ => {}
        },

        ChatBehaviourEvent::Mdns(mdns_event) => match mdns_event {
            libp2p::mdns::Event::Discovered(peers) => {
                for (peer_id, addr) in peers {
                    info!("mDNS discovered: {peer_id} at {addr}");
                    swarm.add_peer_address(peer_id, addr);
                    let _ = event_tx
                        .send(NodeEvent::PeerDiscovered {
                            peer_id: peer_id.to_string(),
                        })
                        .await;

                    // Auto-initiate key exchange with newly discovered peers
                    if !keystore.has_peer_key(&peer_id.to_string()) {
                        if let Err(e) = send_key_exchange(swarm, &peer_id.to_string(), keystore) {
                            warn!("Auto key exchange with {peer_id} failed: {e}");
                        }
                    }
                }
            }
            libp2p::mdns::Event::Expired(peers) => {
                for (peer_id, _) in peers {
                    let _ = event_tx
                        .send(NodeEvent::PeerLost {
                            peer_id: peer_id.to_string(),
                        })
                        .await;
                }
            }
        },

        ChatBehaviourEvent::Identify(identify_event) => {
            if let libp2p::identify::Event::Received { peer_id, info, .. } = identify_event {
                debug!("Identified peer {peer_id}: {:?}", info.protocols);
                for addr in &info.listen_addrs {
                    swarm.add_peer_address(peer_id, addr.clone());
                }
                // Add identified peers to Kademlia routing table
                for addr in info.listen_addrs {
                    swarm.behaviour_mut().kademlia.add_address(&peer_id, addr);
                }
            }
        }

        ChatBehaviourEvent::Kademlia(kad_event) => {
            match kad_event {
                kad::Event::RoutingUpdated { peer, .. } => {
                    debug!("Kademlia routing updated: {peer}");
                }
                kad::Event::OutboundQueryProgressed { result, .. } => {
                    match result {
                        kad::QueryResult::GetClosestPeers(Ok(ok)) => {
                            for peer_info in ok.peers {
                                debug!("DHT discovered peer: {:?}", peer_info.peer_id);
                                let _ = event_tx
                                    .send(NodeEvent::PeerDiscovered {
                                        peer_id: peer_info.peer_id.to_string(),
                                    })
                                    .await;
                            }
                        }
                        kad::QueryResult::Bootstrap(Ok(ok)) => {
                            info!("Kademlia bootstrap progress: {} remaining", ok.num_remaining);
                        }
                        kad::QueryResult::Bootstrap(Err(e)) => {
                            warn!("Kademlia bootstrap error: {e:?}");
                        }
                        _ => {}
                    }
                }
                _ => {}
            }
        }

        ChatBehaviourEvent::RelayClient(relay_event) => {
            info!("Relay event: {relay_event:?}");
        }

        ChatBehaviourEvent::Dcutr(dcutr_event) => {
            info!("DCUtR event: {dcutr_event:?}");
        }
    }
}

/// Send our X25519 public key to a peer for key exchange
fn send_key_exchange(
    swarm: &mut Swarm<ChatBehaviour>,
    recipient: &str,
    keystore: &Keystore,
) -> Result<()> {
    let peer_id = PeerId::from_str(recipient)?;
    let local_peer_id = *swarm.local_peer_id();
    let our_public = keystore.our_public_key_bytes();

    let chat_msg = ChatMessage {
        id: uuid::Uuid::new_v4().to_string(),
        sender_peer_id: local_peer_id.to_string(),
        recipient_peer_id: recipient.to_string(),
        timestamp_ms: chrono::Utc::now().timestamp_millis() as u64,
        payload: Some(chat_message::Payload::KeyExchange(KeyExchangePayload {
            x25519_public_key: our_public.to_vec(),
            ed25519_public_key: vec![], // Could add identity verification later
            signature: vec![],
        })),
    };

    let request = ChatRequest {
        message: Some(chat_msg),
    };

    swarm
        .behaviour_mut()
        .request_response
        .send_request(&peer_id, request);

    info!("Sent key exchange to {recipient}");
    Ok(())
}

/// Handle a received key exchange payload
async fn handle_key_exchange_received(
    swarm: &mut Swarm<ChatBehaviour>,
    event_tx: &mpsc::Sender<NodeEvent>,
    keystore: &Keystore,
    peer: &PeerId,
    ke: &KeyExchangePayload,
) {
    let peer_str = peer.to_string();

    if ke.x25519_public_key.len() == 32 {
        let already_had_key = keystore.has_peer_key(&peer_str);
        let mut key_bytes = [0u8; 32];
        key_bytes.copy_from_slice(&ke.x25519_public_key);
        keystore.store_peer_key(&peer_str, &key_bytes);

        info!("Key exchange completed with {peer_str}");
        let _ = event_tx
            .send(NodeEvent::KeyExchangeCompleted {
                peer_id: peer_str.clone(),
            })
            .await;

        // Reply with our key only if this is a new exchange (prevent loop)
        if !already_had_key {
            if let Err(e) = send_key_exchange(swarm, &peer_str, keystore) {
                warn!("Failed to reply key exchange to {peer_str}: {e}");
            }
        }
    } else {
        warn!("Invalid key exchange from {peer_str}: wrong key length");
    }
}

fn handle_send_message(
    swarm: &mut Swarm<ChatBehaviour>,
    recipient: &str,
    message_id: &str,
    plaintext: &str,
    keystore: &Keystore,
) -> Result<()> {
    let peer_id = PeerId::from_str(recipient)?;
    let local_peer_id = *swarm.local_peer_id();

    // Try to encrypt if we have the peer's key
    let (ciphertext, nonce, sender_public_key) = if let Some(their_public) = keystore.get_peer_key(recipient) {
        let (secret, our_public) = keystore.get_or_create_keypair();
        let (ct, n) = crypto::encrypt_message(&secret, &their_public, plaintext.as_bytes())?;
        info!("Sending encrypted message {message_id} to {recipient}");
        (ct, n.to_vec(), our_public.to_bytes().to_vec())
    } else {
        // No key exchange yet — send plaintext (marked by empty nonce)
        warn!("No encryption key for {recipient}, sending plaintext");
        (plaintext.as_bytes().to_vec(), vec![], vec![])
    };

    let chat_msg = ChatMessage {
        id: message_id.to_string(),
        sender_peer_id: local_peer_id.to_string(),
        recipient_peer_id: recipient.to_string(),
        timestamp_ms: chrono::Utc::now().timestamp_millis() as u64,
        payload: Some(chat_message::Payload::Text(TextContent {
            ciphertext,
            nonce,
            sender_public_key,
        })),
    };

    let request = ChatRequest {
        message: Some(chat_msg),
    };

    swarm
        .behaviour_mut()
        .request_response
        .send_request(&peer_id, request);

    info!("Sent message {message_id} to {recipient}");
    Ok(())
}

fn extract_plaintext(msg: &ChatMessage, keystore: &Keystore) -> String {
    match &msg.payload {
        Some(chat_message::Payload::Text(text)) => {
            // If nonce is empty, it's unencrypted (pre-key-exchange)
            if text.nonce.is_empty() {
                return String::from_utf8_lossy(&text.ciphertext).to_string();
            }

            // Try to decrypt
            if text.nonce.len() == 24 && text.sender_public_key.len() == 32 {
                let mut nonce = [0u8; 24];
                nonce.copy_from_slice(&text.nonce);

                let mut sender_pk_bytes = [0u8; 32];
                sender_pk_bytes.copy_from_slice(&text.sender_public_key);
                let sender_pk = x25519_dalek::PublicKey::from(sender_pk_bytes);

                let (our_secret, _) = keystore.get_or_create_keypair();

                match crypto::decrypt_message(&our_secret, &sender_pk, &text.ciphertext, &nonce) {
                    Ok(plaintext) => {
                        info!("Successfully decrypted message from {}", msg.sender_peer_id);
                        return String::from_utf8_lossy(&plaintext).to_string();
                    }
                    Err(e) => {
                        error!("Failed to decrypt message from {}: {}", msg.sender_peer_id, e);
                        return "[Decryption failed]".to_string();
                    }
                }
            }

            warn!("Invalid encrypted message format from {}", msg.sender_peer_id);
            "[Invalid encrypted message]".to_string()
        }
        _ => String::new(),
    }
}

fn load_or_generate_keypair(path: &str) -> Result<Keypair> {
    if !path.is_empty() {
        if let Ok(bytes) = std::fs::read(path) {
            if let Ok(kp) = Keypair::ed25519_from_bytes(bytes) {
                info!("Loaded keypair from {path}");
                return Ok(kp);
            }
        }
    }

    let keypair = Keypair::generate_ed25519();
    info!("Generated new Ed25519 keypair");

    // Persist if path provided
    if !path.is_empty() {
        if let Some(parent) = std::path::Path::new(path).parent() {
            let _ = std::fs::create_dir_all(parent);
        }
        info!("Keypair path provided but serialization deferred");
    }

    Ok(keypair)
}
