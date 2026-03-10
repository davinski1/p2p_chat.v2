use std::time::Duration;
use tokio::sync::mpsc;
use tokio::time::timeout;

use p2p_chat_backend::api::types::*;
use p2p_chat_backend::network;

/// Integration test: Two nodes discover each other via mDNS and exchange a message.
#[tokio::test]
async fn test_two_nodes_discover_and_message() {
    let _ = tracing_subscriber::fmt()
        .with_env_filter("p2p_chat_backend=debug,libp2p=info")
        .try_init();

    // --- Start Node A ---
    let (cmd_tx_a, cmd_rx_a) = mpsc::channel::<NodeCommand>(64);
    let (evt_tx_a, mut evt_rx_a) = mpsc::channel::<NodeEvent>(64);

    let config_a = NodeConfig {
        listen_port: 0,
        enable_mdns: true,
        enable_dht: false,
        relay_addresses: vec![],
        keypair_path: String::new(),
    };

    let peer_id_a = network::run_node(config_a, cmd_rx_a, evt_tx_a)
        .await
        .expect("Node A should start");
    println!("Node A started: {}", peer_id_a);

    // --- Start Node B ---
    let (cmd_tx_b, cmd_rx_b) = mpsc::channel::<NodeCommand>(64);
    let (evt_tx_b, mut evt_rx_b) = mpsc::channel::<NodeEvent>(64);

    let config_b = NodeConfig {
        listen_port: 0,
        enable_mdns: true,
        enable_dht: false,
        relay_addresses: vec![],
        keypair_path: String::new(),
    };

    let peer_id_b = network::run_node(config_b, cmd_rx_b, evt_tx_b)
        .await
        .expect("Node B should start");
    println!("Node B started: {}", peer_id_b);

    // --- Wait for mDNS discovery ---
    // Node A should discover Node B (or vice versa)
    let mut a_discovered_b = false;
    let mut b_discovered_a = false;

    let discovery_timeout = Duration::from_secs(15);

    let discovery = async {
        loop {
            tokio::select! {
                Some(evt) = evt_rx_a.recv() => {
                    if let NodeEvent::PeerDiscovered { peer_id } = &evt {
                        println!("Node A discovered: {}", peer_id);
                        if peer_id == &peer_id_b {
                            a_discovered_b = true;
                        }
                    }
                }
                Some(evt) = evt_rx_b.recv() => {
                    if let NodeEvent::PeerDiscovered { peer_id } = &evt {
                        println!("Node B discovered: {}", peer_id);
                        if peer_id == &peer_id_a {
                            b_discovered_a = true;
                        }
                    }
                }
            }
            if a_discovered_b && b_discovered_a {
                break;
            }
        }
    };

    timeout(discovery_timeout, discovery)
        .await
        .expect("Nodes should discover each other via mDNS within 15s");

    assert!(a_discovered_b, "Node A should have discovered Node B");
    assert!(b_discovered_a, "Node B should have discovered Node A");
    println!("Both nodes discovered each other!");

    // --- Send a message from A to B ---
    // Give a moment for connections to stabilize
    tokio::time::sleep(Duration::from_millis(500)).await;

    cmd_tx_a
        .send(NodeCommand::SendMessage {
            recipient: peer_id_b.clone(),
            message_id: "test-msg-001".to_string(),
            plaintext: "Hello from Node A!".to_string(),
        })
        .await
        .expect("Should send command");

    println!("Node A sent message to Node B");

    // --- Node B should receive the message ---
    let receive_timeout = Duration::from_secs(10);
    let received = async {
        loop {
            if let Some(evt) = evt_rx_b.recv().await {
                if let NodeEvent::MessageReceived { message } = evt {
                    return message;
                }
            }
        }
    };

    let msg = timeout(receive_timeout, received)
        .await
        .expect("Node B should receive message within 10s");

    assert_eq!(msg.id, "test-msg-001");
    assert_eq!(msg.sender_peer_id, peer_id_a);
    assert_eq!(msg.plaintext, "Hello from Node A!");
    println!("Node B received message: '{}'", msg.plaintext);

    // --- Send a reply from B to A ---
    cmd_tx_b
        .send(NodeCommand::SendMessage {
            recipient: peer_id_a.clone(),
            message_id: "test-msg-002".to_string(),
            plaintext: "Hello back from Node B!".to_string(),
        })
        .await
        .expect("Should send reply command");

    let reply = async {
        loop {
            if let Some(evt) = evt_rx_a.recv().await {
                if let NodeEvent::MessageReceived { message } = evt {
                    return message;
                }
            }
        }
    };

    let reply_msg = timeout(receive_timeout, reply)
        .await
        .expect("Node A should receive reply within 10s");

    assert_eq!(reply_msg.id, "test-msg-002");
    assert_eq!(reply_msg.sender_peer_id, peer_id_b);
    assert_eq!(reply_msg.plaintext, "Hello back from Node B!");
    println!("Node A received reply: '{}'", reply_msg.plaintext);

    // --- Shutdown ---
    let _ = cmd_tx_a.send(NodeCommand::Shutdown).await;
    let _ = cmd_tx_b.send(NodeCommand::Shutdown).await;

    println!("Test passed! Full bidirectional messaging works.");
}
