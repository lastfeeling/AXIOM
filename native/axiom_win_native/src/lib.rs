//! C ABI exports for `axiom_win_native` linked into `AXIOM.exe` on Windows.

pub mod png_icon;
pub mod protocol;

#[cfg(windows)]
pub mod process_manager;
#[cfg(windows)]
pub mod shell_and_icons;
#[cfg(windows)]
pub mod system_proxy;
#[cfg(windows)]
pub mod tun_service;
#[cfg(windows)]
pub mod win32_raii;

#[cfg(windows)]
mod ffi_exports {
    use std::ffi::{c_char, CString};
    use std::ptr;

    use windows_sys::Win32::Foundation::HWND;

    use crate::protocol::UwpAppEntry;
    use crate::win32_raii::cstr_to_str;
    use crate::{process_manager, shell_and_icons, system_proxy, tun_service, win32_raii};

    #[repr(C)]
    pub struct AxiomByteBuf {
        pub ptr: *mut u8,
        pub len: usize,
        pub cap: usize,
    }

    impl AxiomByteBuf {
        pub fn empty() -> Self {
            Self {
                ptr: ptr::null_mut(),
                len: 0,
                cap: 0,
            }
        }

        pub fn from_vec(mut v: Vec<u8>) -> Self {
            if v.is_empty() {
                return Self::empty();
            }
            let buf = Self {
                ptr: v.as_mut_ptr(),
                len: v.len(),
                cap: v.capacity(),
            };
            std::mem::forget(v);
            buf
        }
    }

    #[repr(C)]
    pub struct AxiomPickedFile {
        pub ok: bool,
        pub name: *mut c_char,
        pub content: *mut c_char,
    }

    #[repr(C)]
    pub struct AxiomUwpItemC {
        pub sid: *mut c_char,
        pub display_name: *mut c_char,
        pub package_family: *mut c_char,
        pub exempt: bool,
    }

    #[repr(C)]
    pub struct AxiomUwpListC {
        pub ptr: *mut AxiomUwpItemC,
        pub len: usize,
        pub cap: usize,
    }

    fn into_c_string(s: String) -> *mut c_char {
        CString::new(s.replace('\0', ""))
            .unwrap_or_default()
            .into_raw()
    }

    #[no_mangle]
    pub unsafe extern "C" fn axiom_win_free_cstring(ptr: *mut c_char) {
        if !ptr.is_null() {
            drop(CString::from_raw(ptr));
        }
    }

    #[no_mangle]
    pub unsafe extern "C" fn axiom_win_free_byte_buf(buf: AxiomByteBuf) {
        if !buf.ptr.is_null() && buf.cap > 0 {
            drop(Vec::from_raw_parts(buf.ptr, buf.len, buf.cap));
        }
    }

    #[no_mangle]
    pub unsafe extern "C" fn axiom_win_free_picked_file(pf: AxiomPickedFile) {
        axiom_win_free_cstring(pf.name);
        axiom_win_free_cstring(pf.content);
    }

    #[no_mangle]
    pub unsafe extern "C" fn axiom_win_free_uwp_list(list: AxiomUwpListC) {
        if !list.ptr.is_null() && list.cap > 0 {
            let items = Vec::from_raw_parts(list.ptr, list.len, list.cap);
            for it in items {
                axiom_win_free_cstring(it.sid);
                axiom_win_free_cstring(it.display_name);
                axiom_win_free_cstring(it.package_family);
            }
        }
    }

    // ==================== CLI & Single-Instance Lifecycle ====================

    #[no_mangle]
    pub extern "C" fn axiom_win_tun_run_service_main() -> i32 {
        tun_service::run_service_main()
    }

    #[no_mangle]
    pub extern "C" fn axiom_win_tun_install_service() -> bool {
        tun_service::install_and_start_service()
    }

    #[no_mangle]
    pub extern "C" fn axiom_win_tun_uninstall_service() -> bool {
        tun_service::uninstall_service()
    }

    #[no_mangle]
    pub extern "C" fn axiom_win_proxy_run_watchdog(parent_pid: u32) -> i32 {
        system_proxy::run_proxy_crash_watchdog(parent_pid)
    }

    #[no_mangle]
    pub extern "C" fn axiom_win_proxy_cleanup_startup() {
        system_proxy::cleanup_residual_system_proxy();
    }

    #[no_mangle]
    pub unsafe extern "C" fn axiom_win_acquire_single_instance(
        is_elevated_relaunch: bool,
        deep_link_utf8: *const c_char,
    ) -> bool {
        shell_and_icons::acquire_or_wake_single_instance(
            is_elevated_relaunch,
            cstr_to_str(deep_link_utf8),
        )
    }

    #[no_mangle]
    pub extern "C" fn axiom_win_release_single_instance() {
        shell_and_icons::release_single_instance_mutex();
    }

    // ==================== TUN Service & UWP Loopback ====================

    #[no_mangle]
    pub unsafe extern "C" fn axiom_win_tun_query_status(
        out_installed: *mut bool,
        out_running: *mut bool,
    ) {
        let (inst, run) = tun_service::query_status();
        if !out_installed.is_null() {
            *out_installed = inst;
        }
        if !out_running.is_null() {
            *out_running = run;
        }
    }

    #[no_mangle]
    pub extern "C" fn axiom_win_tun_set_enabled_interactive(enable: bool) -> bool {
        tun_service::set_service_enabled_interactive(enable)
    }

    #[no_mangle]
    pub extern "C" fn axiom_win_uwp_list_apps() -> AxiomUwpListC {
        let entries: Vec<UwpAppEntry> = tun_service::list_uwp_loopback_apps();
        if entries.is_empty() {
            return AxiomUwpListC {
                ptr: ptr::null_mut(),
                len: 0,
                cap: 0,
            };
        }
        let mut c_items: Vec<AxiomUwpItemC> = entries
            .into_iter()
            .map(|e| AxiomUwpItemC {
                sid: into_c_string(e.sid),
                display_name: into_c_string(e.display_name),
                package_family: into_c_string(e.package_family),
                exempt: e.exempt,
            })
            .collect();
        let out = AxiomUwpListC {
            ptr: c_items.as_mut_ptr(),
            len: c_items.len(),
            cap: c_items.capacity(),
        };
        std::mem::forget(c_items);
        out
    }

    #[no_mangle]
    pub unsafe extern "C" fn axiom_win_uwp_set_exempt(
        sid_utf8: *const c_char,
        exempt: bool,
    ) -> bool {
        tun_service::set_uwp_loopback_exempt(cstr_to_str(sid_utf8), exempt)
    }

    // ==================== System Proxy ====================

    #[no_mangle]
    pub unsafe extern "C" fn axiom_win_proxy_enable(
        server_utf8: *const c_char,
        bypass_utf8: *const c_char,
    ) -> bool {
        system_proxy::enable_system_proxy(cstr_to_str(server_utf8), cstr_to_str(bypass_utf8))
    }

    #[no_mangle]
    pub extern "C" fn axiom_win_proxy_disable() -> bool {
        system_proxy::disable_system_proxy()
    }

    #[no_mangle]
    pub extern "C" fn axiom_win_proxy_is_managed() -> bool {
        system_proxy::is_system_proxy_managed_by_axiom()
    }

    // ==================== Process & Log Pipe Controller ====================

    #[no_mangle]
    pub extern "C" fn axiom_win_bridge_attach(hwnd: HWND) {
        process_manager::set_bridge_hwnd(hwnd);
        shell_and_icons::register_url_protocols();
    }

    #[no_mangle]
    pub extern "C" fn axiom_win_bridge_shutdown() {
        process_manager::mark_bridge_shutting_down();
        process_manager::stop_hidden_process(false);
        process_manager::stop_hidden_process(true);
        if system_proxy::is_system_proxy_managed_by_axiom() {
            let _ = system_proxy::disable_system_proxy();
        }
    }

    #[no_mangle]
    pub unsafe extern "C" fn axiom_win_core_start(
        hwnd: HWND,
        exe_path_utf8: *const c_char,
        args_utf8: *const c_char,
        work_dir_utf8: *const c_char,
        config_path_utf8: *const c_char,
        use_tun_service: bool,
        is_ephemeral: bool,
        out_error: *mut *mut c_char,
    ) -> bool {
        if !out_error.is_null() {
            *out_error = ptr::null_mut();
        }
        match process_manager::start_hidden_process(
            hwnd,
            cstr_to_str(exe_path_utf8),
            cstr_to_str(args_utf8),
            cstr_to_str(work_dir_utf8),
            cstr_to_str(config_path_utf8),
            use_tun_service,
            is_ephemeral,
        ) {
            Ok(()) => true,
            Err(err) => {
                if !out_error.is_null() {
                    *out_error = into_c_string(err);
                }
                false
            }
        }
    }

    #[no_mangle]
    pub extern "C" fn axiom_win_core_stop(is_ephemeral: bool) {
        process_manager::stop_hidden_process(is_ephemeral);
    }

    #[no_mangle]
    pub extern "C" fn axiom_win_core_on_exited(exited_pid: u32) -> bool {
        let was_main = process_manager::on_core_process_exited(exited_pid);
        if was_main && system_proxy::is_system_proxy_managed_by_axiom() {
            let _ = system_proxy::disable_system_proxy();
        }
        was_main
    }

    #[no_mangle]
    pub extern "C" fn axiom_win_core_drain_logs() -> *mut c_char {
        let joined = process_manager::drain_pending_logs_joined();
        if joined.is_empty() {
            ptr::null_mut()
        } else {
            into_c_string(joined)
        }
    }

    // ==================== Shell, Admin, Backdrop, Dialogs & Icons ====================

    #[no_mangle]
    pub extern "C" fn axiom_win_is_admin() -> bool {
        win32_raii::is_current_process_admin()
    }

    #[no_mangle]
    pub unsafe extern "C" fn axiom_win_relaunch_as_admin(extra_args_utf8: *const c_char) -> bool {
        shell_and_icons::relaunch_as_admin(cstr_to_str(extra_args_utf8))
    }

    #[no_mangle]
    pub extern "C" fn axiom_win_is_auto_start() -> bool {
        shell_and_icons::is_auto_start_enabled()
    }

    #[no_mangle]
    pub extern "C" fn axiom_win_set_auto_start(enabled: bool) -> bool {
        shell_and_icons::set_auto_start_enabled(enabled)
    }

    #[no_mangle]
    pub extern "C" fn axiom_win_apply_backdrop(
        hwnd: HWND,
        acrylic_enabled: bool,
        dark_mode_override: i32,
    ) {
        shell_and_icons::apply_window_backdrop(hwnd, acrylic_enabled, dark_mode_override);
    }

    #[no_mangle]
    pub unsafe extern "C" fn axiom_win_export_backup(
        hwnd: HWND,
        suggested_name_utf8: *const c_char,
        content_ptr: *const u8,
        content_len: usize,
    ) -> bool {
        let bytes = if content_ptr.is_null() || content_len == 0 {
            &[]
        } else {
            std::slice::from_raw_parts(content_ptr, content_len)
        };
        shell_and_icons::export_backup_file(hwnd, cstr_to_str(suggested_name_utf8), bytes)
    }

    #[no_mangle]
    pub extern "C" fn axiom_win_import_backup(hwnd: HWND) -> *mut c_char {
        match shell_and_icons::import_backup_file(hwnd) {
            Some(content) => into_c_string(content),
            None => ptr::null_mut(),
        }
    }

    #[no_mangle]
    pub extern "C" fn axiom_win_pick_profile(hwnd: HWND) -> AxiomPickedFile {
        match shell_and_icons::pick_profile_file(hwnd) {
            Some((name, content)) => AxiomPickedFile {
                ok: true,
                name: into_c_string(name),
                content: into_c_string(content),
            },
            None => AxiomPickedFile {
                ok: false,
                name: ptr::null_mut(),
                content: ptr::null_mut(),
            },
        }
    }

    #[no_mangle]
    pub unsafe extern "C" fn axiom_win_extract_process_icon_png(
        raw_path_utf8: *const c_char,
    ) -> AxiomByteBuf {
        let png = shell_and_icons::extract_process_icon_png(cstr_to_str(raw_path_utf8));
        AxiomByteBuf::from_vec(png)
    }
}

#[cfg(all(test, windows))]
mod win_tests {
    use crate::shell_and_icons::extract_process_icon_png;
    use crate::tun_service::query_status;
    use crate::win32_raii::{from_wide_nul, get_current_exe_path, to_wide_nul};

    #[test]
    fn wide_utf16_roundtrip_handles_cjk_and_paths() {
        let orig = "D:\\AXIOM\\\u{914D}\u{7F6E}\\sing-box.exe";
        let w = to_wide_nul(orig);
        assert_eq!(w.last(), Some(&0));
        assert_eq!(from_wide_nul(&w), orig);
    }

    #[test]
    fn queries_scm_and_extracts_explorer_icon_safely() {
        let (_installed, _running) = query_status();
        assert!(get_current_exe_path().is_some());
        let png = extract_process_icon_png("C:\\Windows\\explorer.exe");
        assert!(png.starts_with(&[0x89, b'P', b'N', b'G', b'\r', b'\n', 0x1A, b'\n']));
    }
}
