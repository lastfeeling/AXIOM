//! Windows shell integration: single-instance mutex & `WM_COPYDATA` deep-link wakeup,
//! DWM Acrylic backdrop, boot auto-start, URL scheme registration, native file dialogs,
//! and 32x32 RGBA32 PNG process icon extraction.

#![cfg(windows)]

use std::path::Path;
use std::ptr;
use std::sync::Mutex;

use windows_sys::Win32::Foundation::{
    ERROR_ALREADY_EXISTS, ERROR_FILE_NOT_FOUND, ERROR_SUCCESS, FALSE, GENERIC_READ, GENERIC_WRITE,
    HANDLE, HWND, MAX_PATH, TRUE,
};
use windows_sys::Win32::Graphics::Dwm::{DwmExtendFrameIntoClientArea, DwmSetWindowAttribute};
use windows_sys::Win32::Graphics::Gdi::{
    CreateCompatibleDC, CreateDIBSection, GetDC, ReleaseDC, SelectObject, BITMAPINFO,
    BITMAPINFOHEADER, BI_RGB, DIB_RGB_COLORS,
};
use windows_sys::Win32::Storage::FileSystem::{
    CreateFileW, GetFileAttributesW, GetFileSizeEx, ReadFile, SearchPathW, WriteFile,
    CREATE_ALWAYS, FILE_ATTRIBUTE_DIRECTORY, FILE_ATTRIBUTE_NORMAL, FILE_SHARE_READ,
    INVALID_FILE_ATTRIBUTES, OPEN_EXISTING,
};
use windows_sys::Win32::System::DataExchange::COPYDATASTRUCT;
use windows_sys::Win32::System::Diagnostics::ToolHelp::{
    CreateToolhelp32Snapshot, Process32FirstW, Process32NextW, PROCESSENTRY32W, TH32CS_SNAPPROCESS,
};
use windows_sys::Win32::System::Registry::{
    RegCreateKeyExW, RegDeleteValueW, RegGetValueW, RegOpenKeyExW, RegSetValueExW, HKEY,
    HKEY_CURRENT_USER, KEY_SET_VALUE, REG_SZ, RRF_RT_REG_DWORD, RRF_RT_REG_SZ,
};
use windows_sys::Win32::System::Threading::{
    CreateMutexW, OpenProcess, QueryFullProcessImageNameW, ReleaseMutex, Sleep,
    PROCESS_QUERY_LIMITED_INFORMATION,
};
use windows_sys::Win32::UI::Controls::Dialogs::{
    GetOpenFileNameW, GetSaveFileNameW, OFN_FILEMUSTEXIST, OFN_NOCHANGEDIR, OFN_OVERWRITEPROMPT,
    OFN_PATHMUSTEXIST, OPENFILENAMEW,
};
use windows_sys::Win32::UI::Controls::MARGINS;
use windows_sys::Win32::UI::Shell::{
    SHGetFileInfoW, ShellExecuteExW, SHELLEXECUTEINFOW, SHFILEINFOW, SHGFI_ICON, SHGFI_LARGEICON,
    SHGFI_USEFILEATTRIBUTES,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    DrawIconEx, FindWindowW, GetIconInfo, PostMessageW, SendMessageTimeoutW, DI_MASK, DI_NORMAL,
    ICONINFO, SMTO_ABORTIFHUNG, SW_SHOWNORMAL, WM_APP, WM_COPYDATA,
};

use crate::png_icon::{bgra_dib_to_straight_rgba, encode_rgba32_png};
use crate::win32_raii::{
    from_wide_nul, get_current_exe_path, last_os_error_code, to_wide_nul, OwnedDc, OwnedGdiObj,
    OwnedHandle, OwnedIcon, OwnedRegKey,
};

pub const SINGLE_INSTANCE_MUTEX_NAME: &str = "Local\\AXIOM_Desktop_SingleInstance_Mutex";
pub const COPY_DATA_DEEP_LINK_ID: usize = 0x4158_494D;
pub const WM_WAKE_EXISTING_WINDOW: u32 = WM_APP + 102;

const PERSONALIZE_REG_KEY: &str =
    "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
const AUTO_RUN_KEY: &str = "Software\\Microsoft\\Windows\\CurrentVersion\\Run";
const AUTO_RUN_VALUE: &str = "AXIOM";
const DWMWA_USE_IMMERSIVE_DARK_MODE: u32 = 20;
const DWMWA_SYSTEMBACKDROP_TYPE: u32 = 38;

static SINGLE_INSTANCE_MUTEX: Mutex<Option<OwnedHandle>> = Mutex::new(None);

pub fn acquire_or_wake_single_instance(is_elevated_relaunch: bool, deep_link: &str) -> bool {
    let mtx_w = to_wide_nul(SINGLE_INSTANCE_MUTEX_NAME);
    let max_attempts = if is_elevated_relaunch { 25 } else { 1 };
    let mut acquired: Option<OwnedHandle> = None;

    for _ in 0..max_attempts {
        let raw = unsafe { CreateMutexW(ptr::null(), TRUE, mtx_w.as_ptr()) };
        if let Some(h) = OwnedHandle::new(raw) {
            if last_os_error_code() != ERROR_ALREADY_EXISTS {
                acquired = Some(h);
                break;
            }
        }
        if is_elevated_relaunch {
            unsafe {
                Sleep(120);
            }
        }
    }

    if let Some(h) = acquired {
        if let Ok(mut slot) = SINGLE_INSTANCE_MUTEX.lock() {
            *slot = Some(h);
        }
        return true;
    }

    let cls_w = to_wide_nul("FLUTTER_RUNNER_WIN32_WINDOW");
    let title_w = to_wide_nul("AXIOM");
    let existing = unsafe { FindWindowW(cls_w.as_ptr(), title_w.as_ptr()) };
    if !existing.is_null() {
        if !deep_link.is_empty() {
            let cds = COPYDATASTRUCT {
                dwData: COPY_DATA_DEEP_LINK_ID,
                cbData: deep_link.len() as u32,
                lpData: deep_link.as_ptr() as *mut std::ffi::c_void,
            };
            let mut send_res: usize = 0;
            unsafe {
                SendMessageTimeoutW(
                    existing,
                    WM_COPYDATA,
                    0,
                    (&cds as *const COPYDATASTRUCT) as isize,
                    SMTO_ABORTIFHUNG,
                    1500,
                    &mut send_res,
                );
            }
        }
        unsafe {
            PostMessageW(existing, WM_WAKE_EXISTING_WINDOW, 0, 0);
        }
    }
    false
}

pub fn release_single_instance_mutex() {
    if let Ok(mut slot) = SINGLE_INSTANCE_MUTEX.lock() {
        if let Some(h) = slot.take() {
            unsafe {
                ReleaseMutex(h.raw());
            }
        }
    }
}

pub fn relaunch_as_admin(extra_args: &str) -> bool {
    let Some(exe) = get_current_exe_path() else {
        return false;
    };
    release_single_instance_mutex();

    let exe_w = to_wide_nul(&exe.to_string_lossy());
    let verb_w = to_wide_nul("runas");
    let args_w = to_wide_nul(extra_args);
    let mut sei: SHELLEXECUTEINFOW = unsafe { std::mem::zeroed() };
    sei.cbSize = std::mem::size_of::<SHELLEXECUTEINFOW>() as u32;
    sei.lpVerb = verb_w.as_ptr();
    sei.lpFile = exe_w.as_ptr();
    sei.lpParameters = args_w.as_ptr();
    sei.nShow = SW_SHOWNORMAL;

    if unsafe { ShellExecuteExW(&mut sei) } == FALSE {
        let mtx_w = to_wide_nul(SINGLE_INSTANCE_MUTEX_NAME);
        let raw = unsafe { CreateMutexW(ptr::null(), TRUE, mtx_w.as_ptr()) };
        if let (Some(h), Ok(mut slot)) = (OwnedHandle::new(raw), SINGLE_INSTANCE_MUTEX.lock()) {
            *slot = Some(h);
        }
        return false;
    }
    true
}

pub fn register_url_protocols() {
    let Some(exe) = get_current_exe_path() else {
        return;
    };
    let cmd = format!("\"{}\" \"%1\"", exe.to_string_lossy());
    let cmd_w = to_wide_nul(&cmd);
    let proto_desc_w = to_wide_nul("URL:AXIOM Protocol");
    let url_proto_name_w = to_wide_nul("URL Protocol");
    let empty_w = to_wide_nul("");

    for scheme in ["clash", "clashmeta", "sing-box", "axiom"] {
        let base_key = format!("Software\\Classes\\{scheme}");
        let base_w = to_wide_nul(&base_key);
        let mut raw_hk: HKEY = ptr::null_mut();
        if unsafe {
            RegCreateKeyExW(
                HKEY_CURRENT_USER,
                base_w.as_ptr(),
                0,
                ptr::null(),
                0,
                KEY_SET_VALUE,
                ptr::null(),
                &mut raw_hk,
                ptr::null_mut(),
            )
        } == ERROR_SUCCESS
        {
            if let Some(hk) = OwnedRegKey::new(raw_hk) {
                unsafe {
                    RegSetValueExW(
                        hk.raw(),
                        ptr::null(),
                        0,
                        REG_SZ,
                        proto_desc_w.as_ptr().cast(),
                        (proto_desc_w.len() * 2) as u32,
                    );
                    RegSetValueExW(
                        hk.raw(),
                        url_proto_name_w.as_ptr(),
                        0,
                        REG_SZ,
                        empty_w.as_ptr().cast(),
                        (empty_w.len() * 2) as u32,
                    );
                }
            }
        }

        let cmd_key = format!("{base_key}\\shell\\open\\command");
        let cmd_key_w = to_wide_nul(&cmd_key);
        let mut raw_cmd_hk: HKEY = ptr::null_mut();
        if unsafe {
            RegCreateKeyExW(
                HKEY_CURRENT_USER,
                cmd_key_w.as_ptr(),
                0,
                ptr::null(),
                0,
                KEY_SET_VALUE,
                ptr::null(),
                &mut raw_cmd_hk,
                ptr::null_mut(),
            )
        } == ERROR_SUCCESS
        {
            if let Some(hk_cmd) = OwnedRegKey::new(raw_cmd_hk) {
                unsafe {
                    RegSetValueExW(
                        hk_cmd.raw(),
                        ptr::null(),
                        0,
                        REG_SZ,
                        cmd_w.as_ptr().cast(),
                        (cmd_w.len() * 2) as u32,
                    );
                }
            }
        }
    }
}

pub fn apply_window_backdrop(hwnd: HWND, acrylic_enabled: bool, dark_mode_override: i32) {
    if hwnd.is_null() {
        return;
    }
    let use_dark: i32 = if dark_mode_override == 1 {
        TRUE
    } else if dark_mode_override == 0 {
        FALSE
    } else {
        let key_w = to_wide_nul(PERSONALIZE_REG_KEY);
        let val_w = to_wide_nul("AppsUseLightTheme");
        let mut light_mode: u32 = 1;
        let mut sz = std::mem::size_of::<u32>() as u32;
        let st = unsafe {
            RegGetValueW(
                HKEY_CURRENT_USER,
                key_w.as_ptr(),
                val_w.as_ptr(),
                RRF_RT_REG_DWORD,
                ptr::null_mut(),
                (&mut light_mode as *mut u32).cast(),
                &mut sz,
            )
        };
        if st == ERROR_SUCCESS && light_mode == 0 {
            TRUE
        } else {
            FALSE
        }
    };

    unsafe {
        DwmSetWindowAttribute(
            hwnd,
            DWMWA_USE_IMMERSIVE_DARK_MODE,
            (&use_dark as *const i32).cast(),
            std::mem::size_of::<i32>() as u32,
        );
        let margins = MARGINS {
            cxLeftWidth: 0,
            cxRightWidth: 0,
            cyTopHeight: 0,
            cyBottomHeight: 0,
        };
        DwmExtendFrameIntoClientArea(hwnd, &margins);
        let backdrop_type: i32 = if acrylic_enabled { 2 } else { 1 };
        DwmSetWindowAttribute(
            hwnd,
            DWMWA_SYSTEMBACKDROP_TYPE,
            (&backdrop_type as *const i32).cast(),
            std::mem::size_of::<i32>() as u32,
        );
    }
}

pub fn is_auto_start_enabled() -> bool {
    let key_w = to_wide_nul(AUTO_RUN_KEY);
    let val_w = to_wide_nul(AUTO_RUN_VALUE);
    let mut buf = [0u16; (MAX_PATH as usize) * 2];
    let mut sz = (buf.len() * 2) as u32;
    let st = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            key_w.as_ptr(),
            val_w.as_ptr(),
            RRF_RT_REG_SZ,
            ptr::null_mut(),
            buf.as_mut_ptr().cast(),
            &mut sz,
        )
    };
    st == ERROR_SUCCESS && buf[0] != 0
}

pub fn set_auto_start_enabled(enabled: bool) -> bool {
    let key_w = to_wide_nul(AUTO_RUN_KEY);
    let val_w = to_wide_nul(AUTO_RUN_VALUE);
    let mut raw_hk: HKEY = ptr::null_mut();
    if unsafe {
        RegOpenKeyExW(
            HKEY_CURRENT_USER,
            key_w.as_ptr(),
            0,
            KEY_SET_VALUE,
            &mut raw_hk,
        )
    } != ERROR_SUCCESS
    {
        return false;
    }
    let Some(hk) = OwnedRegKey::new(raw_hk) else {
        return false;
    };

    if enabled {
        let Some(exe) = get_current_exe_path() else {
            return false;
        };
        let quoted = format!("\"{}\"", exe.to_string_lossy());
        let quoted_w = to_wide_nul(&quoted);
        let st = unsafe {
            RegSetValueExW(
                hk.raw(),
                val_w.as_ptr(),
                0,
                REG_SZ,
                quoted_w.as_ptr().cast(),
                (quoted_w.len() * 2) as u32,
            )
        };
        st == ERROR_SUCCESS
    } else {
        let st = unsafe { RegDeleteValueW(hk.raw(), val_w.as_ptr()) };
        st == ERROR_SUCCESS || st == ERROR_FILE_NOT_FOUND
    }
}

pub fn export_backup_file(hwnd: HWND, suggested_name: &str, content: &[u8]) -> bool {
    let mut file_buf = vec![0u16; MAX_PATH as usize];
    for (i, ch) in suggested_name
        .encode_utf16()
        .take((MAX_PATH as usize) - 1)
        .enumerate()
    {
        file_buf[i] = ch;
    }
    let title_w = to_wide_nul("Export AXIOM Backup");
    let filter_w: Vec<u16> = "JSON Backup (*.json)\0*.json\0\0".encode_utf16().collect();
    let def_ext_w = to_wide_nul("json");

    let mut ofn: OPENFILENAMEW = unsafe { std::mem::zeroed() };
    ofn.lStructSize = std::mem::size_of::<OPENFILENAMEW>() as u32;
    ofn.hwndOwner = hwnd;
    ofn.lpstrTitle = title_w.as_ptr();
    ofn.lpstrFilter = filter_w.as_ptr();
    ofn.lpstrFile = file_buf.as_mut_ptr();
    ofn.nMaxFile = file_buf.len() as u32;
    ofn.lpstrDefExt = def_ext_w.as_ptr();
    ofn.Flags = OFN_OVERWRITEPROMPT | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;

    if unsafe { GetSaveFileNameW(&mut ofn) } == FALSE {
        return false;
    }

    let raw_h = unsafe {
        CreateFileW(
            file_buf.as_ptr(),
            GENERIC_WRITE,
            0,
            ptr::null(),
            CREATE_ALWAYS,
            FILE_ATTRIBUTE_NORMAL,
            ptr::null_mut(),
        )
    };
    let Some(file_h) = OwnedHandle::new(raw_h) else {
        return false;
    };
    if content.is_empty() {
        return true;
    }
    let mut written = 0u32;
    let ok = unsafe {
        WriteFile(
            file_h.raw(),
            content.as_ptr(),
            content.len() as u32,
            &mut written,
            ptr::null_mut(),
        )
    };
    ok == TRUE && written as usize == content.len()
}

fn read_dialog_selected_file(path_w: &[u16], max_bytes: i64) -> Option<String> {
    let raw_h = unsafe {
        CreateFileW(
            path_w.as_ptr(),
            GENERIC_READ,
            FILE_SHARE_READ,
            ptr::null(),
            OPEN_EXISTING,
            FILE_ATTRIBUTE_NORMAL,
            ptr::null_mut(),
        )
    };
    let file_h = OwnedHandle::new(raw_h)?;
    let mut size: i64 = 0;
    if unsafe { GetFileSizeEx(file_h.raw(), &mut size) } == FALSE || size < 0 || size > max_bytes {
        return None;
    }
    let mut buf = vec![0u8; size as usize];
    if !buf.is_empty() {
        let mut got = 0u32;
        let ok = unsafe {
            ReadFile(
                file_h.raw(),
                buf.as_mut_ptr(),
                buf.len() as u32,
                &mut got,
                ptr::null_mut(),
            )
        };
        if ok == FALSE || got as usize != buf.len() {
            return None;
        }
    }
    let slice = if buf.starts_with(&[0xEF, 0xBB, 0xBF]) {
        &buf[3..]
    } else {
        &buf[..]
    };
    Some(String::from_utf8_lossy(slice).into_owned())
}

pub fn import_backup_file(hwnd: HWND) -> Option<String> {
    let mut file_buf = vec![0u16; MAX_PATH as usize];
    let title_w = to_wide_nul("Import AXIOM Backup");
    let filter_w: Vec<u16> = "JSON Backup (*.json)\0*.json\0All Files (*.*)\0*.*\0\0"
        .encode_utf16()
        .collect();

    let mut ofn: OPENFILENAMEW = unsafe { std::mem::zeroed() };
    ofn.lStructSize = std::mem::size_of::<OPENFILENAMEW>() as u32;
    ofn.hwndOwner = hwnd;
    ofn.lpstrTitle = title_w.as_ptr();
    ofn.lpstrFilter = filter_w.as_ptr();
    ofn.lpstrFile = file_buf.as_mut_ptr();
    ofn.nMaxFile = file_buf.len() as u32;
    ofn.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;

    if unsafe { GetOpenFileNameW(&mut ofn) } == FALSE {
        return None;
    }
    read_dialog_selected_file(&file_buf, 64 * 1024 * 1024)
}

pub fn pick_profile_file(hwnd: HWND) -> Option<(String, String)> {
    let mut file_buf = vec![0u16; (MAX_PATH as usize) * 2];
    let title_w = to_wide_nul("Select Profile File");
    let filter_w: Vec<u16> = concat!(
        "Profile Files (*.yaml;*.yml;*.json;*.txt;*.conf)\0*.yaml;*.yml;*.json;*.txt;*.conf\0",
        "YAML Profiles (*.yaml;*.yml)\0*.yaml;*.yml\0",
        "All Files (*.*)\0*.*\0\0"
    )
    .encode_utf16()
    .collect();

    let mut ofn: OPENFILENAMEW = unsafe { std::mem::zeroed() };
    ofn.lStructSize = std::mem::size_of::<OPENFILENAMEW>() as u32;
    ofn.hwndOwner = hwnd;
    ofn.lpstrTitle = title_w.as_ptr();
    ofn.lpstrFilter = filter_w.as_ptr();
    ofn.lpstrFile = file_buf.as_mut_ptr();
    ofn.nMaxFile = file_buf.len() as u32;
    ofn.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;

    if unsafe { GetOpenFileNameW(&mut ofn) } == FALSE {
        return None;
    }
    let content = read_dialog_selected_file(&file_buf, 25 * 1024 * 1024)?;
    let full_path = from_wide_nul(&file_buf);
    let base_name = Path::new(&full_path)
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or(full_path);
    Some((base_name, content))
}

fn resolve_executable_path_if_bare(input: &str) -> String {
    if input.is_empty() {
        return String::new();
    }
    let input_w = to_wide_nul(input);
    let attrs = unsafe { GetFileAttributesW(input_w.as_ptr()) };
    if attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0 {
        return input.to_string();
    }

    let base = Path::new(input)
        .file_name()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_else(|| input.to_string());
    if base.is_empty() {
        return input.to_string();
    }

    let base_w = to_wide_nul(&base);
    let ext_w = to_wide_nul(".exe");
    let mut search_buf = [0u16; MAX_PATH as usize];
    let found = unsafe {
        SearchPathW(
            ptr::null(),
            base_w.as_ptr(),
            ext_w.as_ptr(),
            search_buf.len() as u32,
            search_buf.as_mut_ptr(),
            ptr::null_mut(),
        )
    };
    if found > 0 && (found as usize) < search_buf.len() {
        return String::from_utf16_lossy(&search_buf[..found as usize]);
    }

    let target_exe_low = if base.to_ascii_lowercase().ends_with(".exe") {
        base.to_ascii_lowercase()
    } else {
        format!("{}.exe", base.to_ascii_lowercase())
    };
    let base_low = base.to_ascii_lowercase();

    let snap_raw = unsafe { CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) };
    if let Some(snap) = OwnedHandle::new(snap_raw) {
        let mut pe: PROCESSENTRY32W = unsafe { std::mem::zeroed() };
        pe.dwSize = std::mem::size_of::<PROCESSENTRY32W>() as u32;
        if unsafe { Process32FirstW(snap.raw(), &mut pe) } == TRUE {
            loop {
                let exe_name = from_wide_nul(&pe.szExeFile).to_ascii_lowercase();
                if exe_name == target_exe_low || exe_name == base_low {
                    let proc_raw: HANDLE = unsafe {
                        OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pe.th32ProcessID)
                    };
                    if let Some(proc_h) = OwnedHandle::new(proc_raw) {
                        let mut full_buf = [0u16; (MAX_PATH as usize) * 2];
                        let mut cap = full_buf.len() as u32;
                        let ok = unsafe {
                            QueryFullProcessImageNameW(
                                proc_h.raw(),
                                0,
                                full_buf.as_mut_ptr(),
                                &mut cap,
                            )
                        };
                        if ok == TRUE && cap > 0 {
                            return String::from_utf16_lossy(&full_buf[..cap as usize]);
                        }
                    }
                }
                if unsafe { Process32NextW(snap.raw(), &mut pe) } == FALSE {
                    break;
                }
            }
        }
    }

    input.to_string()
}

pub fn extract_process_icon_png(raw_path: &str) -> Vec<u8> {
    let trimmed = raw_path.trim();
    if trimmed.is_empty() {
        return Vec::new();
    }
    let resolved = resolve_executable_path_if_bare(trimmed);
    let resolved_w = to_wide_nul(&resolved);
    let attrs = unsafe { GetFileAttributesW(resolved_w.as_ptr()) };
    let exists = attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0;

    let mut sfi: SHFILEINFOW = unsafe { std::mem::zeroed() };
    let mut flags = SHGFI_ICON | SHGFI_LARGEICON;
    if !exists {
        flags |= SHGFI_USEFILEATTRIBUTES;
    }
    let sh_res = unsafe {
        SHGetFileInfoW(
            resolved_w.as_ptr(),
            FILE_ATTRIBUTE_NORMAL,
            &mut sfi,
            std::mem::size_of::<SHFILEINFOW>() as u32,
            flags,
        )
    };
    if sh_res == 0 || sfi.hIcon.is_null() {
        return Vec::new();
    }
    let icon_guard = OwnedIcon(sfi.hIcon);

    const SIZE: i32 = 32;
    let mut bmi: BITMAPINFO = unsafe { std::mem::zeroed() };
    bmi.bmiHeader.biSize = std::mem::size_of::<BITMAPINFOHEADER>() as u32;
    bmi.bmiHeader.biWidth = SIZE;
    bmi.bmiHeader.biHeight = -SIZE; // top-down
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    let screen_dc = unsafe { GetDC(ptr::null_mut()) };
    let mem_dc = OwnedDc(unsafe { CreateCompatibleDC(screen_dc) });
    let mut dib_bits: *mut std::ffi::c_void = ptr::null_mut();
    let dib = OwnedGdiObj(unsafe {
        CreateDIBSection(
            mem_dc.0,
            &bmi,
            DIB_RGB_COLORS,
            &mut dib_bits,
            ptr::null_mut(),
            0,
        )
    });
    if !screen_dc.is_null() {
        unsafe {
            ReleaseDC(ptr::null_mut(), screen_dc);
        }
    }
    if mem_dc.0.is_null() || dib.0.is_null() || dib_bits.is_null() {
        return Vec::new();
    }

    let pixel_bytes = (SIZE * SIZE * 4) as usize;
    unsafe {
        ptr::write_bytes(dib_bits.cast::<u8>(), 0, pixel_bytes);
    }
    let old_bmp = unsafe { SelectObject(mem_dc.0, dib.0) };
    unsafe {
        DrawIconEx(
            mem_dc.0,
            0,
            0,
            icon_guard.0,
            SIZE,
            SIZE,
            0,
            ptr::null_mut(),
            DI_NORMAL,
        );
    }

    let bgra = unsafe { std::slice::from_raw_parts(dib_bits.cast::<u8>(), pixel_bytes) };
    let has_alpha = bgra.chunks_exact(4).any(|px| px[3] != 0);

    let mut mask_opaque = vec![255u8; (SIZE * SIZE) as usize];
    if !has_alpha {
        let mut ii: ICONINFO = unsafe { std::mem::zeroed() };
        if unsafe { GetIconInfo(icon_guard.0, &mut ii) } == TRUE {
            let _hbm_mask = OwnedGdiObj(ii.hbmMask);
            let _hbm_color = OwnedGdiObj(ii.hbmColor);
            if !ii.hbmMask.is_null() {
                let mask_dc = OwnedDc(unsafe { CreateCompatibleDC(mem_dc.0) });
                if !mask_dc.0.is_null() {
                    let mut mask_bits: *mut std::ffi::c_void = ptr::null_mut();
                    let mask_dib = OwnedGdiObj(unsafe {
                        CreateDIBSection(
                            mask_dc.0,
                            &bmi,
                            DIB_RGB_COLORS,
                            &mut mask_bits,
                            ptr::null_mut(),
                            0,
                        )
                    });
                    if !mask_dib.0.is_null() && !mask_bits.is_null() {
                        let old_m = unsafe { SelectObject(mask_dc.0, mask_dib.0) };
                        unsafe {
                            DrawIconEx(
                                mask_dc.0,
                                0,
                                0,
                                icon_guard.0,
                                SIZE,
                                SIZE,
                                0,
                                ptr::null_mut(),
                                DI_MASK,
                            );
                        }
                        let m_px = unsafe {
                            std::slice::from_raw_parts(mask_bits.cast::<u8>(), pixel_bytes)
                        };
                        for (idx, px) in m_px.chunks_exact(4).enumerate() {
                            mask_opaque[idx] = if px[0] > 128 && px[1] > 128 && px[2] > 128 {
                                0
                            } else {
                                255
                            };
                        }
                        unsafe {
                            SelectObject(mask_dc.0, old_m);
                        }
                    }
                }
            }
        }
    }

    let rgba = bgra_dib_to_straight_rgba(
        bgra,
        if has_alpha {
            None
        } else {
            Some(&mask_opaque)
        },
    );
    unsafe {
        SelectObject(mem_dc.0, old_bmp);
    }
    encode_rgba32_png(&rgba, SIZE as u32, SIZE as u32)
}
