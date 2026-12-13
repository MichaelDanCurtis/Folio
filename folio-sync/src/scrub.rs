use serde_json::Value;

/// The JSON tree before it is sealed and checksummed as a typed delta.
pub type DeltaPayload = Value;

/// Check a logical, workspace-relative asset name. This does not open a file
/// or resolve symlinks on either machine.
pub fn assert_sync_safe_path(rel_path: &str) -> Result<(), String> {
    let invalid = || "asset is outside the sync allowlist".to_owned();
    if rel_path.contains(['\\', ':', '%', '?', '#']) || rel_path.chars().any(char::is_control) {
        return Err(invalid());
    }
    let parts: Vec<_> = rel_path.split('/').collect();
    for part in &parts {
        let lower = part.to_ascii_lowercase();
        if part.is_empty()
            || part.trim() != *part
            || part.ends_with('.')
            || (part.starts_with('.') && *part != ".folio")
            || lower == "vault"
            || lower.contains("keychain")
            || lower.contains("credential")
            || lower.contains("secret")
            || lower.contains("access_token")
            || lower.contains("refresh_token")
            || lower.contains("private_key")
            || lower.starts_with("id_rsa")
            || lower.starts_with("id_ed25519")
            || lower.starts_with("id_ecdsa")
            || lower.starts_with("id_dsa")
            || matches!(
                lower.as_str(),
                "keyring" | "keyrings" | "tokens.json" | "token.json" | "oauth.json" | "auth.json"
            )
            || [".key", ".pem", ".p12", ".pfx", ".jks", ".kdbx", ".env"]
                .iter()
                .any(|ext| lower.ends_with(ext))
        {
            return Err(invalid());
        }
    }
    // The Ember namespace always takes precedence over the bundle suffix.
    if parts[0].eq_ignore_ascii_case("Ember") {
        return match parts.as_slice() {
            [
                "Ember",
                "documents" | "artifacts" | "inbox" | "outbox",
                _,
                ..,
            ] => Ok(()),
            _ => Err(invalid()),
        };
    }
    if parts.iter().any(|part| part.ends_with(".folio")) {
        Ok(())
    } else {
        Err(invalid())
    }
}

const SECRET_FIELDS: [&str; 4] = [
    "access_token",
    "refresh_token",
    "cf-access-client-secret",
    "authorization",
];

fn sensitive_field(key: &str) -> bool {
    SECRET_FIELDS
        .iter()
        .any(|name| key.trim().eq_ignore_ascii_case(name))
}

pub(crate) fn contains_credential(text: &str) -> bool {
    let lower = text.to_ascii_lowercase();
    // Also catch keys copied into prose, query strings, form bodies or headers.
    for field in SECRET_FIELDS {
        for (index, _) in lower.match_indices(field) {
            let tail =
                lower[index + field.len()..].trim_start_matches(['"', '\'', ' ', '\t', '\n', '\r']);
            if tail.starts_with([':', '=']) {
                return true;
            }
        }
    }
    lower.match_indices("bearer").any(|(i, _)| {
        let before = lower[..i].chars().next_back();
        let after = &lower[i + "bearer".len()..];
        !before.is_some_and(|c| c.is_alphanumeric() || c == '_')
            && after.starts_with(char::is_whitespace)
            && !after.trim().is_empty()
    })
}

/// Remove credential fields recursively, counting removed fields or redacted
/// strings. For pasted JSON, preserve non-secret siblings. For unstructured
/// credential-bearing text, redact the entire value (tokens may span lines).
pub fn scrub_secrets(delta: &mut DeltaPayload) -> usize {
    match delta {
        Value::Object(map) => {
            // Header lists and OAuth form fields can also use name/value pairs.
            if ["name", "key"].iter().any(|key| {
                map.get(*key)
                    .and_then(Value::as_str)
                    .is_some_and(sensitive_field)
            }) && map.remove("value").is_some()
            {
                return 1 + scrub_secrets(delta);
            }
            let original = map.len();
            map.retain(|key, _| !sensitive_field(key) && !contains_credential(key));
            original - map.len() + map.values_mut().map(scrub_secrets).sum::<usize>()
        }
        Value::Array(items)
            if items.len() == 2 && items[0].as_str().is_some_and(sensitive_field) =>
        {
            items.clear();
            1
        }
        Value::Array(items) => items.iter_mut().map(scrub_secrets).sum(),
        Value::String(text) => scrub_text(text),
        _ => 0,
    }
}

pub(crate) fn scrub_text(text: &mut String) -> usize {
    if text.trim_start().starts_with(['{', '['])
        && let Ok(mut embedded) = serde_json::from_str(text)
    {
        let count = scrub_secrets(&mut embedded);
        if count != 0 {
            *text = embedded.to_string();
        }
        return count;
    }
    if contains_credential(text) {
        *text = "[REDACTED]".into();
        return 1;
    }
    0
}
