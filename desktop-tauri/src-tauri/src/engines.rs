use serde::{Deserialize, Serialize};
use std::time::Duration;

const SHARED_ENGINES_JSON: &str = include_str!("../../../shared-spec/engines.json");
const SHARED_HF_CATALOG_JSON: &str = include_str!("../../../shared-spec/hf-catalog.json");

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EngineSpec {
    pub id: String,
    pub name: String,
    pub category: String,
    pub platforms: Vec<String>,
    pub default_port: u16,
    pub health_path: String,
    pub api_dialect: String,
    pub description: String,
}

#[derive(Debug, Clone, Deserialize)]
struct SharedEnginesFile {
    engines: Vec<EngineSpec>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EngineProbeStatus {
    pub spec: EngineSpec,
    pub live: bool,
    pub base_url: String,
    pub loaded_models: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HfPresetModel {
    pub id: String,
    pub name: String,
    pub format: String,
    pub estimated_ram_gb: u64,
    pub recommended_use: String,
    pub cloud_burst_model_id: Option<String>,
}

#[derive(Debug, Clone, Deserialize)]
struct SharedHfFile {
    presets: Vec<HfPresetModel>,
}

pub fn load_engine_specs() -> Vec<EngineSpec> {
    let parsed: SharedEnginesFile =
        serde_json::from_str(SHARED_ENGINES_JSON).expect("shared-spec/engines.json must be valid JSON");
    parsed.engines
}

pub fn load_hf_presets() -> Vec<HfPresetModel> {
    let parsed: SharedHfFile = serde_json::from_str(SHARED_HF_CATALOG_JSON)
        .expect("shared-spec/hf-catalog.json must be valid JSON");
    parsed.presets
}

pub fn extract_model_ids_from_health_json(value: &serde_json::Value) -> Vec<String> {
    let mut ids = Vec::new();
    // OpenAI `/v1/models` shape
    if let Some(arr) = value.get("data").and_then(|v| v.as_array()) {
        for item in arr {
            if let Some(id) = item.get("id").and_then(|v| v.as_str()) {
                ids.push(id.to_string());
            }
        }
    }
    // Ollama `/api/tags` shape
    if let Some(arr) = value.get("models").and_then(|v| v.as_array()) {
        for item in arr {
            if let Some(name) = item.get("name").and_then(|v| v.as_str()) {
                ids.push(name.to_string());
            }
        }
    }
    ids.sort();
    ids.dedup();
    ids
}

/// Probes all loopback engines declared in `shared-spec/engines.json` concurrently with a strict 1.2s timeout.
pub async fn probe_all_local_engines() -> Vec<EngineProbeStatus> {
    let specs = load_engine_specs();
    let client = reqwest::Client::builder()
        .timeout(Duration::from_millis(1200))
        .build()
        .unwrap_or_else(|_| reqwest::Client::new());

    let mut handles = Vec::with_capacity(specs.len());
    for spec in specs {
        let http = client.clone();
        handles.push(tokio::spawn(async move {
            let base_url = format!("http://127.0.0.1:{}", spec.default_port);
            let probe_url = format!("{}{}", base_url, spec.health_path);
            let (live, loaded_models) = match http.get(&probe_url).send().await {
                Ok(resp) if resp.status().is_success() => {
                    let models = match resp.json::<serde_json::Value>().await {
                        Ok(json) => extract_model_ids_from_health_json(&json),
                        Err(_) => Vec::new(),
                    };
                    (true, models)
                }
                _ => (false, Vec::new()),
            };
            EngineProbeStatus {
                spec,
                live,
                base_url,
                loaded_models,
            }
        }));
    }

    let mut statuses = Vec::new();
    for h in handles {
        if let Ok(status) = h.await {
            statuses.push(status);
        }
    }
    statuses
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn loads_shared_engine_and_hf_catalogs() {
        let engines = load_engine_specs();
        assert!(engines.len() >= 10);
        assert!(engines.iter().any(|e| e.id == "ollama" && e.default_port == 11434));
        assert!(engines.iter().any(|e| e.id == "llama-cpp" && e.platforms.contains(&"windows".to_string())));
        assert!(engines.iter().any(|e| e.id == "comfyui" && e.category == "media"));

        let presets = load_hf_presets();
        assert!(presets.len() >= 6);
        assert!(presets.iter().any(|p| p.cloud_burst_model_id.is_some()));
    }

    #[test]
    fn extracts_openai_and_ollama_model_lists() {
        let openai = serde_json::json!({ "data": [{ "id": "qwen2.5-coder:14b" }, { "id": "llama3.3:70b" }] });
        assert_eq!(
            extract_model_ids_from_health_json(&openai),
            vec!["llama3.3:70b", "qwen2.5-coder:14b"]
        );

        let ollama = serde_json::json!({ "models": [{ "name": "deepseek-r1:32b" }] });
        assert_eq!(
            extract_model_ids_from_health_json(&ollama),
            vec!["deepseek-r1:32b"]
        );
    }
}
