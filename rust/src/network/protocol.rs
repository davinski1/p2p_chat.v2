use std::io;

use async_trait::async_trait;
use futures::prelude::*;
use libp2p::request_response;
use prost::Message;

use crate::messages::proto::{ChatRequest, ChatResponse};

/// Protocol identifier for our chat protocol
#[derive(Debug, Clone)]
pub struct ChatProtocol;

/// Codec that serializes/deserializes ChatRequest and ChatResponse via protobuf
#[derive(Debug, Clone, Default)]
pub struct ChatCodec;

impl AsRef<str> for ChatProtocol {
    fn as_ref(&self) -> &str {
        "/p2p-chat/1.0.0"
    }
}

#[async_trait]
impl request_response::Codec for ChatCodec {
    type Protocol = ChatProtocol;
    type Request = ChatRequest;
    type Response = ChatResponse;

    async fn read_request<T>(
        &mut self,
        _protocol: &Self::Protocol,
        io: &mut T,
    ) -> io::Result<Self::Request>
    where
        T: AsyncRead + Unpin + Send,
    {
        let mut buf = Vec::new();
        io.take(1024 * 1024 * 10).read_to_end(&mut buf).await?;
        ChatRequest::decode(buf.as_slice())
            .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e))
    }

    async fn read_response<T>(
        &mut self,
        _protocol: &Self::Protocol,
        io: &mut T,
    ) -> io::Result<Self::Response>
    where
        T: AsyncRead + Unpin + Send,
    {
        let mut buf = Vec::new();
        io.take(1024 * 1024 * 10).read_to_end(&mut buf).await?;
        ChatResponse::decode(buf.as_slice())
            .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e))
    }

    async fn write_request<T>(
        &mut self,
        _protocol: &Self::Protocol,
        io: &mut T,
        req: Self::Request,
    ) -> io::Result<()>
    where
        T: AsyncWrite + Unpin + Send,
    {
        let buf = req.encode_to_vec();
        io.write_all(&buf).await?;
        io.close().await?;
        Ok(())
    }

    async fn write_response<T>(
        &mut self,
        _protocol: &Self::Protocol,
        io: &mut T,
        res: Self::Response,
    ) -> io::Result<()>
    where
        T: AsyncWrite + Unpin + Send,
    {
        let buf = res.encode_to_vec();
        io.write_all(&buf).await?;
        io.close().await?;
        Ok(())
    }
}
