//! Cross-platform `axiom_core` FFI library (`Windows` `.dll`, `Android` `.so`, `Linux` `.so`).

pub mod health;
pub mod srs;
pub mod subscription;
pub mod telemetry;

use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::ptr;

static VERSION_CSTR: &[u8] = b"axiom_core/0.1.0\0";

unsafe fn cstr_arg<'a>(ptr: *const c_char) -> &'a str {
    if ptr.is_null() {
        return "";
    }
    CStr::from_ptr(ptr).to_str().unwrap_or("")
}

fn into_raw_cstring(s: String) -> *mut c_char {
    CString::new(s.replace('\0', ""))
        .unwrap_or_default()
        .into_raw()
}

#[no_mangle]
pub extern "C" fn axiom_core_version() -> *const c_char {
    VERSION_CSTR.as_ptr().cast()
}

#[no_mangle]
pub unsafe extern "C" fn axiom_string_free(ptr: *mut c_char) {
    if !ptr.is_null() {
        let _ = catch_unwind(AssertUnwindSafe(|| {
            drop(CString::from_raw(ptr));
        }));
    }
}

#[no_mangle]
pub extern "C" fn axiom_srs_clear_cache() {
    let _ = catch_unwind(AssertUnwindSafe(srs::clear_srs_cache));
}

/// Evaluates a single binary `.srs` file against `(kind, target, ip_opt, port, network)`.
/// Returns `1` on match, `0` on non-match, or `-1` if the `.srs` file is missing/corrupt.
#[no_mangle]
pub unsafe extern "C" fn axiom_srs_match_file(
    path: *const c_char,
    kind: *const c_char,
    target: *const c_char,
    ip_opt: *const c_char,
    port: u16,
    network: *const c_char,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let path_s = cstr_arg(path);
        if path_s.is_empty() {
            return -1;
        }
        let Ok(rs) = srs::load_cached_srs(path_s) else {
            return -1;
        };
        let (_ip, ctx) = srs::build_match_context(
            cstr_arg(kind),
            cstr_arg(target),
            cstr_arg(ip_opt),
            port,
            cstr_arg(network),
        );
        i32::from(rs.matches(&ctx))
    }))
    .unwrap_or(-1)
}

/// Evaluates a JSON array of `[{"tag":"...","path":"..."}]` in precedence order and returns
/// the first matched tag (or null if none matched).
#[no_mangle]
pub unsafe extern "C" fn axiom_srs_match_first_tag(
    list_json: *const c_char,
    kind: *const c_char,
    target: *const c_char,
    ip_opt: *const c_char,
    port: u16,
    network: *const c_char,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        match srs::match_first_tag_in_json_list(
            cstr_arg(list_json),
            cstr_arg(kind),
            cstr_arg(target),
            cstr_arg(ip_opt),
            port,
            cstr_arg(network),
        ) {
            Some(tag) => into_raw_cstring(tag),
            None => ptr::null_mut(),
        }
    }))
    .unwrap_or(ptr::null_mut())
}

/// Decodes and searches a binary `.srs` rule-set, returning a paginated JSON payload.
#[no_mangle]
pub unsafe extern "C" fn axiom_srs_inspect_file(
    path: *const c_char,
    search_query: *const c_char,
    type_filter: *const c_char,
    offset: usize,
    limit: usize,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let json = srs::inspect_srs_file_json(
            cstr_arg(path),
            cstr_arg(search_query),
            cstr_arg(type_filter),
            offset,
            limit,
        );
        into_raw_cstring(json)
    }))
    .unwrap_or(ptr::null_mut())
}

/// High-throughput native subscription parser (Share URIs, Base64 bundles, Clash YAML).
/// Returns null if input should fall back to Dart (e.g. raw `sing-box` JSON).
#[no_mangle]
pub unsafe extern "C" fn axiom_parse_subscription_json(
    raw_text: *const c_char,
    group_id: *const c_char,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        match subscription::parse_subscription_to_json(cstr_arg(raw_text), cstr_arg(group_id)) {
            Some(json) => into_raw_cstring(json),
            None => ptr::null_mut(),
        }
    }))
    .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn axiom_normalize_root_domain(
    host: *const c_char,
    fallback_ip: *const c_char,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        into_raw_cstring(telemetry::normalize_root_domain(
            cstr_arg(host),
            cstr_arg(fallback_ip),
        ))
    }))
    .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn axiom_health_record_sample(
    network_key: *const c_char,
    node_id: *const c_char,
    delay_ms: i32,
    now_sec: i64,
) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        health::record_sample(cstr_arg(network_key), cstr_arg(node_id), delay_ms, now_sec);
    }));
}

#[no_mangle]
pub unsafe extern "C" fn axiom_health_record_batch_json(
    network_key: *const c_char,
    samples_json: *const c_char,
    now_sec: i64,
) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        health::record_batch_json(cstr_arg(network_key), cstr_arg(samples_json), now_sec);
    }));
}

#[no_mangle]
pub unsafe extern "C" fn axiom_health_score_nodes_json(
    network_key: *const c_char,
    node_ids_json: *const c_char,
    now_sec: i64,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let json = health::score_nodes_json(
            cstr_arg(network_key),
            cstr_arg(node_ids_json),
            now_sec,
        );
        into_raw_cstring(json)
    }))
    .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub extern "C" fn axiom_health_export_json() -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| into_raw_cstring(health::export_json())))
        .unwrap_or(ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn axiom_health_import_json(raw_json: *const c_char) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        i32::from(health::import_json(cstr_arg(raw_json)))
    }))
    .unwrap_or(0)
}

#[no_mangle]
pub extern "C" fn axiom_health_clear() {
    let _ = catch_unwind(AssertUnwindSafe(health::clear));
}
