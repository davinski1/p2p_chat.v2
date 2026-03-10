use anyhow::Result;
use libp2p::identity::Keypair;
use libp2p::{kad, noise, yamux, SwarmBuilder};
use std::time::Duration;

use super::behaviour::ChatBehaviour;
use super::protocol::{ChatCodec, ChatProtocol};

/// Build the libp2p Swarm with Noise encryption, Yamux multiplexing,
/// relay client for NAT traversal, and Kademlia for global discovery
pub fn build_swarm(keypair: Keypair) -> Result<libp2p::Swarm<ChatBehaviour>> {
    let peer_id = keypair.public().to_peer_id();

    let swarm = SwarmBuilder::with_existing_identity(keypair)
        .with_tokio()
        .with_tcp(
            libp2p::tcp::Config::default(),
            noise::Config::new,
            yamux::Config::default,
        )?
        .with_relay_client(noise::Config::new, yamux::Config::default)?
        .with_behaviour(|key, relay_client| {
            let request_response = libp2p::request_response::Behaviour::<ChatCodec>::new(
                [(ChatProtocol, libp2p::request_response::ProtocolSupport::Full)],
                libp2p::request_response::Config::default(),
            );

            let mdns = libp2p::mdns::tokio::Behaviour::new(
                libp2p::mdns::Config::default(),
                peer_id,
            )
            .expect("mDNS should initialize");

            let identify = libp2p::identify::Behaviour::new(
                libp2p::identify::Config::new(
                    "/p2p-chat/id/1.0.0".to_string(),
                    key.public(),
                )
                .with_push_listen_addr_updates(true),
            );

            // Kademlia DHT for global peer discovery
            let mut kad_config = kad::Config::new(
                libp2p::StreamProtocol::new("/p2p-chat/kad/1.0.0"),
            );
            kad_config.set_query_timeout(Duration::from_secs(60));
            let store = kad::store::MemoryStore::new(peer_id);
            let kademlia = kad::Behaviour::with_config(peer_id, store, kad_config);

            // DCUtR for NAT hole punching
            let dcutr = libp2p::dcutr::Behaviour::new(peer_id);

            Ok(ChatBehaviour {
                request_response,
                mdns,
                identify,
                kademlia,
                relay_client,
                dcutr,
            })
        })?
        .with_swarm_config(|cfg| {
            cfg.with_idle_connection_timeout(Duration::from_secs(120))
        })
        .build();

    Ok(swarm)
}
