use serde::{Deserialize, Serialize};
use std::time::Duration;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CloudWalletSnapshot {
    pub plan_tier: String,
    pub plan_status: String,
    pub balance_credits: f64,
    pub balance_usd: f64,
    pub uncensored_unlocked: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatMessageInput {
    pub role: String,
    pub content: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChatCompletionOutput {
    pub content: String,
    pub model: String,
    pub credits_charged: Option<f64>,
    pub credits_remaining: Option<f64>,
}

/// Validates a MaiaChat Cloud or loopback local inference base URL.
/// Enforces HTTPS for remote servers; allows plain HTTP strictly on localhost / 127.0.0.1.
pub fn validate_inference_base_url(raw: &str) -> Result<String, String> {
    let trimmed = raw.trim().trim_end_matches('/');
    if trimmed.starts_with("https://") {
        return Ok(trimmed.to_string());
    }
    if trimmed.starts_with("http://127.0.0.1") || trimmed.starts_with("http://localhost") {
        return Ok(trimmed.to_string());
    }
    Err("Remote inference endpoints must use https:// (plain http:// is allowed on loopback only).".to_string())
}

pub async fn fetch_cloud_models(server_origin: &str) -> Result<serde_json::Value, String> {
    let origin = validate_inference_base_url(server_origin)?;
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(10))
        .build()
        .map_err(|e| e.to_string())?;
    let resp = client
        .get(format!("{}/api/v1/models", origin))
        .send()
        .await
        .map_err(|e| format!("Failed to fetch MaiaChat Cloud models: {}", e))?;
    if !resp.status().is_success() {
        return Err(format!("Cloud catalog returned HTTP {}", resp.status()));
    }
    resp.json::<serde_json::Value>()
        .await
        .map_err(|e| e.to_string())
}

pub async fn fetch_cloud_wallet(
    server_origin: &str,
    api_key: &str,
) -> Result<CloudWalletSnapshot, String> {
    let origin = validate_inference_base_url(server_origin)?;
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(10))
        .build()
        .map_err(|e| e.to_string())?;
    let resp = client
        .get(format!("{}/api/billing/wallet", origin))
        .header("Authorization", format!("Bearer {}", api_key.trim()))
        .send()
        .await
        .map_err(|e| format!("Failed to fetch wallet: {}", e))?;
    if !resp.status().is_success() {
        return Err(format!("Wallet endpoint returned HTTP {}", resp.status()));
    }
    let body = resp
        .json::<serde_json::Value>()
        .await
        .map_err(|e| e.to_string())?;
    let w = body
        .get("wallet")
        .ok_or_else(|| "Malformed wallet response".to_string())?;
    Ok(CloudWalletSnapshot {
        plan_tier: w["planTier"].as_str().unwrap_or("free").to_string(),
        plan_status: w["planStatus"].as_str().unwrap_or("inactive").to_string(),
        balance_credits: w["balanceCredits"].as_f64().unwrap_or(0.0),
        balance_usd: w["balanceUsd"].as_f64().unwrap_or(0.0),
        uncensored_unlocked: w["uncensoredUnlocked"].as_bool().unwrap_or(false),
    })
}

pub async fn run_openai_chat_completion(
    endpoint_base_url: &str,
    api_key: Option<&str>,
    model: &str,
    messages: Vec<ChatMessageInput>,
) -> Result<ChatCompletionOutput, String> {
    let base = validate_inference_base_url(endpoint_base_url)?;
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(120))
        .build()
        .map_err(|e| e.to_string())?;

    let mut req = client
        .post(format!("{}/chat/completions", base))
        .json(&serde_json::json!({
            "model": model,
            "messages": messages,
            "stream": false
        }));
    if let Some(key) = api_key.map(str::trim).filter(|k| !k.is_empty()) {
        req = req.header("Authorization", format!("Bearer {}", key));
    }

    let resp = req
        .send()
        .await
        .map_err(|e| format!("Inference request failed: {}", e))?;
    let status = resp.status();
    let payload = resp
        .json::<serde_json::Value>()
        .await
        .map_err(|e| format!("Invalid inference JSON: {}", e))?;

    if !status.is_success() {
        let msg = payload["error"]["message"]
            .as_str()
            .unwrap_or("Inference provider error");
        return Err(format!("HTTP {}: {}", status.as_u16(), msg));
    }

    let content = payload["choices"][0]["message"]["content"]
        .as_str()
        .unwrap_or("")
        .to_string();
    let credits_charged = payload["maiachat_billing"]["credits_charged"].as_f64();
    let credits_remaining = payload["maiachat_billing"]["credits_remaining"].as_f64();

    Ok(ChatCompletionOutput {
        content,
        model: payload["model"].as_str().unwrap_or(model).to_string(),
        credits_charged,
        credits_remaining,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn enforces_https_on_remote_and_allows_loopback_http() {
        assert_eq!(
            validate_inference_base_url("https://maiachat.com/api/v1/").unwrap(),
            "https://maiachat.com/api/v1"
        );
        assert_eq!(
            validate_inference_base_url("http://127.0.0.1:11434/v1").unwrap(),
            "http://127.0.0.1:11434/v1"
        );
        assert!(validate_inference_base_url("http://evil.example/v1").is_err());
    }
}
