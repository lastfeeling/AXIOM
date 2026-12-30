//! RAII wrappers around raw Win32 handles (`HANDLE`, `SC_HANDLE`, `HKEY`, `HICON`,
//! `HDC`, `HGDIOBJ`, `HLOCAL`) and UTF-8 <-> UTF-16 string conversion helpers.

#![cfg(windows)]

use std::path::PathBuf;
use std::ptr;

use windows_sys::Win32::Foundation::{
    CloseHandle, GetLastError, LocalFree, FALSE, HANDLE, HLOCAL, INVALID_HANDLE_VALUE, MAX_PATH,
    TRUE,
};
use windows_sys::Win32::Graphics::Gdi::{DeleteDC, DeleteObject, HDC, HGDIOBJ};
use windows_sys::Win32::Security::{
    GetTokenInformation, TokenElevation, TOKEN_ELEVATION, TOKEN_QUERY,
};
use windows_sys::Win32::Storage::FileSystem::{
    GetFileAttributesW, FILE_ATTRIBUTE_DIRECTORY, INVALID_FILE_ATTRIBUTES,
};
use windows_sys::Win32::System::LibraryLoader::GetModuleFileNameW;
use windows_sys::Win32::System::Registry::{RegCloseKey, HKEY};
use windows_sys::Win32::System::Services::{CloseServiceHandle, SC_HANDLE};
use windows_sys::Win32::System::Threading::{GetCurrentProcess, OpenProcessToken};
use windows_sys::Win32::UI::WindowsAndMessaging::{DestroyIcon, HICON};

pub struct OwnedHandle(HANDLE);

// Safety: Kernel HANDLEs in Win32 are process-wide object table indices safe to transfer across threads.
unsafe impl Send for OwnedHandle {}
unsafe impl Sync for OwnedHandle {}

impl OwnedHandle {
    pub fn new(raw: HANDLE) -> Option<Self> {
        if raw.is_null() || raw == INVALID_HANDLE_VALUE {
            None
        } else {
            Some(Self(raw))
        }
    }

    pub fn raw(&self) -> HANDLE {
        self.0
    }

    pub fn into_raw(self) -> HANDLE {
        let h = self.0;
        std::mem::forget(self);
        h
    }
}

impl Drop for OwnedHandle {
    fn drop(&mut self) {
        if !self.0.is_null() && self.0 != INVALID_HANDLE_VALUE {
            unsafe {
                CloseHandle(self.0);
            }
        }
    }
}

pub struct OwnedScHandle(SC_HANDLE);

impl OwnedScHandle {
    pub fn new(raw: SC_HANDLE) -> Option<Self> {
        if raw.is_null() {
            None
        } else {
            Some(Self(raw))
        }
    }

    pub fn raw(&self) -> SC_HANDLE {
        self.0
    }
}

impl Drop for OwnedScHandle {
    fn drop(&mut self) {
        if !self.0.is_null() {
            unsafe {
                CloseServiceHandle(self.0);
            }
        }
    }
}

pub struct OwnedRegKey(HKEY);

impl OwnedRegKey {
    pub fn new(raw: HKEY) -> Option<Self> {
        if raw.is_null() {
            None
        } else {
            Some(Self(raw))
        }
    }

    pub fn raw(&self) -> HKEY {
        self.0
    }
}

impl Drop for OwnedRegKey {
    fn drop(&mut self) {
        if !self.0.is_null() {
            unsafe {
                RegCloseKey(self.0);
            }
        }
    }
}

pub struct OwnedIcon(pub HICON);

impl Drop for OwnedIcon {
    fn drop(&mut self) {
        if !self.0.is_null() {
            unsafe {
                DestroyIcon(self.0);
            }
        }
    }
}

pub struct OwnedDc(pub HDC);

impl Drop for OwnedDc {
    fn drop(&mut self) {
        if !self.0.is_null() {
            unsafe {
                DeleteDC(self.0);
            }
        }
    }
}

pub struct OwnedGdiObj(pub HGDIOBJ);

impl Drop for OwnedGdiObj {
    fn drop(&mut self) {
        if !self.0.is_null() {
            unsafe {
                DeleteObject(self.0);
            }
        }
    }
}

pub struct OwnedLocalMem(pub HLOCAL);

impl Drop for OwnedLocalMem {
    fn drop(&mut self) {
        if !self.0.is_null() {
            unsafe {
                LocalFree(self.0);
            }
        }
    }
}

/// Converts a UTF-8 string slice into a NUL-terminated UTF-16 `Vec<u16>`.
pub fn to_wide_nul(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

/// Decodes a NUL-terminated or bounded UTF-16 buffer into a Rust `String`.
pub fn from_wide_nul(buf: &[u16]) -> String {
    let end = buf.iter().position(|&c| c == 0).unwrap_or(buf.len());
    String::from_utf16_lossy(&buf[..end])
}

/// Safely decodes a NUL-terminated C UTF-8 pointer into `&str` (empty if null or invalid).
pub unsafe fn cstr_to_str<'a>(ptr: *const i8) -> &'a str {
    if ptr.is_null() {
        return "";
    }
    std::ffi::CStr::from_ptr(ptr).to_str().unwrap_or("")
}

pub fn file_exists_wide(wide_nul: &[u16]) -> bool {
    if wide_nul.len() <= 1 {
        return false;
    }
    let attrs = unsafe { GetFileAttributesW(wide_nul.as_ptr()) };
    attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0
}

pub fn get_current_exe_path() -> Option<PathBuf> {
    let mut buf = vec![0u16; (MAX_PATH as usize) * 4];
    let len = unsafe { GetModuleFileNameW(ptr::null_mut(), buf.as_mut_ptr(), buf.len() as u32) };
    if len == 0 || (len as usize) >= buf.len() {
        return None;
    }
    Some(PathBuf::from(String::from_utf16_lossy(&buf[..len as usize])))
}

pub fn is_current_process_admin() -> bool {
    let mut raw_token: HANDLE = ptr::null_mut();
    let opened = unsafe { OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut raw_token) };
    if opened == FALSE {
        return false;
    }
    let Some(token) = OwnedHandle::new(raw_token) else {
        return false;
    };
    let mut elev = TOKEN_ELEVATION { TokenIsElevated: 0 };
    let mut ret_len: u32 = 0;
    let ok = unsafe {
        GetTokenInformation(
            token.raw(),
            TokenElevation,
            (&mut elev as *mut TOKEN_ELEVATION).cast(),
            std::mem::size_of::<TOKEN_ELEVATION>() as u32,
            &mut ret_len,
        )
    };
    ok == TRUE && elev.TokenIsElevated != 0
}

pub fn last_os_error_code() -> u32 {
    unsafe { GetLastError() }
}
