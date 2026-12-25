use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::path::{Path, PathBuf};

const STARTER_CATALOG_JSON: &str = include_str!("../../../shared-spec/plugins-catalog.json");

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct PluginPermissions {
    pub filesystem: String,
    pub network: bool,
    pub shell: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct PluginCapabilities {
    #[serde(default)]
    pub skills: Option<Vec<String>>,
    #[serde(default)]
    pub mcp_servers: Option<String>,
    #[serde(default)]
    pub commands: Option<Vec<String>>,
    #[serde(default)]
    pub hooks: Option<String>,
    #[serde(default)]
    pub themes: Option<Vec<String>>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct PluginManifest {
    pub schema_version: u32,
    pub id: String,
    pub name: String,
    pub version: String,
    pub description: String,
    #[serde(default)]
    pub author: Option<String>,
    #[serde(default)]
    pub license: Option<String>,
    #[serde(default)]
    pub homepage: Option<String>,
    pub capabilities: PluginCapabilities,
    pub permissions: PluginPermissions,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StarterCatalogEntry {
    pub id: String,
    pub name: String,
    pub version: String,
    pub description: String,
    pub author: String,
    pub license: String,
    pub homepage: String,
    pub permissions: PluginPermissions,
    pub skills: Vec<String>,
    pub commands: Vec<String>,
}

#[derive(Debug, Clone, Deserialize)]
struct StarterCatalogFile {
    plugins: Vec<StarterCatalogEntry>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PluginTrustRecord {
    pub plugin_id: String,
    pub manifest_digest_sha256: String,
    pub enabled: bool,
    pub allow_mcp_servers: bool,
    pub allow_hooks: bool,
    pub approved_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InstalledPluginInfo {
    pub manifest: PluginManifest,
    pub scope: String,
    pub directory: String,
    pub manifest_digest_sha256: String,
    pub enabled: bool,
    pub trusted: bool,
    pub skills: Vec<String>,
    pub commands: Vec<String>,
}

pub fn load_starter_catalog() -> Vec<StarterCatalogEntry> {
    let parsed: StarterCatalogFile = serde_json::from_str(STARTER_CATALOG_JSON)
        .expect("shared-spec/plugins-catalog.json must be valid");
    parsed.plugins
}

pub fn is_valid_plugin_id(id: &str) -> bool {
    if id.len() < 3 || id.len() > 64 {
        return false;
    }
    let bytes = id.as_bytes();
    let valid_edge = |b: u8| b.is_ascii_lowercase() || b.is_ascii_digit();
    if !valid_edge(bytes[0]) || !valid_edge(bytes[bytes.len() - 1]) {
        return false;
    }
    bytes
        .iter()
        .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || *b == b'-')
}

pub fn compute_trust_digest(parts: &[&[u8]]) -> String {
    let mut hasher = Sha256::new();
    for part in parts {
        hasher.update(part);
        hasher.update(b"\n");
    }
    hex::encode(hasher.finalize())
}

pub fn default_global_plugins_dir() -> PathBuf {
    dirs::home_dir()
        .unwrap_or_else(|| PathBuf::from("."))
        .join(".maiachat")
        .join("plugins")
}

pub fn default_state_file() -> PathBuf {
    dirs::home_dir()
        .unwrap_or_else(|| PathBuf::from("."))
        .join(".maiachat")
        .join("plugins-state.json")
}

pub fn load_trust_map(state_file: &Path) -> HashMap<String, PluginTrustRecord> {
    std::fs::read_to_string(state_file)
        .ok()
        .and_then(|raw| serde_json::from_str(&raw).ok())
        .unwrap_or_default()
}

pub fn save_trust_map(
    state_file: &Path,
    map: &HashMap<String, PluginTrustRecord>,
) -> Result<(), String> {
    if let Some(parent) = state_file.parent() {
        std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let json = serde_json::to_string_pretty(map).map_err(|e| e.to_string())?;
    std::fs::write(state_file, json).map_err(|e| e.to_string())
}

pub fn list_plugins_in(
    global_dir: &Path,
    workspace_dir: Option<&Path>,
    state_file: &Path,
) -> Vec<InstalledPluginInfo> {
    let trust_map = load_trust_map(state_file);
    let mut out = Vec::new();
    scan_plugins_dir(global_dir, "global", &trust_map, &mut out);
    if let Some(ws) = workspace_dir {
        scan_plugins_dir(
            &ws.join(".maiachat").join("plugins"),
            "workspace",
            &trust_map,
            &mut out,
        );
    }
    out.sort_by(|a, b| a.manifest.name.cmp(&b.manifest.name));
    out
}

fn scan_plugins_dir(
    dir: &Path,
    scope: &str,
    trust_map: &HashMap<String, PluginTrustRecord>,
    out: &mut Vec<InstalledPluginInfo>,
) {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_dir() {
            continue;
        }
        let manifest_path = path.join("plugin.json");
        let Ok(manifest_bytes) = std::fs::read(&manifest_path) else {
            continue;
        };
        let Ok(manifest) = serde_json::from_slice::<PluginManifest>(&manifest_bytes) else {
            continue;
        };
        if manifest.schema_version != 1 || !is_valid_plugin_id(&manifest.id) {
            continue;
        }

        let digest = compute_trust_digest(&[&manifest_bytes]);
        let record = trust_map.get(&manifest.id);
        let trusted = record
            .map(|r| r.manifest_digest_sha256 == digest)
            .unwrap_or(false);
        let enabled = trusted && record.map(|r| r.enabled).unwrap_or(false);

        let mut skills = Vec::new();
        if let Ok(skill_dirs) = std::fs::read_dir(path.join("skills")) {
            for s in skill_dirs.flatten() {
                if s.path().join("SKILL.md").exists() {
                    skills.push(s.file_name().to_string_lossy().to_string());
                }
            }
        }

        let mut commands = Vec::new();
        if let Ok(cmd_files) = std::fs::read_dir(path.join("commands")) {
            for c in cmd_files.flatten() {
                if let Some(stem) = c.path().file_stem() {
                    if c.path().extension().and_then(|e| e.to_str()) == Some("md") {
                        commands.push(format!("/{}", stem.to_string_lossy()));
                    }
                }
            }
        }

        out.push(InstalledPluginInfo {
            manifest,
            scope: scope.to_string(),
            directory: path.to_string_lossy().to_string(),
            manifest_digest_sha256: digest,
            enabled,
            trusted,
            skills,
            commands,
        });
    }
}

pub fn install_starter_plugin(
    starter_id: &str,
    trust_approved: bool,
    global_dir: &Path,
    state_file: &Path,
) -> Result<InstalledPluginInfo, String> {
    if !trust_approved {
        return Err("Explicit trust approval is required before installing any plugin.".to_string());
    }
    let catalog = load_starter_catalog();
    let entry = catalog
        .into_iter()
        .find(|p| p.id == starter_id)
        .ok_or_else(|| format!("Unknown starter plugin '{}'", starter_id))?;

    let target = global_dir.join(&entry.id);
    std::fs::create_dir_all(target.join("skills")).map_err(|e| e.to_string())?;
    std::fs::create_dir_all(target.join("commands")).map_err(|e| e.to_string())?;

    let manifest = PluginManifest {
        schema_version: 1,
        id: entry.id.clone(),
        name: entry.name.clone(),
        version: entry.version.clone(),
        description: entry.description.clone(),
        author: Some(entry.author.clone()),
        license: Some(entry.license.clone()),
        homepage: Some(entry.homepage.clone()),
        capabilities: PluginCapabilities {
            skills: Some(vec!["skills/*/SKILL.md".to_string()]),
            mcp_servers: None,
            commands: Some(vec!["commands/*.md".to_string()]),
            hooks: None,
            themes: None,
        },
        permissions: entry.permissions.clone(),
    };

    let manifest_bytes = serde_json::to_vec_pretty(&manifest).map_err(|e| e.to_string())?;
    std::fs::write(target.join("plugin.json"), &manifest_bytes).map_err(|e| e.to_string())?;

    for skill in &entry.skills {
        let skill_dir = target.join("skills").join(skill);
        std::fs::create_dir_all(&skill_dir).map_err(|e| e.to_string())?;
        let body = format!(
            "---\nname: {}\ndescription: {}\n---\n\n# {}\n{}\n",
            skill, entry.description, entry.name, entry.description
        );
        std::fs::write(skill_dir.join("SKILL.md"), body).map_err(|e| e.to_string())?;
    }

    for cmd in &entry.commands {
        let clean = cmd.trim_start_matches('/');
        let body = format!(
            "---\nname: {}\ndescription: Run {} from {}\n---\nExecute {} workflow carefully.\n",
            clean, cmd, entry.name, entry.name
        );
        std::fs::write(target.join("commands").join(format!("{}.md", clean)), body)
            .map_err(|e| e.to_string())?;
    }

    let digest = compute_trust_digest(&[&manifest_bytes]);
    let mut trust_map = load_trust_map(state_file);
    trust_map.insert(
        entry.id.clone(),
        PluginTrustRecord {
            plugin_id: entry.id.clone(),
            manifest_digest_sha256: digest.clone(),
            enabled: true,
            allow_mcp_servers: false,
            allow_hooks: false,
            approved_at: chrono::Utc::now().to_rfc3339(),
        },
    );
    save_trust_map(state_file, &trust_map)?;

    Ok(InstalledPluginInfo {
        manifest,
        scope: "global".to_string(),
        directory: target.to_string_lossy().to_string(),
        manifest_digest_sha256: digest,
        enabled: true,
        trusted: true,
        skills: entry.skills,
        commands: entry.commands,
    })
}

pub fn uninstall_plugin(
    plugin_id: &str,
    global_dir: &Path,
    state_file: &Path,
) -> Result<(), String> {
    if !is_valid_plugin_id(plugin_id) {
        return Err("Invalid plugin id".to_string());
    }
    let target = global_dir.join(plugin_id);
    if target.exists() {
        std::fs::remove_dir_all(&target).map_err(|e| e.to_string())?;
    }
    let mut trust_map = load_trust_map(state_file);
    trust_map.remove(plugin_id);
    save_trust_map(state_file, &trust_map)
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::TempDir;

    #[test]
    fn enforces_trust_gate_and_detects_manifest_tampering() {
        let tmp = TempDir::new().unwrap();
        let plugins_dir = tmp.path().join("plugins");
        let state_file = tmp.path().join("plugins-state.json");

        assert!(install_starter_plugin("git-pr-reviewer", false, &plugins_dir, &state_file).is_err());

        let installed =
            install_starter_plugin("git-pr-reviewer", true, &plugins_dir, &state_file).unwrap();
        assert!(installed.trusted);
        assert!(installed.enabled);

        // Tamper with manifest -> trust must invalidate automatically
        let manifest_path = plugins_dir.join("git-pr-reviewer").join("plugin.json");
        let raw = std::fs::read_to_string(&manifest_path).unwrap();
        std::fs::write(&manifest_path, raw.replace("\"shell\": false", "\"shell\": true")).unwrap();

        let listed = list_plugins_in(&plugins_dir, None, &state_file);
        assert_eq!(listed.len(), 1);
        assert!(!listed[0].trusted);
        assert!(!listed[0].enabled);
    }
}
