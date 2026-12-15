//! gadgetnet: the phone's peer-to-peer link for gadgets, over iroh.
//!
//! One `NetNode` per app. A gadget joins rooms (gossip topics); every message
//! is signed by the sender's key, so receivers know who sent it, and carries a
//! nonce, since gossip drops repeats of the same bytes.
//!
//! Wire format of a message: author (32) | nonce (8) | signature (64) | payload.
//! The signature covers topic | nonce | payload.

use std::{
    net::{Ipv4Addr, SocketAddrV4},
    sync::{Arc, LazyLock, Mutex},
};

use bytes::Bytes;
use iroh::{
    address_lookup::memory::MemoryLookup, endpoint::presets, Endpoint, EndpointAddr, PublicKey,
    RelayMode, RelayUrl, SecretKey, Signature,
};
use iroh_gossip::{Event, Gossip, GossipSender, TopicId, ALPN};
use n0_future::StreamExt;
use tokio::runtime::Runtime;

uniffi::setup_scaffolding!();

static RT: LazyLock<Runtime> = LazyLock::new(|| {
    tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .thread_name("gadgetnet")
        .enable_all()
        .build()
        .expect("tokio runtime")
});

const HEADER: usize = 32 + 8 + 64;

#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum NetError {
    #[error("{0}")]
    Failed(String),
}

fn fail(e: impl std::fmt::Display) -> NetError {
    NetError::Failed(e.to_string())
}

/// Runs a future on our runtime and awaits it from any executor (Swift's).
async fn on_rt<T: Send + 'static>(
    fut: impl std::future::Future<Output = Result<T, NetError>> + Send + 'static,
) -> Result<T, NetError> {
    RT.spawn(fut).await.map_err(fail)?
}

/// Things that happen in a room, delivered on a background thread.
#[uniffi::export(with_foreign)]
pub trait RoomListener: Send + Sync {
    /// "joined" | "peerUp" | "peerDown" | "message" | "lagged" | "closed".
    /// `peer` is an endpoint id (z32); `data` is the payload for "message".
    fn on_event(&self, kind: String, peer: String, data: Vec<u8>);
}

#[derive(uniffi::Record)]
pub struct NodeOptions {
    /// 32 bytes to keep the same identity across launches; empty for a new one.
    pub secret: Vec<u8>,
    /// "default" (n0's public relays), "disabled", or a relay URL.
    pub relay: String,
    /// Only use our own address book (no n0 DNS lookup); for tests on one machine.
    pub local_only: bool,
}

#[derive(uniffi::Object)]
pub struct NetNode {
    endpoint: Endpoint,
    gossip: Gossip,
    router: iroh::protocol::Router,
    lookup: MemoryLookup,
}

#[uniffi::export]
impl NetNode {
    #[uniffi::constructor]
    pub async fn new(options: NodeOptions) -> Result<Arc<Self>, NetError> {
        on_rt(async move {
            let secret = if options.secret.len() == 32 {
                let bytes: [u8; 32] = options.secret.as_slice().try_into().unwrap();
                SecretKey::from_bytes(&bytes)
            } else {
                SecretKey::generate()
            };
            let relay = match options.relay.as_str() {
                "default" | "" => RelayMode::Default,
                "disabled" => RelayMode::Disabled,
                url => RelayMode::Custom(url.parse::<RelayUrl>().map_err(fail)?.into()),
            };
            let lookup = MemoryLookup::new();
            let builder = if options.local_only {
                Endpoint::builder(presets::Minimal)
            } else {
                Endpoint::builder(presets::N0)
            };
            let endpoint = builder
                .secret_key(secret)
                .address_lookup(lookup.clone())
                .relay_mode(relay)
                .bind_addr(SocketAddrV4::new(Ipv4Addr::UNSPECIFIED, 0))
                .map_err(fail)?
                .bind()
                .await
                .map_err(fail)?;
            let gossip = Gossip::builder().spawn(endpoint.clone());
            let router = iroh::protocol::Router::builder(endpoint.clone())
                .accept(ALPN, gossip.clone())
                .spawn();
            Ok(Arc::new(NetNode { endpoint, gossip, router, lookup }))
        })
        .await
    }

    /// Our endpoint id (z32).
    pub fn id(&self) -> String {
        self.endpoint.id().to_z32()
    }

    /// Our secret key, to keep the same identity next launch.
    pub fn secret(&self) -> Vec<u8> {
        self.endpoint.secret_key().to_bytes().to_vec()
    }

    /// Our address (JSON) for an invite. Waits up to `wait_ms` for a home relay.
    pub async fn addr(&self, wait_ms: u64) -> String {
        let endpoint = self.endpoint.clone();
        let addr = RT
            .spawn(async move {
                let _ = tokio::time::timeout(
                    std::time::Duration::from_millis(wait_ms),
                    endpoint.online(),
                )
                .await;
                endpoint.addr()
            })
            .await
            .unwrap_or_else(|_| self.endpoint.addr());
        serde_json::to_string(&addr).unwrap_or_default()
    }

    /// Joins a room. `topic` is 32 bytes; `peers` are addresses (JSON) from an
    /// invite. Returns at once; "joined" and "peerUp" events follow.
    pub async fn join(
        &self,
        topic: Vec<u8>,
        peers: Vec<String>,
        listener: Arc<dyn RoomListener>,
    ) -> Result<Arc<Room>, NetError> {
        let topic: [u8; 32] = topic.as_slice().try_into().map_err(|_| fail("a topic is 32 bytes"))?;
        let mut ids = Vec::new();
        for peer in peers {
            let addr: EndpointAddr = serde_json::from_str(&peer).map_err(fail)?;
            if addr.id == self.endpoint.id() {
                continue;
            }
            ids.push(addr.id);
            self.lookup.add_endpoint_info(addr);
        }
        let gossip = self.gossip.clone();
        let secret = self.endpoint.secret_key().clone();
        on_rt(async move {
            let sub = gossip.subscribe(TopicId::from_bytes(topic), ids).await.map_err(fail)?;
            let (sender, mut receiver) = sub.split();
            let task = tokio::spawn(async move {
                let mut joined = false;
                while let Some(event) = receiver.next().await {
                    let Ok(event) = event else { break };
                    if !joined && receiver.is_joined() {
                        joined = true;
                        listener.on_event("joined".into(), String::new(), Vec::new());
                    }
                    match event {
                        Event::NeighborUp(id) => listener.on_event("peerUp".into(), id.to_z32(), Vec::new()),
                        Event::NeighborDown(id) => listener.on_event("peerDown".into(), id.to_z32(), Vec::new()),
                        Event::Received(message) => {
                            if let Some((author, payload)) = open(&topic, &message.content) {
                                listener.on_event("message".into(), author.to_z32(), payload.to_vec());
                            }
                        }
                        Event::Lagged => listener.on_event("lagged".into(), String::new(), Vec::new()),
                        _ => {}
                    }
                }
                listener.on_event("closed".into(), String::new(), Vec::new());
            });
            Ok(Arc::new(Room {
                topic,
                secret,
                sender,
                task: Mutex::new(Some(task)),
            }))
        })
        .await
    }

    /// Adds addresses (JSON) for peers we learn about later.
    pub fn add_peer(&self, addr: String) -> Result<String, NetError> {
        let addr: EndpointAddr = serde_json::from_str(&addr).map_err(fail)?;
        let id = addr.id.to_z32();
        self.lookup.add_endpoint_info(addr);
        Ok(id)
    }

    pub async fn shutdown(&self) {
        let router = self.router.clone();
        let _ = RT.spawn(async move { router.shutdown().await }).await;
    }
}

#[derive(uniffi::Object)]
pub struct Room {
    topic: [u8; 32],
    secret: SecretKey,
    sender: GossipSender,
    task: Mutex<Option<tokio::task::JoinHandle<()>>>,
}

#[uniffi::export]
impl Room {
    /// Sends to everyone in the room (best effort; up to about 3.9 KB).
    pub async fn broadcast(&self, data: Vec<u8>) -> Result<(), NetError> {
        let sealed = seal(&self.secret, &self.topic, &data);
        let sender = self.sender.clone();
        on_rt(async move { sender.broadcast(sealed).await.map_err(fail) }).await
    }

    /// Sends only to direct neighbors (cheaper, for frequent updates like cursors).
    pub async fn broadcast_neighbors(&self, data: Vec<u8>) -> Result<(), NetError> {
        let sealed = seal(&self.secret, &self.topic, &data);
        let sender = self.sender.clone();
        on_rt(async move { sender.broadcast_neighbors(sealed).await.map_err(fail) }).await
    }

    /// Asks to connect to more peers by id (z32), whose addresses were added.
    pub async fn join_peers(&self, ids: Vec<String>) -> Result<(), NetError> {
        let ids = ids
            .iter()
            .map(|id| PublicKey::from_z32(id).map_err(fail))
            .collect::<Result<Vec<_>, _>>()?;
        let sender = self.sender.clone();
        on_rt(async move { sender.join_peers(ids).await.map_err(fail) }).await
    }

    pub fn max_size(&self) -> u64 {
        (self.sender.max_content_size().saturating_sub(HEADER)) as u64
    }

    pub fn leave(&self) {
        if let Some(task) = self.task.lock().unwrap().take() {
            task.abort();
        }
    }
}

impl Drop for Room {
    fn drop(&mut self) {
        self.leave();
    }
}

fn signed_bytes(topic: &[u8; 32], nonce: &[u8], payload: &[u8]) -> Vec<u8> {
    let mut msg = Vec::with_capacity(40 + payload.len());
    msg.extend_from_slice(topic);
    msg.extend_from_slice(nonce);
    msg.extend_from_slice(payload);
    msg
}

fn seal(secret: &SecretKey, topic: &[u8; 32], payload: &[u8]) -> Bytes {
    let nonce: [u8; 8] = rand::random();
    let signature = secret.sign(&signed_bytes(topic, &nonce, payload));
    let mut out = Vec::with_capacity(HEADER + payload.len());
    out.extend_from_slice(secret.public().as_bytes());
    out.extend_from_slice(&nonce);
    out.extend_from_slice(&signature.to_bytes());
    out.extend_from_slice(payload);
    out.into()
}

fn open<'a>(topic: &[u8; 32], content: &'a [u8]) -> Option<(PublicKey, &'a [u8])> {
    if content.len() < HEADER {
        return None;
    }
    let author = PublicKey::from_bytes(content[..32].try_into().ok()?).ok()?;
    let nonce = &content[32..40];
    let signature = Signature::from_bytes(content[40..HEADER].try_into().ok()?);
    let payload = &content[HEADER..];
    author.verify(&signed_bytes(topic, nonce, payload), &signature).ok()?;
    Some((author, payload))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::mpsc;

    struct Collect(Mutex<mpsc::Sender<(String, String, Vec<u8>)>>);
    impl RoomListener for Collect {
        fn on_event(&self, kind: String, peer: String, data: Vec<u8>) {
            let _ = self.0.lock().unwrap().send((kind, peer, data));
        }
    }

    #[test]
    fn seal_and_open() {
        let key = SecretKey::generate();
        let topic = [7u8; 32];
        let sealed = seal(&key, &topic, b"hi");
        let (author, payload) = open(&topic, &sealed).unwrap();
        assert_eq!(author, key.public());
        assert_eq!(payload, b"hi");
        assert!(open(&[8u8; 32], &sealed).is_none(), "another room's message is rejected");
        let mut forged = sealed.to_vec();
        *forged.last_mut().unwrap() = b'!';
        assert!(open(&topic, &forged).is_none(), "a changed payload is rejected");
    }

    #[test]
    fn two_nodes_talk_without_relays() {
        let options = || NodeOptions { secret: vec![], relay: "disabled".into(), local_only: true };
        let a = futures_lite_block(NetNode::new(options())).unwrap();
        let b = futures_lite_block(NetNode::new(options())).unwrap();
        let topic = vec![1u8; 32];
        let (atx, arx) = mpsc::channel();
        let (btx, brx) = mpsc::channel();
        let room_a = futures_lite_block(a.join(topic.clone(), vec![], Arc::new(Collect(Mutex::new(atx))))).unwrap();
        let invite = futures_lite_block(a.addr(0));
        let room_b = futures_lite_block(b.join(topic, vec![invite], Arc::new(Collect(Mutex::new(btx))))).unwrap();
        let wait = |rx: &mpsc::Receiver<(String, String, Vec<u8>)>, kind: &str| loop {
            let event = rx.recv_timeout(std::time::Duration::from_secs(10)).expect(kind);
            if event.0 == kind {
                return event;
            }
        };
        assert_eq!(wait(&brx, "peerUp").1, a.id());
        wait(&arx, "peerUp");
        futures_lite_block(room_b.broadcast(b"hello".to_vec())).unwrap();
        let (_, from, data) = wait(&arx, "message");
        assert_eq!(from, b.id());
        assert_eq!(data, b"hello");
        futures_lite_block(room_a.broadcast(b"back".to_vec())).unwrap();
        assert_eq!(wait(&brx, "message").2, b"back");
        room_a.leave();
        futures_lite_block(a.shutdown());
        futures_lite_block(b.shutdown());
    }

    fn futures_lite_block<T>(f: impl std::future::Future<Output = T>) -> T {
        tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap().block_on(f)
    }
}
