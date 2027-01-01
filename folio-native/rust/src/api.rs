use crate::workspace::Core;
use serde_json::{json, Value};
use std::collections::HashMap;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::{Arc, Mutex, OnceLock};
// None is the first tab. Like every named tab it can be released while
// other tabs remain open. A missing key must never resolve in a transfer.
type Sessions = HashMap<Option<String>, Arc<Mutex<Core>>>;
static SESSIONS: OnceLock<Mutex<Sessions>> = OnceLock::new();

/// Read only the envelope on ordinary requests. A transfer must resolve two
/// existing sessions without ever opening a replacement for a closed file.
#[derive(serde::Deserialize, Default)]
struct Envelope {
    session: Option<String>,
    op: Option<String>,
}

// flutter_rust_bridge runs this on its worker pool. No calculation or file IO on Flutter's UI thread.
pub fn dispatch(request: String) -> String {
    let envelope: Envelope = serde_json::from_str(&request).unwrap_or_default();
    if envelope.op.as_deref() == Some("transferSheet") {
        let result = catch_unwind(AssertUnwindSafe(|| transfer(&request, envelope.session)))
            .unwrap_or_else(|_| Err(INTERNAL_ERROR.into()));
        return response(result);
    }
    if envelope.op.as_deref() == Some("proofread") {
        // Proofing outlives individual editors. A background check must
        // neither open a workspace nor bring back a previously closed one.
        return response(
            serde_json::from_str(&request)
                .map_err(|e| e.to_string())
                .and_then(|r| check_writing(&r)),
        );
    }
    let session = envelope.session;
    let closing = envelope.op.as_deref() == Some("closeSession");
    let sessions = SESSIONS.get_or_init(|| Mutex::new(HashMap::new()));
    let mut map = sessions.lock().unwrap_or_else(|p| p.into_inner());
    if closing {
        // A pending two-file edit holds the same session lock until publication.
        let existing = map.get(&session).cloned();
        drop(map);
        if let Some(existing) = existing {
            let _guard = existing.lock().unwrap_or_else(|p| p.into_inner());
            let mut map = sessions.lock().unwrap_or_else(|p| p.into_inner());
            if map.get(&session).is_some_and(|c| Arc::ptr_eq(c, &existing)) {
                map.remove(&session);
            }
        }
        return json!({"ok":true,"value":{"closed":true}}).to_string();
    }
    if session.is_some()
        && map.len() >= 64 + usize::from(map.contains_key(&None))
        && !map.contains_key(&session)
    {
        return json!({"ok":false,"error":"Too many files are open. Close one first."}).to_string();
    }
    let core = map
        .entry(session)
        .or_insert_with(|| Arc::new(Mutex::new(Core::new())))
        .clone();
    // Other sessions stay usable while this one works.
    drop(map);
    dispatch_on(&core, &request)
}

fn transfer(request: &str, source: Option<String>) -> Result<Value, String> {
    let r: Value = serde_json::from_str(request).map_err(|e| e.to_string())?;
    let target = match r.get("targetSession") {
        Some(Value::Null) => None,
        Some(Value::String(s)) => Some(s.clone()),
        _ => return Err("Choose a destination workbook.".into()),
    };
    if source == target {
        return Err("Choose another workbook, or use Duplicate sheet.".into());
    }
    let sessions = SESSIONS.get_or_init(|| Mutex::new(HashMap::new()));
    let resolve = |key: &Option<String>| -> Result<Arc<Mutex<Core>>, String> {
        sessions
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .get(key)
            .cloned()
            .ok_or_else(|| "A workbook has closed. Choose the destination again.".to_string())
    };
    let forward = source < target;
    let (a, b) = if forward {
        (&source, &target)
    } else {
        (&target, &source)
    };
    let (first, second) = (resolve(a)?, resolve(b)?);
    // Always lock by session key. Neither file can close or be edited while
    // both results are checked. Other files keep working throughout.
    let mut first_guard = first.lock().unwrap_or_else(|p| p.into_inner());
    let mut second_guard = second.lock().unwrap_or_else(|p| p.into_inner());
    if !Arc::ptr_eq(&first, &resolve(a)?) || !Arc::ptr_eq(&second, &resolve(b)?) {
        return Err("A workbook has changed. Select the destination again.".into());
    }
    if r["preview"] != true
        && !r["targetRecovery"].as_str().is_some_and(|s| {
            std::path::Path::new(s)
                .file_name()
                .is_some_and(|f| f == "workspace.folio")
        })
    {
        return Err("Destination recovery is unavailable. Open the workbook again.".into());
    }
    if forward {
        first_guard.transfer_sheet(&mut second_guard, &r)
    } else {
        second_guard.transfer_sheet(&mut first_guard, &r)
    }
}

const INTERNAL_ERROR: &str = "Folio hit an internal error and did not finish this action. \
Please report the file or steps that caused it.";

/// Handles one request against `core`. A panic anywhere in the engine becomes
/// an error response, and the engine is re-synced so later requests work: a
/// bad file must never take the whole app down.
pub(crate) fn dispatch_on(core: &Mutex<Core>, request: &str) -> String {
    let result = (|| {
        let r: Value = serde_json::from_str(request).map_err(|e| e.to_string())?;
        // Proofreading has its own lock; typing, saving and calculation need not
        // wait for language analysis. The bridge executes this off the UI thread.
        if r["op"] == "proofread" {
            return check_writing(&r);
        }
        // A panic while the lock was held poisons it; the recovery below has
        // already restored a consistent engine, so keep using it.
        let mut core = core.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        match catch_unwind(AssertUnwindSafe(|| core.dispatch(r))) {
            Ok(result) => result,
            Err(_) => {
                let _ = catch_unwind(AssertUnwindSafe(|| core.recover_after_panic()));
                Err(INTERNAL_ERROR.into())
            }
        }
    })();
    response(result)
}

fn check_writing(r: &Value) -> Result<Value, String> {
    catch_unwind(|| crate::proofreading::check(r)).unwrap_or_else(|_| Err(INTERNAL_ERROR.into()))
}

fn response(result: Result<Value, String>) -> String {
    match result {
        Ok(v) => json!({"ok":true,"value":v}).to_string(),
        Err(e) => json!({"ok":false,"error":e}).to_string(),
    }
}
