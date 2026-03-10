use std::collections::VecDeque;
use parking_lot::Mutex;

/// A pending message waiting to be sent/retried
#[derive(Debug, Clone)]
pub struct PendingMessage {
    pub id: String,
    pub recipient_peer_id: String,
    pub plaintext: String,
    pub created_at: i64,
    pub retry_count: u32,
    pub max_retries: u32,
}

/// Client-side retry queue for messages that failed to send
pub struct PendingQueue {
    queue: Mutex<VecDeque<PendingMessage>>,
}

impl PendingQueue {
    pub fn new() -> Self {
        Self {
            queue: Mutex::new(VecDeque::new()),
        }
    }

    pub fn enqueue(&self, msg: PendingMessage) {
        self.queue.lock().push_back(msg);
    }

    pub fn dequeue(&self) -> Option<PendingMessage> {
        self.queue.lock().pop_front()
    }

    pub fn peek(&self) -> Option<PendingMessage> {
        self.queue.lock().front().cloned()
    }

    pub fn len(&self) -> usize {
        self.queue.lock().len()
    }

    pub fn is_empty(&self) -> bool {
        self.queue.lock().is_empty()
    }

    /// Re-enqueue a message that failed, incrementing retry count
    pub fn retry(&self, mut msg: PendingMessage) -> bool {
        if msg.retry_count >= msg.max_retries {
            return false;
        }
        msg.retry_count += 1;
        self.queue.lock().push_back(msg);
        true
    }
}

impl Default for PendingQueue {
    fn default() -> Self {
        Self::new()
    }
}
