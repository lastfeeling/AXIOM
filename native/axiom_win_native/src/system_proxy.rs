//! Windows System Proxy manager (`HKCU\...\Internet Settings` + `Software\AXIOM\ProxyGuard`)
//! paired with a 0%-CPU kernel-object watchdog (`AXIOM.exe --watch-proxy <pid>`) that rolls back
//! system proxy settings within <2 ms even if `AXIOM.exe` is forcibly killed via `taskkill /F`.

#![cfg(windows)]

use std::ptr;

use windows_sys::Win32::Foundation::{
    ERROR_ALREADY_EXISTS, ERROR_SUCCESS, FALSE, HANDLE, TRUE, WAIT_OBJECT_0,
};
use windows_sys::Win32::Networking::WinInet::{
    InternetSetOptionW, INTERNET_OPTION_REFRESH, INTERNET_OPTION_SETTINGS_CHANGED,
};
use windows_sys::Win32::System::Registry::{
    RegCreateKeyExW, RegDeleteValueW, RegGetValueW, RegOpenKeyExW, RegSetValueExW, HKEY,
    HKEY_CURRENT_USER, KEY_SET_VALUE, REG_DWORD, REG_SZ, RRF_RT_REG_DWORD, RRF_RT_REG_SZ,
};
use windows_sys::Win32::Storage::FileSystem::SYNCHRONIZE;
use windows_sys::Win32::System::Threading::{
    CreateEventW, CreateMutexW, CreateProcessW, GetCurrentProcessId, OpenEventW, OpenProcess,
    ResetEvent, SetEvent, WaitForMultipleObjects, CREATE_NO_WINDOW, CREATE_UNICODE_ENVIRONMENT,
    EVENT_MODIFY_STATE, INFINITE, PROCESS_INFORMATION, STARTF_USESHOWWINDOW, STARTUPINFOW,
};
use windows_sys::Win32::UI::WindowsAndMessaging::SW_HIDE;

use crate::win32_raii::{from_wide_nul, get_current_exe_path, to_wide_nul, OwnedHandle, OwnedRegKey};

const INTERNET_SETTINGS_KEY: &str =
    "Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings";
const AXIOM_GUARD_KEY: &str = "Software\\AXIOM\\ProxyGuard";
const RUN_ONCE_KEY: &str = "Software\\Microsoft\\Windows\\CurrentVersion\\RunOnce";
const RUN_ONCE_VALUE: &str = "AXIOMProxyCleanup";

fn stop_event_name(pid: u32) -> String {
    format!("Local\\AXIOM_ProxyWatch_Stop_{pid}")
}

fn active_mutex_name(pid: u32) -> String {
    format!("Local\\AXIOM_ProxyWatch_Active_{pid}")
}

fn refresh_wininet() {
    unsafe {
        InternetSetOptionW(ptr::null(), INTERNET_OPTION_SETTINGS_CHANGED, ptr::null(), 0);
        InternetSetOptionW(ptr::null(), INTERNET_OPTION_REFRESH, ptr::null(), 0);
    }
}

fn read_reg_dword(subkey: &str, value_name: &str) -> Option<u32> {
    let sub_w = to_wide_nul(subkey);
    let val_w = to_wide_nul(value_name);
    let mut out: u32 = 0;
    let mut sz = std::mem::size_of::<u32>() as u32;
    let status = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            sub_w.as_ptr(),
            val_w.as_ptr(),
            RRF_RT_REG_DWORD,
            ptr::null_mut(),
            (&mut out as *mut u32).cast(),
            &mut sz,
        )
    };
    if status == ERROR_SUCCESS {
        Some(out)
    } else {
        None
    }
}

fn read_reg_string(subkey: &str, value_name: &str) -> Option<String> {
    let sub_w = to_wide_nul(subkey);
    let val_w = to_wide_nul(value_name);
    let mut buf = vec![0u16; 2048];
    let mut byte_sz = (buf.len() * std::mem::size_of::<u16>()) as u32;
    let status = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            sub_w.as_ptr(),
            val_w.as_ptr(),
            RRF_RT_REG_SZ,
            ptr::null_mut(),
            buf.as_mut_ptr().cast(),
            &mut byte_sz,
        )
    };
    if status == ERROR_SUCCESS {
        Some(from_wide_nul(&buf))
    } else {
        None
    }
}

fn write_reg_dword(key: HKEY, name: &str, value: u32) -> bool {
    let name_w = to_wide_nul(name);
    let status = unsafe {
        RegSetValueExW(
            key,
            name_w.as_ptr(),
            0,
            REG_DWORD,
            (&value as *const u32).cast(),
            std::mem::size_of::<u32>() as u32,
        )
    };
    status == ERROR_SUCCESS
}

fn write_reg_string(key: HKEY, name: &str, value: &str) -> bool {
    let name_w = to_wide_nul(name);
    let val_w = to_wide_nul(value);
    let status = unsafe {
        RegSetValueExW(
            key,
            name_w.as_ptr(),
            0,
            REG_SZ,
            val_w.as_ptr().cast(),
            (val_w.len() * std::mem::size_of::<u16>()) as u32,
        )
    };
    status == ERROR_SUCCESS
}

fn delete_reg_value(key: HKEY, name: &str) {
    let name_w = to_wide_nul(name);
    unsafe {
        RegDeleteValueW(key, name_w.as_ptr());
    }
}

fn open_or_create_hkcu(subkey: &str, create: bool) -> Option<OwnedRegKey> {
    let sub_w = to_wide_nul(subkey);
    let mut raw: HKEY = ptr::null_mut();
    let status = unsafe {
        if create {
            RegCreateKeyExW(
                HKEY_CURRENT_USER,
                sub_w.as_ptr(),
                0,
                ptr::null(),
                0,
                KEY_SET_VALUE,
                ptr::null(),
                &mut raw,
                ptr::null_mut(),
            )
        } else {
            RegOpenKeyExW(HKEY_CURRENT_USER, sub_w.as_ptr(), 0, KEY_SET_VALUE, &mut raw)
        }
    };
    if status == ERROR_SUCCESS {
        OwnedRegKey::new(raw)
    } else {
        None
    }
}

pub fn is_system_proxy_managed_by_axiom() -> bool {
    read_reg_dword(AXIOM_GUARD_KEY, "ManagedByAxiom") == Some(1)
}

fn spawn_proxy_crash_watchdog_for_current_process() {
    let pid = unsafe { GetCurrentProcessId() };
    let ev_name = to_wide_nul(&stop_event_name(pid));
    // Ensure manual-reset stop event exists and is unsignaled before launching watchdog.
    let ev_raw = unsafe { CreateEventW(ptr::null(), TRUE, FALSE, ev_name.as_ptr()) };
    if let Some(ev) = OwnedHandle::new(ev_raw) {
        unsafe {
            ResetEvent(ev.raw());
        }
        // Keep a leaked/persistent handle in this process? No need: the child opens/creates it immediately,
        // or we can keep one static handle per session so the named event stays alive until watchdog attaches.
        static STOP_EVENT_HOLD: std::sync::OnceLock<OwnedHandle> = std::sync::OnceLock::new();
        let _ = STOP_EVENT_HOLD.set(ev);
        if let Some(held) = STOP_EVENT_HOLD.get() {
            unsafe {
                ResetEvent(held.raw());
            }
        }
    }

    let Some(exe) = get_current_exe_path() else {
        return;
    };
    let exe_str = exe.to_string_lossy();
    let cmd_str = format!("\"{exe_str}\" --watch-proxy {pid}");
    let mut cmd_w = to_wide_nul(&cmd_str);
    let exe_w = to_wide_nul(&exe_str);

    let mut si: STARTUPINFOW = unsafe { std::mem::zeroed() };
    si.cb = std::mem::size_of::<STARTUPINFOW>() as u32;
    si.dwFlags = STARTF_USESHOWWINDOW;
    si.wShowWindow = SW_HIDE as u16;
    let mut pi: PROCESS_INFORMATION = unsafe { std::mem::zeroed() };

    let ok = unsafe {
        CreateProcessW(
            exe_w.as_ptr(),
            cmd_w.as_mut_ptr(),
            ptr::null(),
            ptr::null(),
            FALSE,
            CREATE_NO_WINDOW | CREATE_UNICODE_ENVIRONMENT,
            ptr::null(),
            ptr::null(),
            &si,
            &mut pi,
        )
    };
    if ok == TRUE {
        drop(OwnedHandle::new(pi.hThread));
        drop(OwnedHandle::new(pi.hProcess));
    }
}

fn signal_proxy_watchdog_stop() {
    let pid = unsafe { GetCurrentProcessId() };
    let ev_name = to_wide_nul(&stop_event_name(pid));
    let raw = unsafe { OpenEventW(EVENT_MODIFY_STATE, FALSE, ev_name.as_ptr()) };
    if let Some(ev) = OwnedHandle::new(raw) {
        unsafe {
            SetEvent(ev.raw());
        }
    }
}

pub fn enable_system_proxy(server: &str, bypass: &str) -> bool {
    if !is_system_proxy_managed_by_axiom() {
        let prev_enable = read_reg_dword(INTERNET_SETTINGS_KEY, "ProxyEnable").unwrap_or(0);
        let prev_server = read_reg_string(INTERNET_SETTINGS_KEY, "ProxyServer");
        let prev_override = read_reg_string(INTERNET_SETTINGS_KEY, "ProxyOverride");
        let prev_pac = read_reg_string(INTERNET_SETTINGS_KEY, "AutoConfigURL");

        if let Some(guard) = open_or_create_hkcu(AXIOM_GUARD_KEY, true) {
            write_reg_dword(guard.raw(), "PrevProxyEnable", prev_enable);
            write_reg_dword(
                guard.raw(),
                "HasPrevServer",
                u32::from(prev_server.is_some()),
            );
            write_reg_dword(
                guard.raw(),
                "HasPrevOverride",
                u32::from(prev_override.is_some()),
            );
            write_reg_dword(
                guard.raw(),
                "HasPrevAutoConfig",
                u32::from(prev_pac.is_some()),
            );
            if let Some(s) = prev_server {
                write_reg_string(guard.raw(), "PrevProxyServer", &s);
            }
            if let Some(o) = prev_override {
                write_reg_string(guard.raw(), "PrevProxyOverride", &o);
            }
            if let Some(p) = prev_pac {
                write_reg_string(guard.raw(), "PrevAutoConfigUrl", &p);
            }
        }
    }

    let Some(inet) = open_or_create_hkcu(INTERNET_SETTINGS_KEY, false) else {
        return false;
    };
    let s1 = write_reg_dword(inet.raw(), "ProxyEnable", 1);
    let s2 = write_reg_string(inet.raw(), "ProxyServer", server);
    let s3 = write_reg_string(inet.raw(), "ProxyOverride", bypass);
    delete_reg_value(inet.raw(), "AutoConfigURL");
    drop(inet);

    if let Some(guard) = open_or_create_hkcu(AXIOM_GUARD_KEY, true) {
        write_reg_dword(guard.raw(), "ManagedByAxiom", 1);
    }

    // Power-loss fallback (`RunOnce`) + live 0%-CPU process crash watchdog (`--watch-proxy`)
    if let (Some(run_once), Some(exe)) = (
        open_or_create_hkcu(RUN_ONCE_KEY, true),
        get_current_exe_path(),
    ) {
        let cmd = format!("\"{}\" --cleanup-proxy", exe.to_string_lossy());
        write_reg_string(run_once.raw(), RUN_ONCE_VALUE, &cmd);
    }

    refresh_wininet();
    if s1 && s2 && s3 {
        spawn_proxy_crash_watchdog_for_current_process();
        true
    } else {
        false
    }
}

pub fn disable_system_proxy() -> bool {
    signal_proxy_watchdog_stop();
    rollback_system_proxy_registry()
}

fn rollback_system_proxy_registry() -> bool {
    if !is_system_proxy_managed_by_axiom() {
        return true;
    }

    let prev_enable = read_reg_dword(AXIOM_GUARD_KEY, "PrevProxyEnable").unwrap_or(0);
    let has_srv = read_reg_dword(AXIOM_GUARD_KEY, "HasPrevServer") == Some(1);
    let has_ovr = read_reg_dword(AXIOM_GUARD_KEY, "HasPrevOverride") == Some(1);
    let has_pac = read_reg_dword(AXIOM_GUARD_KEY, "HasPrevAutoConfig") == Some(1);
    let prev_srv = read_reg_string(AXIOM_GUARD_KEY, "PrevProxyServer").unwrap_or_default();
    let prev_ovr = read_reg_string(AXIOM_GUARD_KEY, "PrevProxyOverride").unwrap_or_default();
    let prev_pac = read_reg_string(AXIOM_GUARD_KEY, "PrevAutoConfigUrl").unwrap_or_default();

    let Some(inet) = open_or_create_hkcu(INTERNET_SETTINGS_KEY, false) else {
        return false;
    };
    let ok = write_reg_dword(inet.raw(), "ProxyEnable", prev_enable);
    if has_srv {
        write_reg_string(inet.raw(), "ProxyServer", &prev_srv);
    } else {
        delete_reg_value(inet.raw(), "ProxyServer");
    }
    if has_ovr {
        write_reg_string(inet.raw(), "ProxyOverride", &prev_ovr);
    } else {
        delete_reg_value(inet.raw(), "ProxyOverride");
    }
    if has_pac {
        write_reg_string(inet.raw(), "AutoConfigURL", &prev_pac);
    } else {
        delete_reg_value(inet.raw(), "AutoConfigURL");
    }
    drop(inet);

    if let Some(guard) = open_or_create_hkcu(AXIOM_GUARD_KEY, true) {
        write_reg_dword(guard.raw(), "ManagedByAxiom", 0);
    }
    if let Some(run_once) = open_or_create_hkcu(RUN_ONCE_KEY, false) {
        delete_reg_value(run_once.raw(), RUN_ONCE_VALUE);
    }

    refresh_wininet();
    ok
}

pub fn cleanup_residual_system_proxy() {
    if is_system_proxy_managed_by_axiom() {
        let _ = rollback_system_proxy_registry();
    }
}

/// Entry point for `AXIOM.exe --watch-proxy <parent_pid>`.
/// Sleeps at 0.00% CPU on kernel object handles until either:
/// - `<parent_pid>` exits/crashes -> immediately rolls back Windows System Proxy in <2 ms; or
/// - `Local\AXIOM_ProxyWatch_Stop_<parent_pid>` is signaled -> exits cleanly.
pub fn run_proxy_crash_watchdog(parent_pid: u32) -> i32 {
    if parent_pid == 0 {
        return 0;
    }

    // Deduplicate so at most one watchdog runs per parent PID.
    let mtx_w = to_wide_nul(&active_mutex_name(parent_pid));
    let mtx_raw = unsafe { CreateMutexW(ptr::null(), TRUE, mtx_w.as_ptr()) };
    let Some(_mtx) = OwnedHandle::new(mtx_raw) else {
        return 0;
    };
    if unsafe { windows_sys::Win32::Foundation::GetLastError() } == ERROR_ALREADY_EXISTS {
        return 0;
    }

    let parent_raw = unsafe { OpenProcess(SYNCHRONIZE, FALSE, parent_pid) };
    let Some(parent) = OwnedHandle::new(parent_raw) else {
        // Parent already died before we even attached -> rollback immediately!
        cleanup_residual_system_proxy();
        return 0;
    };

    let ev_w = to_wide_nul(&stop_event_name(parent_pid));
    let ev_raw = unsafe { CreateEventW(ptr::null(), TRUE, FALSE, ev_w.as_ptr()) };
    let Some(stop_ev) = OwnedHandle::new(ev_raw) else {
        let _ = unsafe { windows_sys::Win32::System::Threading::WaitForSingleObject(parent.raw(), INFINITE) };
        cleanup_residual_system_proxy();
        return 0;
    };

    let handles: [HANDLE; 2] = [parent.raw(), stop_ev.raw()];
    let wait_res = unsafe { WaitForMultipleObjects(2, handles.as_ptr(), FALSE, INFINITE) };
    if wait_res == WAIT_OBJECT_0 {
        // Parent process terminated without signaling stop_ev -> roll back system proxy now!
        cleanup_residual_system_proxy();
    }
    0
}
