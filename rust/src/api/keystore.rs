use std::collections::HashMap;
use parking_lot::Mutex;
use x25519_dalek::{PublicKey, StaticSecret};

use super::crypto::X25519Keypair;

/// Stores X25519 keys for E2E encryption.
/// Our own keypair + known peer public keys.
pub struct Keystore {
    /// Our X25519 keypair (generated once on first use)
    our_keypair: Mutex<Option<X25519Keypair>>,
    /// Map of peer_id -> their X25519 public key
    peer_keys: Mutex<HashMap<String, PublicKey>>,
}

impl Keystore {
    pub fn new() -> Self {
        Self {
            our_keypair: Mutex::new(None),
            peer_keys: Mutex::new(HashMap::new()),
        }
    }

    /// Get or generate our X25519 keypair
    pub fn get_or_create_keypair(&self) -> (StaticSecret, PublicKey) {
        let mut guard = self.our_keypair.lock();
        if guard.is_none() {
            *guard = Some(X25519Keypair::generate());
        }
        let kp = guard.as_ref().unwrap();
        // Clone the secret by re-reading bytes (StaticSecret doesn't impl Clone)
        let secret_bytes = kp.secret.to_bytes();
        let secret = StaticSecret::from(secret_bytes);
        let public = kp.public;
        (secret, public)
    }

    /// Get our public key bytes (32 bytes)
    pub fn our_public_key_bytes(&self) -> [u8; 32] {
        let (_, public) = self.get_or_create_keypair();
        public.to_bytes()
    }

    /// Store a peer's X25519 public key
    pub fn store_peer_key(&self, peer_id: &str, public_key: &[u8; 32]) {
        let pk = PublicKey::from(*public_key);
        self.peer_keys.lock().insert(peer_id.to_string(), pk);
    }

    /// Get a peer's stored public key
    pub fn get_peer_key(&self, peer_id: &str) -> Option<PublicKey> {
        self.peer_keys.lock().get(peer_id).copied()
    }

    /// Check if we have a peer's key (key exchange completed)
    pub fn has_peer_key(&self, peer_id: &str) -> bool {
        self.peer_keys.lock().contains_key(peer_id)
    }
}

impl Default for Keystore {
    fn default() -> Self {
        Self::new()
    }
}
