use axum::{
    extract::State,
    http::{HeaderMap, StatusCode},
    routing::{get, post},
    Json, Router,
};
use rand::RngCore;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::net::SocketAddr;
use std::sync::{Arc, RwLock};
use tokio::sync::oneshot;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LocalApiKeyMeta {
    pub id: String,
    pub label: String,
    pub key_prefix: String,
    pub key_hash: String,
    pub active: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LocalApiServerStatus {
    pub running: bool,
    pub bind_address: String,
    pub port: u16,
    pub key_count: usize,
}

#[derive(Clone, Default)]
pub struct LocalApiKeyStore {
    keys: Arc<RwLock<Vec<LocalApiKeyMeta>>>,
}

impl LocalApiKeyStore {
    pub fn generate_key(&self, label: &str) -> (String, LocalApiKeyMeta) {
        let mut bytes = [0u8; 24];
        rand::rng().fill_bytes(&mut bytes);
        let plaintext = format!("maia_local_{}", hex::encode(bytes));
        let prefix = plaintext.chars().take(18).collect::<String>();
        let hash = sha256_hex(&plaintext);
        let meta = LocalApiKeyMeta {
            id: uuid::Uuid::new_v4().to_string(),
            label: label.trim().to_string(),
            key_prefix: prefix,
            key_hash: hash,
            active: true,
        };
        if let Ok(mut guard) = self.keys.write() {
            guard.push(meta.clone());
        }
        (plaintext, meta)
    }

    pub fn verify_bearer(&self, header: Option<&str>) -> bool {
        let Some(raw) = header else { return false };
        let token = raw
            .strip_prefix("Bearer ")
            .or_else(|| raw.strip_prefix("bearer "))
            .map(str::trim)
            .unwrap_or("");
        if !token.starts_with("maia_local_") {
            return false;
        }
        let hash = sha256_hex(token);
        self.keys
            .read()
            .map(|guard| guard.iter().any(|k| k.active && k.key_hash == hash))
            .unwrap_or(false)
    }

    pub fn list(&self) -> Vec<LocalApiKeyMeta> {
        self.keys.read().map(|g| g.clone()).unwrap_or_default()
    }

    pub fn revoke(&self, id: &str) -> bool {
        if let Ok(mut guard) = self.keys.write() {
            if let Some(item) = guard.iter_mut().find(|k| k.id == id) {
                item.active = false;
                return true;
            }
        }
        false
    }
}

fn sha256_hex(input: &str) -> String {
    let mut hasher = Sha256::new();
    hasher.update(input.as_bytes());
    hex::encode(hasher.finalize())
}

#[derive(Clone)]
pub struct LocalApiRouterState {
    pub keys: LocalApiKeyStore,
    pub upstream_base_url: Arc<RwLock<String>>,
}

pub fn build_local_api_router(state: LocalApiRouterState) -> Router {
    Router::new()
        .route("/health", get(handle_health))
        .route("/v1/models", get(handle_models))
        .route("/v1/chat/completions", post(handle_chat_completions))
        .with_state(state)
}

async fn handle_health() -> Json<serde_json::Value> {
    Json(serde_json::json!({
        "status": "ok",
        "server": "maiachat-desktop-local-api",
        "loopbackOnly": true
    }))
}

async fn handle_models(
    State(state): State<LocalApiRouterState>,
    headers: HeaderMap,
) -> Result<Json<serde_json::Value>, (StatusCode, Json<serde_json::Value>)> {
    let auth = headers.get("authorization").and_then(|v| v.to_str().ok());
    if !state.keys.verify_bearer(auth) {
        return Err((
            StatusCode::UNAUTHORIZED,
            Json(serde_json::json!({ "error": { "message": "Invalid or missing maia_local_ API key" } })),
        ));
    }

    let upstream = state
        .upstream_base_url
        .read()
        .map(|s| s.clone())
        .unwrap_or_else(|_| "http://127.0.0.1:11434".to_string());

    let client = reqwest::Client::new();
    let models = match client.get(format!("{}/v1/models", upstream)).send().await {
        Ok(resp) if resp.status().is_success() => resp
            .json::<serde_json::Value>()
            .await
            .unwrap_or_else(|_| serde_json::json!({ "object": "list", "data": [] })),
        _ => serde_json::json!({ "object": "list", "data": [] }),
    };

    Ok(Json(models))
}

async fn handle_chat_completions(
    State(state): State<LocalApiRouterState>,
    headers: HeaderMap,
    Json(body): Json<serde_json::Value>,
) -> Result<Json<serde_json::Value>, (StatusCode, Json<serde_json::Value>)> {
    let auth = headers.get("authorization").and_then(|v| v.to_str().ok());
    if !state.keys.verify_bearer(auth) {
        return Err((
            StatusCode::UNAUTHORIZED,
            Json(serde_json::json!({ "error": { "message": "Invalid or missing maia_local_ API key" } })),
        ));
    }

    let upstream = state
        .upstream_base_url
        .read()
        .map(|s| s.clone())
        .unwrap_or_else(|_| "http://127.0.0.1:11434".to_string());

    let client = reqwest::Client::new();
    let resp = client
        .post(format!("{}/v1/chat/completions", upstream))
        .json(&body)
        .send()
        .await
        .map_err(|e| {
            (
                StatusCode::BAD_GATEWAY,
                Json(serde_json::json!({ "error": { "message": format!("Local engine unreachable: {}", e) } })),
            )
        })?;

    let status = StatusCode::from_u16(resp.status().as_u16()).unwrap_or(StatusCode::BAD_GATEWAY);
    let payload = resp
        .json::<serde_json::Value>()
        .await
        .unwrap_or_else(|_| serde_json::json!({ "error": { "message": "Invalid upstream JSON" } }));

    if status.is_success() {
        Ok(Json(payload))
    } else {
        Err((status, Json(payload)))
    }
}

/// Strictly validates loopback-only binding (`127.0.0.1` only; rejects `0.0.0.0` or external IPs).
pub fn loopback_socket_addr(port: u16) -> SocketAddr {
    SocketAddr::from(([127, 0, 0, 1], port))
}

pub struct ManagedLocalApiServer {
    pub keys: LocalApiKeyStore,
    pub upstream_base_url: Arc<RwLock<String>>,
    shutdown_tx: Option<oneshot::Sender<()>>,
    active_port: u16,
}

impl Default for ManagedLocalApiServer {
    fn default() -> Self {
        Self {
            keys: LocalApiKeyStore::default(),
            upstream_base_url: Arc::new(RwLock::new("http://127.0.0.1:11434".to_string())),
            shutdown_tx: None,
            active_port: 11435,
        }
    }
}

impl ManagedLocalApiServer {
    pub fn status(&self) -> LocalApiServerStatus {
        LocalApiServerStatus {
            running: self.shutdown_tx.is_some(),
            bind_address: "127.0.0.1".to_string(),
            port: self.active_port,
            key_count: self.keys.list().iter().filter(|k| k.active).count(),
        }
    }

    pub async fn start(&mut self, port: u16) -> Result<LocalApiServerStatus, String> {
        if self.shutdown_tx.is_some() {
            return Ok(self.status());
        }
        let addr = loopback_socket_addr(port);
        let listener = tokio::net::TcpListener::bind(addr)
            .await
            .map_err(|e| format!("Failed to bind {}: {}", addr, e))?;

        let router = build_local_api_router(LocalApiRouterState {
            keys: self.keys.clone(),
            upstream_base_url: self.upstream_base_url.clone(),
        });

        let (tx, rx) = oneshot::channel::<()>();
        self.shutdown_tx = Some(tx);
        self.active_port = port;

        tokio::spawn(async move {
            let _ = axum::serve(listener, router)
                .with_graceful_shutdown(async {
                    let _ = rx.await;
                })
                .await;
        });

        Ok(self.status())
    }

    pub fn stop(&mut self) -> LocalApiServerStatus {
        if let Some(tx) = self.shutdown_tx.take() {
            let _ = tx.send(());
        }
        self.status()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::body::Body;
    use axum::http::Request;
    use http_body_util::BodyExt;
    use tower::ServiceExt;

    #[tokio::test]
    async fn local_api_enforces_loopback_and_scoped_bearer_keys() {
        let addr = loopback_socket_addr(11435);
        assert!(addr.ip().is_loopback());

        let store = LocalApiKeyStore::default();
        let (plaintext, meta) = store.generate_key("Cursor");
        assert!(plaintext.starts_with("maia_local_"));

        let router = build_local_api_router(LocalApiRouterState {
            keys: store.clone(),
            upstream_base_url: Arc::new(RwLock::new("http://127.0.0.1:1".to_string())),
        });

        // Health is public on loopback
        let health_res = router
            .clone()
            .oneshot(Request::builder().uri("/health").body(Body::empty()).unwrap())
            .await
            .unwrap();
        assert_eq!(health_res.status(), StatusCode::OK);

        // /v1/models rejects missing key
        let unauth = router
            .clone()
            .oneshot(Request::builder().uri("/v1/models").body(Body::empty()).unwrap())
            .await
            .unwrap();
        assert_eq!(unauth.status(), StatusCode::UNAUTHORIZED);

        // /v1/models accepts valid key
        let authed = router
            .clone()
            .oneshot(
                Request::builder()
                    .uri("/v1/models")
                    .header("authorization", format!("Bearer {}", plaintext))
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(authed.status(), StatusCode::OK);
        let bytes = authed.into_body().collect().await.unwrap().to_bytes();
        let json: serde_json::Value = serde_json::from_slice(&bytes).unwrap();
        assert_eq!(json["object"], "list");

        // Revoked key is immediately rejected
        assert!(store.revoke(&meta.id));
        let revoked = router
            .oneshot(
                Request::builder()
                    .uri("/v1/models")
                    .header("authorization", format!("Bearer {}", plaintext))
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(revoked.status(), StatusCode::UNAUTHORIZED);
    }
}
