//! C bridge between Extra Tools (Swift) and the MIT-licensed `idevice` and
//! `isideload` crates. Three symbols: `et_call`, `et_free`, and the callback
//! type. Requests, events and results are JSON.
//!
//! Privacy: the Apple ID password is used once for Apple's SRP sign-in and is
//! never written anywhere. Extra Tools stores only the returned developer
//! session token in the iOS Keychain. `storage_dir` holds the signing key and
//! anisette state.

mod account;
mod custom;
mod device;

use std::ffi::{CStr, CString, c_char, c_void};
use std::sync::{Arc, OnceLock};

use serde_json::{Value, json};

pub type Result<T> = std::result::Result<T, String>;

pub fn fail<E: std::fmt::Display>(context: &str) -> impl FnOnce(E) -> String + '_ {
    move |error| format!("{context}: {error}")
}

/// Returns a malloc'd reply (or null). Ownership passes to Rust.
pub type EventCallback = unsafe extern "C" fn(*mut c_void, *const c_char) -> *mut c_char;

unsafe extern "C" {
    fn free(pointer: *mut c_void);
}

struct Sink {
    callback: EventCallback,
    context: *mut c_void,
}

// The Swift side only hands us a thread-safe object as context.
unsafe impl Send for Sink {}
unsafe impl Sync for Sink {}

#[derive(Clone)]
pub struct Events(Arc<Sink>);

impl Events {
    /// Sends an event and returns Swift's answer. May block while the user types.
    pub fn ask(&self, event: Value) -> String {
        let Ok(text) = CString::new(event.to_string()) else {
            return String::new();
        };
        let sink = &self.0;
        // SAFETY: the callback contract is documented on `EventCallback`.
        unsafe {
            let reply = (sink.callback)(sink.context, text.as_ptr());
            if reply.is_null() {
                return String::new();
            }
            let answer = CStr::from_ptr(reply).to_string_lossy().into_owned();
            free(reply.cast());
            answer
        }
    }

    pub fn progress(&self, stage: &str, fraction: f64) {
        self.ask(json!({ "event": "progress", "stage": stage, "value": fraction }));
    }
}

pub fn text<'a>(request: &'a Value, key: &str) -> Result<&'a str> {
    request[key]
        .as_str()
        .filter(|s| !s.is_empty())
        .ok_or_else(|| format!("missing field {key}"))
}

fn runtime() -> Result<&'static tokio::runtime::Runtime> {
    static RUNTIME: OnceLock<tokio::runtime::Runtime> = OnceLock::new();
    if let Some(runtime) = RUNTIME.get() {
        return Ok(runtime);
    }
    let runtime = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .map_err(fail("runtime"))?;
    // reqwest is built without a TLS provider and panics until one is set.
    // An error only means another caller set it first.
    // Deprecated upstream, but `ring` is what `idevice` and `isideload` build with.
    #[allow(deprecated)]
    let _ = rustls::crypto::ring::default_provider().install_default();
    Ok(RUNTIME.get_or_init(|| runtime))
}

async fn dispatch(request: Value, events: Events) -> Result<Value> {
    match text(&request, "op")? {
        "signin" => account::sign_in(&request, events).await,
        "restore_session" => account::restore_session(&request).await,
        "signout" => account::sign_out(&request).await,
        "reset_anisette" => account::reset_anisette(&request).await,
        "install" => account::install(&request, events).await,
        "install_custom" => custom::install(&request, events).await,
        "check_certificate" => custom::check(&request).await,
        "export_certificate" => account::export_certificate(&request, events).await,
        "refresh_all" => account::refresh_all(&request).await,
        "refresh_profile" => account::refresh_profile(&request).await,
        "enable_memory" => account::enable_memory(&request).await,
        "apply_entitlements" => account::apply_entitlements(&request).await,
        "pair_host" => device::pair_host(&request, events).await,
        "apps" => device::apps(&request).await,
        "pairing_apps" => device::pairing_apps(&request).await,
        "pairing_write" => device::pairing_write(&request).await,
        "location_set" => device::location_set(&request).await,
        "location_clear" => device::location_clear().await,
        other => Err(format!("unknown operation {other}")),
    }
}

/// Drops the source locations `rootcause` prints, which mean nothing to users.
fn tidy(error: &str) -> String {
    error
        .lines()
        .filter(|line| !line.contains(".rs:"))
        .map(|line| line.trim_start_matches([' ', '│', '├', '╰', '●']).trim_end())
        .filter(|line| !line.is_empty())
        .collect::<Vec<_>>()
        .join("\n")
}

/// Runs one request to completion. Blocking: call it off the main thread.
///
/// # Safety
/// `request` must be a NUL-terminated string and `context` must stay valid and
/// thread-safe until this returns.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn et_call(
    request: *const c_char,
    callback: EventCallback,
    context: *mut c_void,
) -> *mut c_char {
    let events = Events(Arc::new(Sink { callback, context }));
    let outcome = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        if request.is_null() {
            return Err("empty request".to_string());
        }
        // SAFETY: guaranteed by the caller.
        let raw = unsafe { CStr::from_ptr(request) }.to_string_lossy();
        let request: Value = serde_json::from_str(&raw).map_err(fail("bad request"))?;
        runtime()?.block_on(dispatch(request, events))
    }))
    .unwrap_or_else(|_| Err("the bridge hit an internal error".to_string()));

    let reply = match outcome {
        Ok(value) => json!({ "ok": true, "result": value }),
        Err(error) => json!({ "ok": false, "error": tidy(&error) }),
    };
    CString::new(reply.to_string())
        .map(CString::into_raw)
        .unwrap_or(std::ptr::null_mut())
}

/// # Safety
/// `pointer` must come from `et_call`, and be freed once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn et_free(pointer: *mut c_char) {
    if !pointer.is_null() {
        // SAFETY: created by `CString::into_raw` above.
        drop(unsafe { CString::from_raw(pointer) });
    }
}
