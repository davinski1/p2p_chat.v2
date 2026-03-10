use libp2p::{dcutr, identify, kad, mdns, relay, request_response, swarm::NetworkBehaviour};

use super::protocol::ChatCodec;

/// Composed network behaviour for the chat app
#[derive(NetworkBehaviour)]
#[behaviour(to_swarm = "ChatBehaviourEvent")]
pub struct ChatBehaviour {
    /// Request-response for 1:1 chat messages
    pub request_response: request_response::Behaviour<ChatCodec>,
    /// mDNS for LAN peer discovery
    pub mdns: mdns::tokio::Behaviour,
    /// Identify protocol for peer info exchange
    pub identify: identify::Behaviour,
    /// Kademlia DHT for global peer discovery
    pub kademlia: kad::Behaviour<kad::store::MemoryStore>,
    /// Relay client for NAT traversal
    pub relay_client: relay::client::Behaviour,
    /// DCUtR for direct connection upgrade through relay
    pub dcutr: dcutr::Behaviour,
}

/// Events emitted by our composed behaviour
#[derive(Debug)]
pub enum ChatBehaviourEvent {
    RequestResponse(request_response::Event<
        crate::messages::proto::ChatRequest,
        crate::messages::proto::ChatResponse,
    >),
    Mdns(mdns::Event),
    Identify(identify::Event),
    Kademlia(kad::Event),
    RelayClient(relay::client::Event),
    Dcutr(dcutr::Event),
}

impl From<request_response::Event<crate::messages::proto::ChatRequest, crate::messages::proto::ChatResponse>>
    for ChatBehaviourEvent
{
    fn from(
        e: request_response::Event<
            crate::messages::proto::ChatRequest,
            crate::messages::proto::ChatResponse,
        >,
    ) -> Self {
        ChatBehaviourEvent::RequestResponse(e)
    }
}

impl From<mdns::Event> for ChatBehaviourEvent {
    fn from(e: mdns::Event) -> Self {
        ChatBehaviourEvent::Mdns(e)
    }
}

impl From<identify::Event> for ChatBehaviourEvent {
    fn from(e: identify::Event) -> Self {
        ChatBehaviourEvent::Identify(e)
    }
}

impl From<kad::Event> for ChatBehaviourEvent {
    fn from(e: kad::Event) -> Self {
        ChatBehaviourEvent::Kademlia(e)
    }
}

impl From<relay::client::Event> for ChatBehaviourEvent {
    fn from(e: relay::client::Event) -> Self {
        ChatBehaviourEvent::RelayClient(e)
    }
}

impl From<dcutr::Event> for ChatBehaviourEvent {
    fn from(e: dcutr::Event) -> Self {
        ChatBehaviourEvent::Dcutr(e)
    }
}
