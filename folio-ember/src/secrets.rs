//! Credential backends. Secrets travel through anonymous pipes or stay in memory.
use std::collections::HashMap;
use std::io::{self, Write};
use std::process::{Command, Output, Stdio};
use std::sync::{Arc, Mutex};

pub const NAMESPACE: &str = "folio.ember";

pub trait SecretStore: Send + Sync {
    fn save_secret(&self, key: &str, secret: &str) -> io::Result<()>;
    fn load_secret(&self, key: &str) -> io::Result<Option<String>>;
    /// Idempotent when the key does not exist.
    fn delete_secret(&self, key: &str) -> io::Result<()>;
}

fn key_name(key: &str) -> io::Result<&str> {
    if key.is_empty()
        || key.len() > 255
        || key.starts_with('-')
        || !key
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"_.-".contains(&b))
    {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "invalid credential key",
        ));
    }
    Ok(key)
}

#[derive(Default, Clone)]
pub struct MemorySecretStore {
    entries: Arc<Mutex<HashMap<String, String>>>,
}
impl MemorySecretStore {
    fn entries(&self) -> io::Result<std::sync::MutexGuard<'_, HashMap<String, String>>> {
        self.entries
            .lock()
            .map_err(|_| io::Error::other("credential store lock poisoned"))
    }
    fn key(key: &str) -> io::Result<String> {
        Ok(format!("{NAMESPACE}.{}", key_name(key)?))
    }
}
impl SecretStore for MemorySecretStore {
    fn save_secret(&self, key: &str, secret: &str) -> io::Result<()> {
        self.entries()?.insert(Self::key(key)?, secret.to_owned());
        Ok(())
    }
    fn load_secret(&self, key: &str) -> io::Result<Option<String>> {
        Ok(self.entries()?.get(&Self::key(key)?).cloned())
    }
    fn delete_secret(&self, key: &str) -> io::Result<()> {
        self.entries()?.remove(&Self::key(key)?);
        Ok(())
    }
}

fn send_input(cmd: &mut Command, data: &[u8]) -> io::Result<Output> {
    let mut child = cmd
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()?;
    let written = child.stdin.take().expect("piped stdin").write_all(data);
    let output = child.wait_with_output()?;
    written?;
    Ok(output)
}

fn checked(output: Output) -> io::Result<Vec<u8>> {
    if output.status.success() {
        Ok(output.stdout)
    } else {
        // Native tool diagnostics may echo their input.
        Err(io::Error::other(format!(
            "credential service exited with {}",
            output.status
        )))
    }
}

const SECURITY: &str = "/usr/bin/security";

#[derive(Default)]
pub struct MacOsKeychainStore;

impl SecretStore for MacOsKeychainStore {
    fn save_secret(&self, key: &str, secret: &str) -> io::Result<()> {
        use std::fmt::Write as _;
        let key = key_name(key)?;
        // security -i takes commands through stdin. An ASCII envelope preserves
        // arbitrary UTF-8 through both its command parser and find's text output.
        let mut line = format!("add-generic-password -U -s {NAMESPACE} -a {key} -w v1.");
        if secret.len() > (4094 - line.len()) / 2 {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "credential exceeds security input limit",
            ));
        }
        for byte in secret.bytes() {
            write!(line, "{byte:02x}").expect("String write");
        }
        line.push('\n');
        checked(send_input(
            Command::new(SECURITY).args(["-q", "-i"]),
            line.as_bytes(),
        )?)?;
        Ok(())
    }
    fn load_secret(&self, key: &str) -> io::Result<Option<String>> {
        let output = Command::new(SECURITY)
            .args([
                "find-generic-password",
                "-s",
                NAMESPACE,
                "-a",
                key_name(key)?,
                "-w",
            ])
            .output()?;
        // errSecItemNotFound (-25300) is returned as an 8-bit exit status.
        if output.status.code() == Some(44) {
            return Ok(None);
        }
        let data = checked(output)?;
        let invalid = || {
            io::Error::new(
                io::ErrorKind::InvalidData,
                "invalid Keychain credential encoding",
            )
        };
        let hex = data
            .strip_suffix(b"\n")
            .unwrap_or(&data)
            .strip_prefix(b"v1.")
            .ok_or_else(invalid)?;
        let (pairs, remainder) = hex.as_chunks::<2>();
        if !remainder.is_empty() {
            return Err(invalid());
        }
        let mut bytes = Vec::with_capacity(hex.len() / 2);
        for pair in pairs {
            let pair = std::str::from_utf8(pair).map_err(|_| invalid())?;
            bytes.push(u8::from_str_radix(pair, 16).map_err(|_| invalid())?);
        }
        String::from_utf8(bytes).map(Some).map_err(|_| invalid())
    }
    fn delete_secret(&self, key: &str) -> io::Result<()> {
        let output = Command::new(SECURITY)
            .args([
                "delete-generic-password",
                "-s",
                NAMESPACE,
                "-a",
                key_name(key)?,
            ])
            .output()?;
        if output.status.code() != Some(44) {
            checked(output)?;
        }
        Ok(())
    }
}

struct SecretTool;

impl SecretTool {
    fn command(action: &str, key: &str) -> io::Result<Command> {
        let mut cmd = Command::new("secret-tool");
        cmd.env("LC_ALL", "C").arg(action);
        if action == "store" {
            cmd.arg("--label=Folio Ember");
        }
        cmd.args(["service", NAMESPACE, "account", key_name(key)?]);
        Ok(cmd)
    }
    fn missing(output: &Output) -> bool {
        output.status.code() == Some(1) && output.stderr.is_empty()
    }
}

impl SecretStore for SecretTool {
    fn save_secret(&self, key: &str, secret: &str) -> io::Result<()> {
        // libsecret's CLI bounds its stdin buffer to 8192 bytes.
        if secret.len() > 8192 {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "credential exceeds secret-tool input limit",
            ));
        }
        checked(send_input(
            &mut Self::command("store", key)?,
            secret.as_bytes(),
        )?)?;
        Ok(())
    }
    fn load_secret(&self, key: &str) -> io::Result<Option<String>> {
        let output = Self::command("lookup", key)?.output()?;
        if Self::missing(&output) {
            return Ok(None);
        }
        // secret-tool emits the exact bytes when stdout is a pipe.
        String::from_utf8(checked(output)?)
            .map(Some)
            .map_err(|_| io::ErrorKind::InvalidData.into())
    }
    fn delete_secret(&self, key: &str) -> io::Result<()> {
        let output = Self::command("clear", key)?.output()?;
        if !Self::missing(&output) {
            checked(output)?;
        }
        Ok(())
    }
}

/// Select a backend once per instance. A native failure after selection is
/// returned to the caller, so rotation/deletion cannot silently leave an old
/// native credential behind while switching the caller to an empty store.
pub struct LinuxSecretServiceStore {
    fallback: Option<MemorySecretStore>,
}
impl LinuxSecretServiceStore {
    pub fn new() -> io::Result<Self> {
        // Probe availability without prompting for any user's actual credential.
        let probe = Command::new("secret-tool")
            .env("LC_ALL", "C")
            .args(["lookup", "service", NAMESPACE, "probe", "availability"])
            .output();
        let memory = match probe {
            Err(e) if e.kind() == io::ErrorKind::NotFound => true,
            Err(e) => return Err(e),
            Ok(out) if out.status.success() || SecretTool::missing(&out) => false,
            Ok(out) => {
                let diagnostic = String::from_utf8_lossy(&out.stderr);
                if [
                    "org.freedesktop.DBus.Error.ServiceUnknown",
                    "org.freedesktop.secrets was not provided",
                    "Cannot autolaunch D-Bus",
                    "Could not connect",
                    "No such file or directory",
                ]
                .iter()
                .any(|s| diagnostic.contains(s))
                {
                    true
                } else {
                    checked(out)?;
                    false
                }
            }
        };
        Ok(Self {
            fallback: memory.then(MemorySecretStore::default),
        })
    }
    pub fn is_memory_only(&self) -> bool {
        self.fallback.is_some()
    }
    fn backend(&self) -> &dyn SecretStore {
        match &self.fallback {
            Some(memory) => memory,
            None => &SecretTool,
        }
    }
}
impl SecretStore for LinuxSecretServiceStore {
    fn save_secret(&self, key: &str, secret: &str) -> io::Result<()> {
        self.backend().save_secret(key, secret)
    }
    fn load_secret(&self, key: &str) -> io::Result<Option<String>> {
        self.backend().load_secret(key)
    }
    fn delete_secret(&self, key: &str) -> io::Result<()> {
        self.backend().delete_secret(key)
    }
}
