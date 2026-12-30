//! RAII child-process supervisor (`sing-box.exe`, `mihomo.exe`, `xray.exe`) with JobObject
//! `KILL_ON_JOB_CLOSE`, coalesced Win32 `PostMessageW` log streaming, and graceful `CTRL_BREAK` teardown.

#![cfg(windows)]

use std::ptr;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Mutex, OnceLock};

use windows_sys::Win32::Foundation::{
    DuplicateHandle, DUPLICATE_SAME_ACCESS, FALSE, HANDLE, HANDLE_FLAG_INHERIT, HWND,
    SetHandleInformation, TRUE, WAIT_OBJECT_0,
};
use windows_sys::Win32::Security::SECURITY_ATTRIBUTES;
use windows_sys::Win32::Storage::FileSystem::ReadFile;
use windows_sys::Win32::System::Console::{
    AttachConsole, FreeConsole, GenerateConsoleCtrlEvent, GetConsoleWindow, GetStdHandle,
    SetConsoleCtrlHandler, CTRL_BREAK_EVENT, CTRL_C_EVENT, STD_INPUT_HANDLE,
};
use windows_sys::Win32::System::JobObjects::{
    AssignProcessToJobObject, CreateJobObjectW, JobObjectExtendedLimitInformation,
    SetInformationJobObject, JOBOBJECT_EXTENDED_LIMIT_INFORMATION,
    JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
};
use windows_sys::Win32::System::Pipes::CreatePipe;
use windows_sys::Win32::System::Threading::{
    CreateProcessW, GetCurrentProcess, GetExitCodeProcess, Sleep, TerminateProcess,
    WaitForSingleObject, CREATE_NEW_PROCESS_GROUP, CREATE_NO_WINDOW, CREATE_UNICODE_ENVIRONMENT,
    INFINITE, PROCESS_INFORMATION, STARTF_USESHOWWINDOW, STARTF_USESTDHANDLES, STARTUPINFOW,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{IsWindow, PostMessageW, SW_HIDE, WM_APP};

use crate::tun_service;
use crate::win32_raii::{
    is_current_process_admin, last_os_error_code, to_wide_nul, OwnedHandle,
};

pub const WM_CORE_PROCESS_EXITED: u32 = WM_APP + 103;
pub const WM_CORE_LOG_LINE: u32 = WM_APP + 104;

#[derive(Default)]
struct ManagedSlot {
    process: Option<OwnedHandle>,
    job: Option<OwnedHandle>,
    pid: u32,
    via_service: bool,
}

struct CoreController {
    main_core: Mutex<ManagedSlot>,
    ephemeral_core: Mutex<ManagedSlot>,
    pending_logs: Mutex<Vec<String>>,
    post_pending: AtomicBool,
    alive: AtomicBool,
    hwnd_bits: AtomicUsize,
}

static CONTROLLER: OnceLock<CoreController> = OnceLock::new();

fn controller() -> &'static CoreController {
    CONTROLLER.get_or_init(|| CoreController {
        main_core: Mutex::new(ManagedSlot::default()),
        ephemeral_core: Mutex::new(ManagedSlot::default()),
        pending_logs: Mutex::new(Vec::with_capacity(64)),
        post_pending: AtomicBool::new(false),
        alive: AtomicBool::new(true),
        hwnd_bits: AtomicUsize::new(0),
    })
}

pub fn set_bridge_hwnd(hwnd: HWND) {
    let ctrl = controller();
    ctrl.hwnd_bits.store(hwnd as usize, Ordering::Release);
    ctrl.alive.store(!hwnd.is_null(), Ordering::Release);
}

pub fn mark_bridge_shutting_down() {
    let ctrl = controller();
    ctrl.alive.store(false, Ordering::Release);
    ctrl.hwnd_bits.store(0, Ordering::Release);
}

unsafe extern "system" fn ctrl_break_guard(ctrl_type: u32) -> i32 {
    if ctrl_type == CTRL_C_EVENT || ctrl_type == CTRL_BREAK_EVENT {
        TRUE
    } else {
        FALSE
    }
}

fn try_graceful_terminate_child(pid: u32, process_handle: HANDLE, wait_ms: u32) -> bool {
    if pid == 0 || process_handle.is_null() {
        return false;
    }
    if unsafe { WaitForSingleObject(process_handle, 0) } == WAIT_OBJECT_0 {
        return true;
    }
    let had_console = unsafe { !GetConsoleWindow().is_null() };
    if had_console {
        unsafe {
            FreeConsole();
        }
    }
    let mut signaled = false;
    if unsafe { AttachConsole(pid) } == TRUE {
        unsafe {
            SetConsoleCtrlHandler(Some(ctrl_break_guard), TRUE);
            signaled = GenerateConsoleCtrlEvent(CTRL_BREAK_EVENT, pid) == TRUE;
            if signaled {
                Sleep(15);
            }
            FreeConsole();
            SetConsoleCtrlHandler(Some(ctrl_break_guard), FALSE);
        }
    }
    if !signaled {
        return false;
    }
    unsafe { WaitForSingleObject(process_handle, wait_ms) == WAIT_OBJECT_0 }
}

fn spawn_pipe_reader_thread(
    read_pipe: OwnedHandle,
    forward_logs: bool,
    notify_exit_on_eof: bool,
    service_pid: u32,
) {
    std::thread::spawn(move || {
        let ctrl = controller();
        let mut buf = [0u8; 2048];
        let mut leftover = Vec::<u8>::with_capacity(512);
        let mut bytes_read = 0u32;

        while unsafe {
            ReadFile(
                read_pipe.raw(),
                buf.as_mut_ptr(),
                buf.len() as u32,
                &mut bytes_read,
                ptr::null_mut(),
            )
        } == TRUE
            && bytes_read > 0
        {
            if !forward_logs || !ctrl.alive.load(Ordering::Acquire) {
                continue;
            }
            leftover.extend_from_slice(&buf[..bytes_read as usize]);
            let mut enqueued_any = false;
            while let Some(pos) = leftover.iter().position(|&b| b == b'\n') {
                let mut line_bytes: Vec<u8> = leftover.drain(..=pos).collect();
                if line_bytes.last() == Some(&b'\n') {
                    line_bytes.pop();
                }
                if line_bytes.last() == Some(&b'\r') {
                    line_bytes.pop();
                }
                if !line_bytes.is_empty() {
                    let line = String::from_utf8_lossy(&line_bytes).into_owned();
                    if let Ok(mut queue) = ctrl.pending_logs.lock() {
                        if queue.len() < 250 {
                            queue.push(line);
                            enqueued_any = true;
                        }
                    }
                }
            }

            if enqueued_any && ctrl.alive.load(Ordering::Acquire) {
                let hwnd = ctrl.hwnd_bits.load(Ordering::Acquire) as HWND;
                if !hwnd.is_null() && unsafe { IsWindow(hwnd) } == TRUE {
                    if !ctrl.post_pending.swap(true, Ordering::AcqRel) {
                        unsafe {
                            PostMessageW(hwnd, WM_CORE_LOG_LINE, 0, 0);
                        }
                    }
                }
            }
        }
        drop(read_pipe);

        if notify_exit_on_eof && service_pid != 0 {
            let hwnd = ctrl.hwnd_bits.load(Ordering::Acquire) as HWND;
            if !hwnd.is_null() && unsafe { IsWindow(hwnd) } == TRUE {
                unsafe {
                    PostMessageW(hwnd, WM_CORE_PROCESS_EXITED, service_pid as usize, 0);
                }
            }
        }
    });
}

fn spawn_process_wait_thread(wait_handle: OwnedHandle, pid: u32) {
    std::thread::spawn(move || {
        unsafe {
            WaitForSingleObject(wait_handle.raw(), INFINITE);
        }
        let mut code = 0u32;
        unsafe {
            GetExitCodeProcess(wait_handle.raw(), &mut code);
        }
        drop(wait_handle);

        let hwnd = controller().hwnd_bits.load(Ordering::Acquire) as HWND;
        if !hwnd.is_null() && unsafe { IsWindow(hwnd) } == TRUE {
            unsafe {
                PostMessageW(hwnd, WM_CORE_PROCESS_EXITED, pid as usize, code as isize);
            }
        }
    });
}

pub fn start_hidden_process(
    hwnd: HWND,
    exe_path: &str,
    args: &str,
    work_dir: &str,
    config_path: &str,
    use_tun_service: bool,
    is_ephemeral: bool,
) -> Result<(), String> {
    if !hwnd.is_null() {
        set_bridge_hwnd(hwnd);
    }
    stop_hidden_process(is_ephemeral);

    let ctrl = controller();

    if !is_ephemeral
        && use_tun_service
        && !config_path.is_empty()
        && tun_service::is_service_running()
    {
        match tun_service::start_core_via_service(config_path, work_dir) {
            Ok((svc_pipe, svc_pid)) => {
                let effective_pid = svc_pid.max(1);
                if let Ok(mut slot) = ctrl.main_core.lock() {
                    slot.process = None;
                    slot.job = None;
                    slot.pid = effective_pid;
                    slot.via_service = true;
                }
                spawn_pipe_reader_thread(svc_pipe, true, true, effective_pid);
                return Ok(());
            }
            Err(err) => {
                if !is_current_process_admin() {
                    return Err(err);
                }
            }
        }
    }

    let sa = SECURITY_ATTRIBUTES {
        nLength: std::mem::size_of::<SECURITY_ATTRIBUTES>() as u32,
        lpSecurityDescriptor: ptr::null_mut(),
        bInheritHandle: TRUE,
    };
    let mut r_raw: HANDLE = ptr::null_mut();
    let mut w_raw: HANDLE = ptr::null_mut();
    if unsafe { CreatePipe(&mut r_raw, &mut w_raw, &sa, 0) } == FALSE {
        return Err("CreatePipe failed".to_string());
    }
    let Some(read_pipe) = OwnedHandle::new(r_raw) else {
        drop(OwnedHandle::new(w_raw));
        return Err("CreatePipe invalid read handle".to_string());
    };
    let Some(write_pipe) = OwnedHandle::new(w_raw) else {
        return Err("CreatePipe invalid write handle".to_string());
    };
    unsafe {
        SetHandleInformation(read_pipe.raw(), HANDLE_FLAG_INHERIT, 0);
    }

    let job = OwnedHandle::new(unsafe { CreateJobObjectW(ptr::null(), ptr::null()) });
    if let Some(ref j) = job {
        let mut jeli: JOBOBJECT_EXTENDED_LIMIT_INFORMATION = unsafe { std::mem::zeroed() };
        jeli.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        unsafe {
            SetInformationJobObject(
                j.raw(),
                JobObjectExtendedLimitInformation,
                (&jeli as *const JOBOBJECT_EXTENDED_LIMIT_INFORMATION).cast(),
                std::mem::size_of::<JOBOBJECT_EXTENDED_LIMIT_INFORMATION>() as u32,
            );
        }
    }

    let cmd_line = format!("\"{exe_path}\" {args}");
    let exe_w = to_wide_nul(exe_path);
    let mut cmd_w = to_wide_nul(&cmd_line);
    let work_w = if work_dir.is_empty() {
        None
    } else {
        Some(to_wide_nul(work_dir))
    };

    let mut si: STARTUPINFOW = unsafe { std::mem::zeroed() };
    si.cb = std::mem::size_of::<STARTUPINFOW>() as u32;
    si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
    si.wShowWindow = SW_HIDE as u16;
    si.hStdOutput = write_pipe.raw();
    si.hStdError = write_pipe.raw();
    si.hStdInput = unsafe { GetStdHandle(STD_INPUT_HANDLE) };

    let mut pi: PROCESS_INFORMATION = unsafe { std::mem::zeroed() };
    let created = unsafe {
        CreateProcessW(
            exe_w.as_ptr(),
            cmd_w.as_mut_ptr(),
            ptr::null(),
            ptr::null(),
            TRUE,
            CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP | CREATE_UNICODE_ENVIRONMENT,
            ptr::null(),
            work_w.as_ref().map_or(ptr::null(), |w| w.as_ptr()),
            &si,
            &mut pi,
        )
    };
    drop(write_pipe);

    if created == FALSE {
        let code = last_os_error_code();
        return Err(format!("CreateProcessW failed with code {code}"));
    }

    drop(OwnedHandle::new(pi.hThread));
    let Some(proc_h) = OwnedHandle::new(pi.hProcess) else {
        return Err("CreateProcessW returned null process handle".to_string());
    };
    if let Some(ref j) = job {
        unsafe {
            AssignProcessToJobObject(j.raw(), proc_h.raw());
        }
    }

    let spawned_pid = pi.dwProcessId;
    let wait_handle = if !is_ephemeral {
        let mut dup_raw: HANDLE = ptr::null_mut();
        let cur = unsafe { GetCurrentProcess() };
        let dup_ok = unsafe {
            DuplicateHandle(
                cur,
                proc_h.raw(),
                cur,
                &mut dup_raw,
                0,
                FALSE,
                DUPLICATE_SAME_ACCESS,
            )
        };
        if dup_ok == TRUE {
            OwnedHandle::new(dup_raw)
        } else {
            None
        }
    } else {
        None
    };

    let slot_mutex = if is_ephemeral {
        &ctrl.ephemeral_core
    } else {
        &ctrl.main_core
    };
    if let Ok(mut slot) = slot_mutex.lock() {
        slot.process = Some(proc_h);
        slot.job = job;
        slot.pid = spawned_pid;
        slot.via_service = false;
    }

    spawn_pipe_reader_thread(read_pipe, !is_ephemeral, false, 0);
    if let Some(wh) = wait_handle {
        spawn_process_wait_thread(wh, spawned_pid);
    }
    Ok(())
}

pub fn stop_hidden_process(is_ephemeral: bool) {
    let ctrl = controller();
    let slot_mutex = if is_ephemeral {
        &ctrl.ephemeral_core
    } else {
        &ctrl.main_core
    };
    let local = {
        let Ok(mut guard) = slot_mutex.lock() else {
            return;
        };
        std::mem::take(&mut *guard)
    };

    if local.via_service {
        let _ = tun_service::stop_core_via_service();
        return;
    }

    if let Some(proc_h) = local.process {
        let grace_ms = if is_ephemeral { 500 } else { 1800 };
        if !try_graceful_terminate_child(local.pid, proc_h.raw(), grace_ms) {
            unsafe {
                TerminateProcess(proc_h.raw(), 0);
                WaitForSingleObject(proc_h.raw(), 300);
            }
        }
    }
    // `local.process` and `local.job` drop automatically via RAII here.
}

pub fn on_core_process_exited(exited_pid: u32) -> bool {
    if exited_pid == 0 {
        return false;
    }
    let ctrl = controller();
    let Ok(mut slot) = ctrl.main_core.lock() else {
        return false;
    };
    if slot.pid != 0 && slot.pid == exited_pid {
        *slot = ManagedSlot::default();
        true
    } else {
        false
    }
}

/// Atomically drains pending stdout/stderr lines joined by `\n` and clears `post_pending`.
pub fn drain_pending_logs_joined() -> String {
    let ctrl = controller();
    let mut batch = Vec::new();
    if let Ok(mut queue) = ctrl.pending_logs.lock() {
        std::mem::swap(&mut batch, &mut *queue);
        ctrl.post_pending.store(false, Ordering::Release);
    }
    batch.join("\n")
}
