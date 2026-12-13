//! Resolve client paths against the canonical, administrator-selected root.
use std::fs;
use std::io::ErrorKind;
use std::path::{Component, Path, PathBuf};

pub struct ZoneGuard {
    root: PathBuf,
    supplied_root: PathBuf,
}

impl ZoneGuard {
    pub fn new(root: impl AsRef<Path>) -> Result<Self, String> {
        let supplied_root = std::path::absolute(root).map_err(|e| e.to_string())?;
        let root = supplied_root
            .canonicalize()
            .map_err(|e| format!("workspace root: {e}"))?;
        if !root.is_dir() {
            return Err("workspace root must be a directory".into());
        }
        Ok(Self {
            root,
            supplied_root,
        })
    }

    /// The destination may be new. Inspect symlinks even when their target is missing.
    pub fn resolve(&self, path: impl AsRef<Path>) -> Result<PathBuf, String> {
        let path = path.as_ref();
        if path.components().any(|p| p == Component::ParentDir) {
            return Err("Zone A rejects '..' traversal".into());
        }
        let relative = if path.is_absolute() {
            path.strip_prefix(&self.root)
                .or_else(|_| path.strip_prefix(&self.supplied_root))
                .map_err(|_| "path is outside the workspace root")?
        } else {
            path
        };
        let mut parts = relative.components().filter(|p| *p != Component::CurDir);
        if parts.next() != Some(Component::Normal("Ember".as_ref())) {
            return Err("path must be in an Ember Zone A directory".into());
        }
        let zone = match parts.next().and_then(|p| p.as_os_str().to_str()) {
            Some("vault") => return Err("Zone B (Ember/vault) is forbidden".into()),
            Some(z @ ("documents" | "artifacts" | "inbox" | "outbox")) => z,
            _ => return Err("path must be in an Ember Zone A directory".into()),
        };
        let base = self.root.join("Ember").join(zone);
        // The allowlisted directory itself must never be redirected to another zone.
        if self.root.canonicalize().map_err(|e| e.to_string())? != self.root {
            return Err("workspace root has been redirected".into());
        }
        for ancestor in [base.parent().unwrap(), base.as_path()] {
            match fs::symlink_metadata(ancestor) {
                Ok(m) if m.file_type().is_symlink() => {
                    return Err("Zone A directory is a symlink".into());
                }
                Ok(m) if !m.is_dir() => return Err("Zone A ancestor is not a directory".into()),
                Err(e) if e.kind() != ErrorKind::NotFound => return Err(e.to_string()),
                _ => (),
            }
        }
        let mut resolved = base.clone();
        for part in parts {
            resolved.push(part);
            match fs::symlink_metadata(&resolved) {
                Ok(_) => {
                    resolved = resolved
                        .canonicalize()
                        .map_err(|e| format!("unresolvable Zone A path: {e}"))?;
                    if !resolved.starts_with(&base) {
                        return Err("symlink escapes Zone A directory".into());
                    }
                }
                Err(e) if e.kind() == ErrorKind::NotFound => (),
                Err(e) => return Err(e.to_string()),
            }
        }
        Ok(resolved)
    }
}
