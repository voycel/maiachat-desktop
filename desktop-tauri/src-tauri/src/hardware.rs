use serde::{Deserialize, Serialize};
use std::process::Command;
use sysinfo::System;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct GpuTelemetry {
    pub vendor: String,
    pub name: String,
    pub total_vram_gb: f64,
    pub used_vram_gb: f64,
    pub utilization_pct: Option<f64>,
    pub temperature_c: Option<f64>,
    pub backend: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HardwareSnapshot {
    pub os: String,
    pub arch: String,
    pub cpu_brand: String,
    pub cpu_cores: usize,
    pub total_ram_gb: f64,
    pub used_ram_gb: f64,
    pub available_ram_gb: f64,
    pub gpus: Vec<GpuTelemetry>,
    pub effective_model_memory_gb: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ModelFitAdvice {
    pub estimated_ram_gb: u64,
    pub exceeds_local_memory: bool,
    pub suggested_cloud_model_id: String,
    pub suggested_cloud_model_name: String,
}

/// Samples cross-platform system RAM, CPU cores, and GPU telemetry (NVIDIA CUDA via nvidia-smi,
/// AMD ROCm/sysfs on Linux, or Unified Memory on Apple Silicon).
pub fn sample_hardware() -> HardwareSnapshot {
    let mut sys = System::new_all();
    sys.refresh_memory();
    sys.refresh_cpu_all();

    let total_ram_gb = sys.total_memory() as f64 / 1_073_741_824.0;
    let used_ram_gb = sys.used_memory() as f64 / 1_073_741_824.0;
    let available_ram_gb = sys.available_memory() as f64 / 1_073_741_824.0;
    let cpu_brand = sys
        .cpus()
        .first()
        .map(|c| c.brand().trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "Unknown CPU".to_string());
    let cpu_cores = sys.cpus().len().max(1);

    let mut gpus = Vec::new();
    gpus.extend(probe_nvidia_gpus());
    if gpus.is_empty() {
        gpus.extend(probe_amd_sysfs_gpus());
    }
    if gpus.is_empty() && cfg!(target_os = "macos") && cfg!(target_arch = "aarch64") {
        gpus.push(GpuTelemetry {
            vendor: "Apple".to_string(),
            name: cpu_brand.clone(),
            total_vram_gb: (total_ram_gb * 0.75 * 10.0).round() / 10.0,
            used_vram_gb: (used_ram_gb * 0.5 * 10.0).round() / 10.0,
            utilization_pct: None,
            temperature_c: None,
            backend: "Metal UMA".to_string(),
        });
    }

    let max_gpu_vram = gpus
        .iter()
        .map(|g| g.total_vram_gb)
        .fold(0.0_f64, f64::max);
    let effective_model_memory_gb = if max_gpu_vram > 0.0 {
        max_gpu_vram
    } else {
        total_ram_gb * 0.75
    };

    HardwareSnapshot {
        os: std::env::consts::OS.to_string(),
        arch: std::env::consts::ARCH.to_string(),
        cpu_brand,
        cpu_cores,
        total_ram_gb: (total_ram_gb * 10.0).round() / 10.0,
        used_ram_gb: (used_ram_gb * 10.0).round() / 10.0,
        available_ram_gb: (available_ram_gb * 10.0).round() / 10.0,
        gpus,
        effective_model_memory_gb: (effective_model_memory_gb * 10.0).round() / 10.0,
    }
}

pub fn parse_nvidia_smi_csv(output: &str) -> Vec<GpuTelemetry> {
    output
        .lines()
        .filter_map(|line| {
            let cols: Vec<&str> = line.split(',').map(|s| s.trim()).collect();
            if cols.len() < 5 {
                return None;
            }
            let total_mib: f64 = cols[1].parse().ok()?;
            let used_mib: f64 = cols[2].parse().ok()?;
            let util: Option<f64> = cols[3].parse().ok();
            let temp: Option<f64> = cols[4].parse().ok();
            Some(GpuTelemetry {
                vendor: "NVIDIA".to_string(),
                name: cols[0].to_string(),
                total_vram_gb: ((total_mib / 1024.0) * 10.0).round() / 10.0,
                used_vram_gb: ((used_mib / 1024.0) * 10.0).round() / 10.0,
                utilization_pct: util,
                temperature_c: temp,
                backend: "CUDA".to_string(),
            })
        })
        .collect()
}

fn probe_nvidia_gpus() -> Vec<GpuTelemetry> {
    let output = Command::new("nvidia-smi")
        .args([
            "--query-gpu=name,memory.total,memory.used,utilization.gpu,temperature.gpu",
            "--format=csv,noheader,nounits",
        ])
        .output();

    match output {
        Ok(out) if out.status.success() => {
            parse_nvidia_smi_csv(&String::from_utf8_lossy(&out.stdout))
        }
        _ => Vec::new(),
    }
}

fn probe_amd_sysfs_gpus() -> Vec<GpuTelemetry> {
    #[cfg(target_os = "linux")]
    {
        let mut results = Vec::new();
        if let Ok(entries) = std::fs::read_dir("/sys/class/drm") {
            for entry in entries.flatten() {
                let device_dir = entry.path().join("device");
                let total_path = device_dir.join("mem_info_vram_total");
                let used_path = device_dir.join("mem_info_vram_used");
                if let (Ok(total_str), Ok(used_str)) = (
                    std::fs::read_to_string(total_path),
                    std::fs::read_to_string(used_path),
                ) {
                    if let (Ok(total_bytes), Ok(used_bytes)) = (
                        total_str.trim().parse::<u64>(),
                        used_str.trim().parse::<u64>(),
                    ) {
                        results.push(GpuTelemetry {
                            vendor: "AMD".to_string(),
                            name: entry.file_name().to_string_lossy().to_string(),
                            total_vram_gb: ((total_bytes as f64 / 1_073_741_824.0) * 10.0).round()
                                / 10.0,
                            used_vram_gb: ((used_bytes as f64 / 1_073_741_824.0) * 10.0).round()
                                / 10.0,
                            utilization_pct: None,
                            temperature_c: None,
                            backend: "ROCm / Vulkan".to_string(),
                        });
                    }
                }
            }
        }
        results
    }
    #[cfg(not(target_os = "linux"))]
    {
        Vec::new()
    }
}

/// Estimates required RAM/VRAM from a Hugging Face model ID and advises bursting to
/// MaiaChat Cloud Credits when the model exceeds local hardware capacity.
pub fn advise_model_fit(repo_id: &str, available_model_memory_gb: f64) -> Option<ModelFitAdvice> {
    let lower = repo_id.to_lowercase();
    let mut max_billions: f64 = 0.0;

    for token in lower.split(|c: char| c == '-' || c == '_' || c == '/' || c == '.') {
        if token.len() < 2 {
            continue;
        }
        let (num_part, unit) = token.split_at(token.len() - 1);
        if unit != "b" && unit != "t" {
            continue;
        }
        if let Ok(val) = num_part.parse::<f64>() {
            let billions = if unit == "t" { val * 1000.0 } else { val };
            if billions > max_billions {
                max_billions = billions;
            }
        }
    }

    if max_billions <= 0.0 {
        return None;
    }

    let bytes_per_param = if lower.contains("fp16") || lower.contains("bf16") {
        2.0
    } else if lower.contains("8bit") || lower.contains("q8") || lower.contains("fp8") {
        1.05
    } else if lower.contains("6bit") || lower.contains("q6") {
        0.80
    } else {
        0.62
    };

    let estimated_ram_gb = (max_billions * bytes_per_param * 1.15).ceil().max(1.0) as u64;
    let exceeds = (estimated_ram_gb as f64) > available_model_memory_gb.max(8.0) * 0.85;

    let (cloud_id, cloud_name) = if lower.contains("uncensored")
        || lower.contains("abliterat")
        || lower.contains("heretic")
        || lower.contains("dolphin")
    {
        (
            "maiachat/deepseek-v4.1-flash-unrestricted",
            "DeepSeek V4.1 Flash Unrestricted",
        )
    } else if lower.contains("qwen") {
        ("maiachat/qwen-4-max", "Qwen 4 Max (ZDR)")
    } else if lower.contains("glm") {
        (
            "maiachat/glm-5.3-flash-uncensored",
            "GLM 5.3 Flash Uncensored",
        )
    } else {
        ("maiachat/deepseek-v4.1-flash", "DeepSeek V4.1 Flash (ZDR)")
    };

    Some(ModelFitAdvice {
        estimated_ram_gb,
        exceeds_local_memory: exceeds,
        suggested_cloud_model_id: cloud_id.to_string(),
        suggested_cloud_model_name: cloud_name.to_string(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_nvidia_smi_rtx_output() {
        let csv = "NVIDIA GeForce RTX 4090, 24564, 6144, 38, 54\nNVIDIA GeForce RTX 3090, 24576, 1024, 5, 41\n";
        let gpus = parse_nvidia_smi_csv(csv);
        assert_eq!(gpus.len(), 2);
        assert_eq!(gpus[0].vendor, "NVIDIA");
        assert_eq!(gpus[0].name, "NVIDIA GeForce RTX 4090");
        assert_eq!(gpus[0].total_vram_gb, 24.0);
        assert_eq!(gpus[0].used_vram_gb, 6.0);
        assert_eq!(gpus[0].utilization_pct, Some(38.0));
        assert_eq!(gpus[0].temperature_c, Some(54.0));
    }

    #[test]
    fn advises_cloud_burst_for_giant_models() {
        let giant = advise_model_fit("mlx-community/DeepSeek-V3-671B-4bit", 24.0).unwrap();
        assert!(giant.exceeds_local_memory);
        assert!(giant.estimated_ram_gb > 300);
        assert_eq!(giant.suggested_cloud_model_id, "maiachat/deepseek-v4.1-flash");

        let uncensored = advise_model_fit("community/Qwen-405B-abliterated-4bit", 48.0).unwrap();
        assert!(uncensored.exceeds_local_memory);
        assert_eq!(
            uncensored.suggested_cloud_model_id,
            "maiachat/deepseek-v4.1-flash-unrestricted"
        );

        let small = advise_model_fit("bartowski/Qwen2.5-Coder-7B-Instruct-Q4_K_M", 24.0).unwrap();
        assert!(!small.exceeds_local_memory);
        assert!(small.estimated_ram_gb <= 10);
    }
}
