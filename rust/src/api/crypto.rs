use anyhow::{Context, Result};
use chacha20poly1305::{
    aead::{Aead, KeyInit},
    XChaCha20Poly1305, XNonce,
};
use hkdf::Hkdf;
use rand::rngs::OsRng;
use sha2::Sha256;
use x25519_dalek::{PublicKey, StaticSecret};

/// X25519 keypair for key exchange
pub struct X25519Keypair {
    pub secret: StaticSecret,
    pub public: PublicKey,
}

impl X25519Keypair {
    pub fn generate() -> Self {
        let secret = StaticSecret::random_from_rng(OsRng);
        let public = PublicKey::from(&secret);
        Self { secret, public }
    }
}

/// Derive a symmetric key from shared secret using HKDF
fn derive_key(shared_secret: &[u8; 32]) -> [u8; 32] {
    let hk = Hkdf::<Sha256>::new(Some(b"p2p_chat_v1"), shared_secret);
    let mut key = [0u8; 32];
    hk.expand(b"message_encryption", &mut key)
        .expect("HKDF expand should not fail with 32-byte output");
    key
}

/// Encrypt a plaintext message using XChaCha20-Poly1305
pub fn encrypt_message(
    our_secret: &StaticSecret,
    their_public: &PublicKey,
    plaintext: &[u8],
) -> Result<(Vec<u8>, [u8; 24])> {
    let shared = our_secret.diffie_hellman(their_public);
    let key = derive_key(shared.as_bytes());

    let cipher = XChaCha20Poly1305::new_from_slice(&key)
        .context("Failed to create cipher")?;

    let mut nonce_bytes = [0u8; 24];
    rand::Rng::fill(&mut OsRng, &mut nonce_bytes);
    let nonce = XNonce::from_slice(&nonce_bytes);

    let ciphertext = cipher
        .encrypt(nonce, plaintext)
        .map_err(|e| anyhow::anyhow!("Encryption failed: {}", e))?;

    Ok((ciphertext, nonce_bytes))
}

/// Decrypt a message using XChaCha20-Poly1305
pub fn decrypt_message(
    our_secret: &StaticSecret,
    their_public: &PublicKey,
    ciphertext: &[u8],
    nonce: &[u8; 24],
) -> Result<Vec<u8>> {
    let shared = our_secret.diffie_hellman(their_public);
    let key = derive_key(shared.as_bytes());

    let cipher = XChaCha20Poly1305::new_from_slice(&key)
        .context("Failed to create cipher")?;

    let xnonce = XNonce::from_slice(nonce);

    let plaintext = cipher
        .decrypt(xnonce, ciphertext)
        .map_err(|e| anyhow::anyhow!("Decryption failed: {}", e))?;

    Ok(plaintext)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_encrypt_decrypt_roundtrip() {
        let alice = X25519Keypair::generate();
        let bob = X25519Keypair::generate();

        let plaintext = b"Hello, Bob! This is a secret message.";

        let (ciphertext, nonce) =
            encrypt_message(&alice.secret, &bob.public, plaintext).unwrap();

        let decrypted =
            decrypt_message(&bob.secret, &alice.public, &ciphertext, &nonce).unwrap();

        assert_eq!(plaintext.as_slice(), decrypted.as_slice());
    }

    #[test]
    fn test_wrong_key_fails() {
        let alice = X25519Keypair::generate();
        let bob = X25519Keypair::generate();
        let eve = X25519Keypair::generate();

        let plaintext = b"Secret";
        let (ciphertext, nonce) =
            encrypt_message(&alice.secret, &bob.public, plaintext).unwrap();

        // Eve tries to decrypt with her key — should fail
        let result = decrypt_message(&eve.secret, &alice.public, &ciphertext, &nonce);
        assert!(result.is_err());
    }
}
