//! C bridge used by the desktop shells. Every function takes and returns
//! NUL-terminated UTF-8 JSON; returned strings must be released with `strela_free`.

use std::{
    ffi::{CStr, CString, c_char},
    sync::{Arc, OnceLock},
};

use anyhow::Context;
use serde_json::Value;

use crate::engine::{Config, Engine, SharedEngine, envelope};

static ENGINE: OnceLock<SharedEngine> = OnceLock::new();

fn to_c(s: String) -> *mut c_char {
    // JSON never contains interior NULs (they are escaped as \u0000).
    CString::new(s).unwrap_or_default().into_raw()
}

unsafe fn from_c<'a>(p: *const c_char) -> anyhow::Result<&'a str> {
    if p.is_null() {
        anyhow::bail!("null pointer");
    }
    unsafe { CStr::from_ptr(p) }.to_str().context("invalid utf-8")
}

/// Starts the engine once per process. Calling it again is an error.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn strela_start(config_json: *const c_char) -> *mut c_char {
    let result = (|| {
        let cfg: Config =
            serde_json::from_str(unsafe { from_c(config_json) }?).context("invalid config")?;
        if ENGINE.get().is_some() {
            anyhow::bail!("engine already started");
        }
        let engine = Arc::new(Engine::start(cfg)?);
        ENGINE
            .set(engine)
            .map_err(|_| anyhow::anyhow!("engine already started"))?;
        Ok(Value::Null)
    })();
    to_c(envelope(result))
}

/// Runs one command. Blocks the calling thread, so call it off the UI thread.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn strela_call(request_json: *const c_char) -> *mut c_char {
    let Some(engine) = ENGINE.get() else {
        return to_c(envelope(Err(anyhow::anyhow!("engine not started"))));
    };
    match unsafe { from_c(request_json) } {
        Ok(req) => to_c(engine.call(req)),
        Err(e) => to_c(envelope(Err(e))),
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn strela_free(s: *mut c_char) {
    if !s.is_null() {
        drop(unsafe { CString::from_raw(s) });
    }
}
