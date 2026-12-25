pub mod cloud;
pub mod engines;
pub mod hardware;
pub mod local_api;
pub mod plugins;
pub mod workspace;

use std::path::PathBuf;
use std::sync::Arc;
use tokio::sync::Mutex;

pub struct AppState {
    pub local_api: Arc<Mutex<local_api::ManagedLocalApiServer>>,
}

#[tauri::command]
fn get_hardware_snapshot() -> hardware::HardwareSnapshot {
    hardware::sample_hardware()
}

#[tauri::command]
fn get_model_fit_advice(repo_id: String, available_gb: f64) -> Option<hardware::ModelFitAdvice> {
    hardware::advise_model_fit(&repo_id, available_gb)
}

#[tauri::command]
async fn probe_local_engines() -> Vec<engines::EngineProbeStatus> {
    engines::probe_all_local_engines().await
}

#[tauri::command]
fn get_hf_presets() -> Vec<engines::HfPresetModel> {
    engines::load_hf_presets()
}

#[tauri::command]
fn list_workspace_files(workspace_path: String) -> Result<Vec<workspace::WorkspaceFileEntry>, String> {
    workspace::list_workspace_files(&PathBuf::from(workspace_path), 400)
}

#[tauri::command]
fn read_workspace_file(workspace_path: String, relative_path: String) -> Result<String, String> {
    workspace::read_workspace_file(&PathBuf::from(workspace_path), &relative_path)
}

#[tauri::command]
fn write_workspace_file(
    workspace_path: String,
    relative_path: String,
    content: String,
) -> Result<usize, String> {
    workspace::write_workspace_file(&PathBuf::from(workspace_path), &relative_path, &content)
}

#[tauri::command]
fn get_workspace_git_diff(workspace_path: String) -> Result<String, String> {
    workspace::git_diff_workspace(&PathBuf::from(workspace_path))
}

#[tauri::command]
fn run_workspace_command(
    workspace_path: String,
    program: String,
    args: Vec<String>,
) -> Result<workspace::CommandExecutionResult, String> {
    workspace::run_safe_workspace_command(&PathBuf::from(workspace_path), &program, &args)
}

#[tauri::command]
fn get_starter_plugins() -> Vec<plugins::StarterCatalogEntry> {
    plugins::load_starter_catalog()
}

#[tauri::command]
fn list_installed_plugins(workspace_path: Option<String>) -> Vec<plugins::InstalledPluginInfo> {
    let ws = workspace_path.map(PathBuf::from);
    plugins::list_plugins_in(
        &plugins::default_global_plugins_dir(),
        ws.as_deref(),
        &plugins::default_state_file(),
    )
}

#[tauri::command]
fn install_starter_plugin(
    starter_id: String,
    trust_approved: bool,
) -> Result<plugins::InstalledPluginInfo, String> {
    plugins::install_starter_plugin(
        &starter_id,
        trust_approved,
        &plugins::default_global_plugins_dir(),
        &plugins::default_state_file(),
    )
}

#[tauri::command]
fn uninstall_plugin(plugin_id: String) -> Result<(), String> {
    plugins::uninstall_plugin(
        &plugin_id,
        &plugins::default_global_plugins_dir(),
        &plugins::default_state_file(),
    )
}

#[tauri::command]
async fn get_local_api_status(
    state: tauri::State<'_, AppState>,
) -> Result<local_api::LocalApiServerStatus, String> {
    let server = state.local_api.lock().await;
    Ok(server.status())
}

#[tauri::command]
async fn start_local_api_server(
    state: tauri::State<'_, AppState>,
    port: u16,
) -> Result<local_api::LocalApiServerStatus, String> {
    let mut server = state.local_api.lock().await;
    server.start(port).await
}

#[tauri::command]
async fn stop_local_api_server(
    state: tauri::State<'_, AppState>,
) -> Result<local_api::LocalApiServerStatus, String> {
    let mut server = state.local_api.lock().await;
    Ok(server.stop())
}

#[tauri::command]
async fn create_local_api_key(
    state: tauri::State<'_, AppState>,
    label: String,
) -> Result<(String, local_api::LocalApiKeyMeta), String> {
    let server = state.local_api.lock().await;
    Ok(server.keys.generate_key(&label))
}

#[tauri::command]
async fn list_local_api_keys(
    state: tauri::State<'_, AppState>,
) -> Result<Vec<local_api::LocalApiKeyMeta>, String> {
    let server = state.local_api.lock().await;
    Ok(server.keys.list())
}

#[tauri::command]
async fn revoke_local_api_key(
    state: tauri::State<'_, AppState>,
    id: String,
) -> Result<bool, String> {
    let server = state.local_api.lock().await;
    Ok(server.keys.revoke(&id))
}

#[tauri::command]
async fn fetch_cloud_models(server_origin: String) -> Result<serde_json::Value, String> {
    cloud::fetch_cloud_models(&server_origin).await
}

#[tauri::command]
async fn fetch_cloud_wallet(
    server_origin: String,
    api_key: String,
) -> Result<cloud::CloudWalletSnapshot, String> {
    cloud::fetch_cloud_wallet(&server_origin, &api_key).await
}

#[tauri::command]
async fn run_chat_completion(
    endpoint_base_url: String,
    api_key: Option<String>,
    model: String,
    messages: Vec<cloud::ChatMessageInput>,
) -> Result<cloud::ChatCompletionOutput, String> {
    cloud::run_openai_chat_completion(&endpoint_base_url, api_key.as_deref(), &model, messages)
        .await
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .manage(AppState {
            local_api: Arc::new(Mutex::new(local_api::ManagedLocalApiServer::default())),
        })
        .invoke_handler(tauri::generate_handler![
            get_hardware_snapshot,
            get_model_fit_advice,
            probe_local_engines,
            get_hf_presets,
            list_workspace_files,
            read_workspace_file,
            write_workspace_file,
            get_workspace_git_diff,
            run_workspace_command,
            get_starter_plugins,
            list_installed_plugins,
            install_starter_plugin,
            uninstall_plugin,
            get_local_api_status,
            start_local_api_server,
            stop_local_api_server,
            create_local_api_key,
            list_local_api_keys,
            revoke_local_api_key,
            fetch_cloud_models,
            fetch_cloud_wallet,
            run_chat_completion,
        ])
        .run(tauri::generate_context!())
        .expect("error while running MaiaChat Desktop");
}
