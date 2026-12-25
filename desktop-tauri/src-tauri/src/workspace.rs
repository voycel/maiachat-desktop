use serde::{Deserialize, Serialize};
use std::path::{Component, Path, PathBuf};
use std::process::Command;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WorkspaceFileEntry {
    pub path: String,
    pub is_dir: bool,
    pub size_bytes: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CommandExecutionResult {
    pub exit_code: i32,
    pub stdout: String,
    pub stderr: String,
    pub blocked_reason: Option<String>,
}

/// Strictly resolves `relative` inside `workspace_root`, rejecting `..`, absolute escapes,
/// and symlink escapes outside the canonical workspace root.
pub fn resolve_safe_workspace_path(
    workspace_root: &Path,
    relative: &str,
) -> Result<PathBuf, String> {
    let trimmed = relative.trim();
    if trimmed.is_empty() {
        return Err("Path cannot be empty".to_string());
    }
    let rel = Path::new(trimmed);
    if rel.is_absolute() {
        return Err(format!("Absolute path refused outside workspace: {}", trimmed));
    }
    for comp in rel.components() {
        if matches!(comp, Component::ParentDir | Component::RootDir | Component::Prefix(_)) {
            return Err(format!("Path traversal refused: {}", trimmed));
        }
    }

    let canonical_root = workspace_root
        .canonicalize()
        .map_err(|e| format!("Invalid workspace root: {}", e))?;
    let candidate = canonical_root.join(rel);

    if candidate.exists() {
        let canonical_target = candidate
            .canonicalize()
            .map_err(|e| format!("Cannot resolve path: {}", e))?;
        if !canonical_target.starts_with(&canonical_root) {
            return Err(format!("Symlink escape refused: {}", trimmed));
        }
        return Ok(canonical_target);
    }

    // For new files, verify the nearest existing ancestor stays within workspace root
    let mut ancestor = candidate.parent();
    while let Some(dir) = ancestor {
        if dir.exists() {
            let canonical_dir = dir
                .canonicalize()
                .map_err(|e| format!("Cannot resolve parent dir: {}", e))?;
            if !canonical_dir.starts_with(&canonical_root) {
                return Err(format!("Parent symlink escape refused: {}", trimmed));
            }
            break;
        }
        ancestor = dir.parent();
    }

    Ok(candidate)
}

pub fn list_workspace_files(workspace_root: &Path, max_entries: usize) -> Result<Vec<WorkspaceFileEntry>, String> {
    let canonical_root = workspace_root
        .canonicalize()
        .map_err(|e| format!("Workspace root unreadable: {}", e))?;
    let mut out = Vec::new();
    walk_dir(&canonical_root, &canonical_root, 0, 4, max_entries.min(500), &mut out);
    out.sort_by(|a, b| a.path.cmp(&b.path));
    Ok(out)
}

fn walk_dir(
    root: &Path,
    dir: &Path,
    depth: usize,
    max_depth: usize,
    limit: usize,
    out: &mut Vec<WorkspaceFileEntry>,
) {
    if depth > max_depth || out.len() >= limit {
        return;
    }
    let Ok(entries) = std::fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        if out.len() >= limit {
            break;
        }
        let name = entry.file_name().to_string_lossy().to_string();
        if matches!(
            name.as_str(),
            ".git" | "node_modules" | "target" | ".build" | ".next" | "dist"
        ) {
            continue;
        }
        let path = entry.path();
        let Ok(meta) = entry.metadata() else {
            continue;
        };
        let rel = path
            .strip_prefix(root)
            .unwrap_or(&path)
            .to_string_lossy()
            .replace('\\', "/");
        out.push(WorkspaceFileEntry {
            path: rel,
            is_dir: meta.is_dir(),
            size_bytes: meta.len(),
        });
        if meta.is_dir() {
            walk_dir(root, &path, depth + 1, max_depth, limit, out);
        }
    }
}

pub fn read_workspace_file(workspace_root: &Path, relative: &str) -> Result<String, String> {
    let safe = resolve_safe_workspace_path(workspace_root, relative)?;
    let content = std::fs::read_to_string(&safe)
        .map_err(|e| format!("Could not read {}: {}", relative, e))?;
    Ok(content.chars().take(48_000).collect())
}

pub fn write_workspace_file(
    workspace_root: &Path,
    relative: &str,
    content: &str,
) -> Result<usize, String> {
    let safe = resolve_safe_workspace_path(workspace_root, relative)?;
    if let Some(parent) = safe.parent() {
        std::fs::create_dir_all(parent)
            .map_err(|e| format!("Could not create parent directory: {}", e))?;
    }
    std::fs::write(&safe, content).map_err(|e| format!("Could not write {}: {}", relative, e))?;
    Ok(content.len())
}

pub fn git_diff_workspace(workspace_root: &Path) -> Result<String, String> {
    let canonical = workspace_root
        .canonicalize()
        .map_err(|e| format!("Invalid workspace: {}", e))?;
    let out = Command::new("git")
        .args(["diff", "--no-color"])
        .current_dir(&canonical)
        .output()
        .map_err(|e| format!("Failed to run git diff: {}", e))?;
    let text = String::from_utf8_lossy(&out.stdout).to_string();
    Ok(text.chars().take(64_000).collect())
}

pub fn is_destructive_shell_command(command: &str) -> bool {
    let lower = command.to_lowercase();
    let forbidden = [
        "rm -rf /",
        "rm -rf ~",
        "sudo ",
        "mkfs",
        "dd if=",
        "git reset --hard",
        "git push --force",
        "format c:",
        "shutdown",
        "reboot",
    ];
    forbidden.iter().any(|needle| lower.contains(needle))
}

pub fn run_safe_workspace_command(
    workspace_root: &Path,
    program: &str,
    args: &[String],
) -> Result<CommandExecutionResult, String> {
    let combined = format!("{} {}", program, args.join(" "));
    if is_destructive_shell_command(&combined) {
        return Ok(CommandExecutionResult {
            exit_code: -1,
            stdout: String::new(),
            stderr: String::new(),
            blocked_reason: Some("Command blocked by MaiaChat destructive command safety guard.".to_string()),
        });
    }

    let canonical = workspace_root
        .canonicalize()
        .map_err(|e| format!("Invalid workspace: {}", e))?;

    let out = Command::new(program)
        .args(args)
        .current_dir(&canonical)
        .output()
        .map_err(|e| format!("Failed to spawn '{}': {}", program, e))?;

    Ok(CommandExecutionResult {
        exit_code: out.status.code().unwrap_or(-1),
        stdout: String::from_utf8_lossy(&out.stdout).chars().take(32_000).collect(),
        stderr: String::from_utf8_lossy(&out.stderr).chars().take(16_000).collect(),
        blocked_reason: None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::TempDir;

    #[test]
    fn enforces_workspace_path_confinement_and_blocks_destructive_commands() {
        let tmp = TempDir::new().unwrap();
        let written = write_workspace_file(tmp.path(), "src/hello.rs", "fn main() {}").unwrap();
        assert!(written > 0);
        assert_eq!(
            read_workspace_file(tmp.path(), "src/hello.rs").unwrap(),
            "fn main() {}"
        );

        assert!(resolve_safe_workspace_path(tmp.path(), "../outside.txt").is_err());
        assert!(resolve_safe_workspace_path(tmp.path(), "/etc/passwd").is_err());

        assert!(is_destructive_shell_command("sudo rm -rf /"));
        assert!(is_destructive_shell_command("git reset --hard HEAD~5"));
        assert!(!is_destructive_shell_command("cargo test"));
    }
}
