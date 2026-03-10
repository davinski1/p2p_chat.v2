use std::time::Duration;

use anyhow::Result;
use clap::Parser;
use libp2p::{
    futures::StreamExt, identify, kad, noise, relay, swarm::NetworkBehaviour, swarm::SwarmEvent,
    yamux, Multiaddr, SwarmBuilder,
};
use tracing::{info, warn};

#[derive(Parser)]
#[command(name = "p2p-chat-relay")]
#[command(about = "Bootstrap/relay server for P2P Chat")]
struct Cli {
    /// Port to listen on
    #[arg(short, long, default_value_t = 4001)]
    port: u16,

    /// Also listen on QUIC
    #[arg(long, default_value_t = false)]
    quic: bool,
}

#[derive(NetworkBehaviour)]
struct RelayBehaviour {
    relay: relay::Behaviour,
    identify: identify::Behaviour,
    kademlia: kad::Behaviour<kad::store::MemoryStore>,
}

#[tokio::main]
async fn main() -> Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter("p2p_chat_relay=info,libp2p=info")
        .init();

    let cli = Cli::parse();

    let mut swarm = SwarmBuilder::with_new_identity()
        .with_tokio()
        .with_tcp(
            libp2p::tcp::Config::default(),
            noise::Config::new,
            yamux::Config::default,
        )?
        .with_quic()
        .with_behaviour(|key| {
            let peer_id = key.public().to_peer_id();

            let relay = relay::Behaviour::new(
                peer_id,
                relay::Config {
                    max_reservations: 256,
                    max_circuits: 512,
                    max_circuits_per_peer: 8,
                    ..Default::default()
                },
            );

            let identify = identify::Behaviour::new(
                identify::Config::new("/p2p-chat-relay/1.0.0".to_string(), key.public())
                    .with_push_listen_addr_updates(true),
            );

            let mut kad_config = kad::Config::new(
                libp2p::StreamProtocol::new("/p2p-chat/kad/1.0.0"),
            );
            kad_config.set_query_timeout(std::time::Duration::from_secs(60));
            let kademlia = kad::Behaviour::with_config(
                peer_id,
                kad::store::MemoryStore::new(peer_id),
                kad_config,
            );

            Ok(RelayBehaviour {
                relay,
                identify,
                kademlia,
            })
        })?
        .with_swarm_config(|cfg| {
            cfg.with_idle_connection_timeout(Duration::from_secs(300))
        })
        .build();

    let peer_id = *swarm.local_peer_id();
    info!("Relay server PeerId: {peer_id}");

    // Listen on TCP
    let tcp_addr: Multiaddr = format!("/ip4/0.0.0.0/tcp/{}", cli.port).parse()?;
    swarm.listen_on(tcp_addr)?;

    // Listen on QUIC if requested
    if cli.quic {
        let quic_addr: Multiaddr = format!("/ip4/0.0.0.0/udp/{}/quic-v1", cli.port).parse()?;
        swarm.listen_on(quic_addr)?;
    }

    // Set Kademlia to server mode
    swarm
        .behaviour_mut()
        .kademlia
        .set_mode(Some(kad::Mode::Server));

    info!("Relay server starting on port {}...", cli.port);

    // Event loop
    loop {
        match swarm.select_next_some().await {
            SwarmEvent::NewListenAddr { address, .. } => {
                info!("Listening on {address}/p2p/{peer_id}");
            }
            SwarmEvent::ConnectionEstablished { peer_id, .. } => {
                info!("Peer connected: {peer_id}");
            }
            SwarmEvent::ConnectionClosed { peer_id, .. } => {
                info!("Peer disconnected: {peer_id}");
            }
            SwarmEvent::Behaviour(event) => match event {
                RelayBehaviourEvent::Relay(relay::Event::ReservationReqAccepted {
                    src_peer_id,
                    ..
                }) => {
                    info!("Relay reservation accepted for {src_peer_id}");
                }
                RelayBehaviourEvent::Relay(relay::Event::CircuitReqAccepted {
                    src_peer_id,
                    dst_peer_id,
                    ..
                }) => {
                    info!("Circuit: {src_peer_id} -> {dst_peer_id}");
                }
                RelayBehaviourEvent::Identify(identify::Event::Received {
                    peer_id, info, ..
                }) => {
                    info!("Identified peer {peer_id}: {}", info.protocol_version);
                    // Add peer addresses to Kademlia
                    for addr in info.listen_addrs {
                        swarm
                            .behaviour_mut()
                            .kademlia
                            .add_address(&peer_id, addr);
                    }
                }
                _ => {}
            },
            _ => {}
        }
    }
}
