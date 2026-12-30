//! Memory-safe Windows `AXIOMTunService` SCM controller, overlapped Named Pipe IPC server & client,
//! RAII `sing-box.exe` child JobObject supervisor, and UWP AppContainer Loopback Exemption manager.

#![cfg(windows)]

use std::path::PathBuf;
use std::ptr;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::Mutex;

use windows_sys::Win32::Foundation::{
    ERROR_IO_PENDING, ERROR_PIPE_CONNECTED, ERROR_SERVICE_ALREADY_RUNNING,
    ERROR_SERVICE_DOES_NOT_EXIST, ERROR_SERVICE_MARKED_FOR_DELETE, ERROR_SUCCESS, FALSE,
    GENERIC_READ, GENERIC_WRITE, HANDLE, HANDLE_FLAG_INHERIT, NO_ERROR, SetHandleInformation, TRUE,
    WAIT_OBJECT_0,
};
use windows_sys::Win32::Security::Authorization::{
    ConvertStringSecurityDescriptorToSecurityDescriptorW, SDDL_REVISION_1,
};
use windows_sys::Win32::Security::{PSECURITY_DESCRIPTOR, SECURITY_ATTRIBUTES};
use windows_sys::Win32::Storage::FileSystem::{
    CreateFileW, FlushFileBuffers, ReadFile, WriteFile, DELETE, FILE_FLAG_OVERLAPPED,
    OPEN_EXISTING, PIPE_ACCESS_DUPLEX,
};
use windows_sys::Win32::System::Console::{
    AllocConsole, GenerateConsoleCtrlEvent, SetConsoleCtrlHandler, CTRL_BREAK_EVENT,
};
use windows_sys::Win32::System::IO::{CancelIoEx, GetOverlappedResult, OVERLAPPED};
use windows_sys::Win32::System::JobObjects::{
    AssignProcessToJobObject, CreateJobObjectW, JobObjectExtendedLimitInformation,
    SetInformationJobObject, JOBOBJECT_EXTENDED_LIMIT_INFORMATION,
    JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
};
use windows_sys::Win32::System::Pipes::{
    ConnectNamedPipe, CreateNamedPipeW, CreatePipe, DisconnectNamedPipe, WaitNamedPipeW,
    PIPE_READMODE_BYTE, PIPE_TYPE_BYTE, PIPE_UNLIMITED_INSTANCES, PIPE_WAIT,
};
use windows_sys::Win32::System::Registry::{
    RegEnumKeyExW, RegGetValueW, RegOpenKeyExW, HKEY, HKEY_CURRENT_USER, KEY_READ, RRF_RT_REG_SZ,
};
use windows_sys::Win32::System::Services::{
    ChangeServiceConfig2W, ChangeServiceConfigW, ControlService, CreateServiceW, DeleteService,
    OpenSCManagerW, OpenServiceW, QueryServiceStatus, RegisterServiceCtrlHandlerExW,
    SetServiceStatus, StartServiceCtrlDispatcherW, StartServiceW, SC_MANAGER_ALL_ACCESS,
    SERVICE_ACCEPT_SHUTDOWN, SERVICE_ACCEPT_STOP, SERVICE_ALL_ACCESS, SERVICE_AUTO_START,
    SERVICE_CONFIG_DESCRIPTION, SERVICE_CONTROL_INTERROGATE, SERVICE_CONTROL_SHUTDOWN,
    SERVICE_CONTROL_STOP, SERVICE_DESCRIPTIONW, SERVICE_ERROR_NORMAL, SERVICE_QUERY_STATUS,
    SERVICE_RUNNING, SERVICE_START_PENDING, SERVICE_STATUS, SERVICE_STATUS_HANDLE, SERVICE_STOP,
    SERVICE_STOPPED, SERVICE_STOP_PENDING, SERVICE_TABLE_ENTRYW, SERVICE_WIN32_OWN_PROCESS,
};
use windows_sys::Win32::System::Threading::{
    CreateEventW, CreateProcessW, GetExitCodeProcess, SetEvent, Sleep, TerminateProcess,
    WaitForMultipleObjects, WaitForSingleObject, CREATE_NEW_PROCESS_GROUP, CREATE_NO_WINDOW,
    CREATE_UNICODE_ENVIRONMENT, INFINITE, PROCESS_INFORMATION, STARTF_USESHOWWINDOW,
    STARTF_USESTDHANDLES, STARTUPINFOW,
};
use windows_sys::Win32::UI::Shell::{ShellExecuteExW, SEE_MASK_NOCLOSEPROCESS, SHELLEXECUTEINFOW};
use windows_sys::Win32::UI::WindowsAndMessaging::SW_HIDE;

use crate::protocol::{
    build_uwp_entry, is_safe_service_config_request, is_safe_uwp_sid, parse_tun_pipe_command,
    TunPipeCommand, UwpAppEntry,
};
use crate::win32_raii::{
    file_exists_wide, from_wide_nul, get_current_exe_path, is_current_process_admin,
    last_os_error_code, to_wide_nul, OwnedHandle, OwnedLocalMem, OwnedRegKey, OwnedScHandle,
};

pub const SERVICE_NAME: &str = "AXIOMTunService";
pub const PIPE_NAME: &str = "\\\\.\\pipe\\AXIOM_TunService_v1";

struct ServiceManagedCore {
    process: Option<OwnedHandle>,
    job: Option<OwnedHandle>,
    pid: u32,
}

static SERVICE_CORE: Mutex<ServiceManagedCore> = Mutex::new(ServiceManagedCore {
    process: None,
    job: None,
    pid: 0,
});

static G_STATUS_HANDLE: AtomicU32 = AtomicU32::new(0);
// On x64, store pointer-sized handles safely via AtomicUsize:
static G_STATUS_HANDLE_PTR: std::sync::atomic::AtomicUsize =
    std::sync::atomic::AtomicUsize::new(0);
static G_STOP_EVENT_PTR: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
static G_CHECKPOINT: AtomicU32 = AtomicU32::new(1);

fn resolve_trusted_singbox_path() -> Option<PathBuf> {
    let exe = get_current_exe_path()?;
    let dir = exe.parent()?;
    let direct = dir.join("sing-box.exe");
    if direct.is_file() {
        return Some(direct);
    }
    let cores = dir.join("cores").join("sing-box.exe");
    if cores.is_file() {
        return Some(cores);
    }
    None
}

fn stop_active_service_core(only_if_pid: u32) {
    let (proc_opt, _job_opt, pid) = {
        let Ok(mut guard) = SERVICE_CORE.lock() else {
            return;
        };
        if guard.process.is_none() {
            return;
        }
        if only_if_pid != 0 && guard.pid != only_if_pid {
            return;
        }
        (guard.process.take(), guard.job.take(), guard.pid)
    };

    if let Some(proc_h) = proc_opt {
        unsafe {
            GenerateConsoleCtrlEvent(CTRL_BREAK_EVENT, pid);
            if WaitForSingleObject(proc_h.raw(), 900) != WAIT_OBJECT_0 {
                TerminateProcess(proc_h.raw(), 0);
                WaitForSingleObject(proc_h.raw(), 300);
            }
        }
    }
}

fn overlapped_write_all(pipe: HANDLE, data: &[u8]) -> bool {
    let mut offset = 0usize;
    while offset < data.len() {
        let ev_raw = unsafe { CreateEventW(ptr::null(), TRUE, FALSE, ptr::null()) };
        let Some(ev) = OwnedHandle::new(ev_raw) else {
            return false;
        };
        let mut ov: OVERLAPPED = unsafe { std::mem::zeroed() };
        ov.hEvent = ev.raw();
        let mut written: u32 = 0;
        let chunk_len = (data.len() - offset).min(64 * 1024) as u32;
        let ok = unsafe {
            WriteFile(
                pipe,
                data[offset..].as_ptr(),
                chunk_len,
                &mut written,
                &mut ov,
            )
        };
        if ok == FALSE {
            if last_os_error_code() != ERROR_IO_PENDING {
                return false;
            }
            let waited = unsafe { WaitForSingleObject(ev.raw(), 4000) == WAIT_OBJECT_0 };
            let got = waited
                && unsafe { GetOverlappedResult(pipe, &ov, &mut written, FALSE) == TRUE };
            if !got {
                unsafe {
                    CancelIoEx(pipe, &ov);
                }
                return false;
            }
        }
        if written == 0 {
            return false;
        }
        offset += written as usize;
    }
    true
}

fn overlapped_read_line(pipe: HANDLE, max_len: usize) -> Option<String> {
    let mut bytes = Vec::with_capacity(128);
    while bytes.len() < max_len {
        let ev_raw = unsafe { CreateEventW(ptr::null(), TRUE, FALSE, ptr::null()) };
        let ev = OwnedHandle::new(ev_raw)?;
        let mut ov: OVERLAPPED = unsafe { std::mem::zeroed() };
        ov.hEvent = ev.raw();
        let mut ch = 0u8;
        let mut got: u32 = 0;
        let ok = unsafe { ReadFile(pipe, &mut ch, 1, &mut got, &mut ov) };
        if ok == FALSE {
            if last_os_error_code() != ERROR_IO_PENDING {
                return None;
            }
            let waited = unsafe { WaitForSingleObject(ev.raw(), 5000) == WAIT_OBJECT_0 };
            let done =
                waited && unsafe { GetOverlappedResult(pipe, &ov, &mut got, FALSE) == TRUE };
            if !done {
                unsafe {
                    CancelIoEx(pipe, &ov);
                }
                return None;
            }
        }
        if got == 0 {
            return None;
        }
        if ch == b'\n' {
            if bytes.last() == Some(&b'\r') {
                bytes.pop();
            }
            return String::from_utf8(bytes).ok();
        }
        bytes.push(ch);
    }
    None
}

struct PipeClientGuard(OwnedHandle);

impl Drop for PipeClientGuard {
    fn drop(&mut self) {
        unsafe {
            FlushFileBuffers(self.0.raw());
            DisconnectNamedPipe(self.0.raw());
        }
    }
}

fn handle_pipe_client(client_pipe: OwnedHandle) {
    let guard = PipeClientGuard(client_pipe);
    let pipe = guard.0.raw();

    let Some(line) = overlapped_read_line(pipe, 4096) else {
        return;
    };

    match parse_tun_pipe_command(&line) {
        TunPipeCommand::Ping => {
            let _ = overlapped_write_all(pipe, b"OK\n");
        }
        TunPipeCommand::Stop => {
            stop_active_service_core(0);
            let _ = overlapped_write_all(pipe, b"OK\n");
        }
        TunPipeCommand::Start {
            config_path,
            work_dir,
        } => {
            let cfg_w = to_wide_nul(&config_path);
            if !is_safe_service_config_request(&config_path, &work_dir)
                || !file_exists_wide(&cfg_w)
            {
                let _ = overlapped_write_all(pipe, b"ERR\tInvalid or missing config.json path\n");
                return;
            }

            let Some(sb_exe) = resolve_trusted_singbox_path() else {
                let _ = overlapped_write_all(
                    pipe,
                    b"ERR\tTrusted sing-box.exe not found in service directory\n",
                );
                return;
            };

            stop_active_service_core(0);

            let sa = SECURITY_ATTRIBUTES {
                nLength: std::mem::size_of::<SECURITY_ATTRIBUTES>() as u32,
                lpSecurityDescriptor: ptr::null_mut(),
                bInheritHandle: TRUE,
            };
            let mut raw_read: HANDLE = ptr::null_mut();
            let mut raw_write: HANDLE = ptr::null_mut();
            if unsafe { CreatePipe(&mut raw_read, &mut raw_write, &sa, 0) } == FALSE {
                let _ = overlapped_write_all(pipe, b"ERR\tCreatePipe failed\n");
                return;
            }
            let Some(out_read) = OwnedHandle::new(raw_read) else {
                drop(OwnedHandle::new(raw_write));
                return;
            };
            let Some(out_write) = OwnedHandle::new(raw_write) else {
                return;
            };
            unsafe {
                SetHandleInformation(out_read.raw(), HANDLE_FLAG_INHERIT, 0);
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

            let sb_str = sb_exe.to_string_lossy();
            let cmd = if work_dir.is_empty() {
                format!("\"{sb_str}\" run -c \"{config_path}\"")
            } else {
                format!("\"{sb_str}\" run -c \"{config_path}\" -D \"{work_dir}\"")
            };
            let sb_w = to_wide_nul(&sb_str);
            let mut cmd_w = to_wide_nul(&cmd);
            let work_w = if work_dir.is_empty() {
                None
            } else {
                Some(to_wide_nul(&work_dir))
            };

            let mut si: STARTUPINFOW = unsafe { std::mem::zeroed() };
            si.cb = std::mem::size_of::<STARTUPINFOW>() as u32;
            si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
            si.wShowWindow = SW_HIDE as u16;
            si.hStdOutput = out_write.raw();
            si.hStdError = out_write.raw();
            si.hStdInput = ptr::null_mut();

            let mut pi: PROCESS_INFORMATION = unsafe { std::mem::zeroed() };
            let created = unsafe {
                CreateProcessW(
                    sb_w.as_ptr(),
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
            drop(out_write);

            if created == FALSE {
                let err = last_os_error_code();
                let msg = format!("ERR\tCreateProcessW failed ({err})\n");
                let _ = overlapped_write_all(pipe, msg.as_bytes());
                return;
            }

            drop(OwnedHandle::new(pi.hThread));
            let Some(proc_h) = OwnedHandle::new(pi.hProcess) else {
                return;
            };
            if let Some(ref j) = job {
                unsafe {
                    AssignProcessToJobObject(j.raw(), proc_h.raw());
                }
            }
            let spawned_pid = pi.dwProcessId;
            if let Ok(mut slot) = SERVICE_CORE.lock() {
                slot.process = Some(proc_h);
                slot.job = job;
                slot.pid = spawned_pid;
            }

            let ok_msg = format!("OK\t{spawned_pid}\n");
            if !overlapped_write_all(pipe, ok_msg.as_bytes()) {
                stop_active_service_core(spawned_pid);
                return;
            }

            let mut buf = [0u8; 2048];
            let mut bytes_read: u32 = 0;
            while unsafe {
                ReadFile(
                    out_read.raw(),
                    buf.as_mut_ptr(),
                    buf.len() as u32,
                    &mut bytes_read,
                    ptr::null_mut(),
                )
            } == TRUE
                && bytes_read > 0
            {
                if !overlapped_write_all(pipe, &buf[..bytes_read as usize]) {
                    break;
                }
            }
            drop(out_read);
            stop_active_service_core(spawned_pid);
        }
        TunPipeCommand::Unknown => {
            let _ = overlapped_write_all(pipe, b"ERR\tUnknown command\n");
        }
    }
}

fn report_service_state(current_state: u32, win32_exit_code: u32, wait_hint_ms: u32) {
    let status_h = G_STATUS_HANDLE_PTR.load(Ordering::Acquire) as SERVICE_STATUS_HANDLE;
    if status_h.is_null() {
        return;
    }
    let controls = if current_state == SERVICE_START_PENDING {
        0
    } else {
        SERVICE_ACCEPT_STOP | SERVICE_ACCEPT_SHUTDOWN
    };
    let check_point = if current_state == SERVICE_RUNNING || current_state == SERVICE_STOPPED {
        0
    } else {
        G_CHECKPOINT.fetch_add(1, Ordering::Relaxed)
    };
    let status = SERVICE_STATUS {
        dwServiceType: SERVICE_WIN32_OWN_PROCESS,
        dwCurrentState: current_state,
        dwControlsAccepted: controls,
        dwWin32ExitCode: win32_exit_code,
        dwServiceSpecificExitCode: 0,
        dwCheckPoint: check_point,
        dwWaitHint: wait_hint_ms,
    };
    unsafe {
        SetServiceStatus(status_h, &status);
    }
}

unsafe extern "system" fn service_ctrl_handler(
    control: u32,
    _event_type: u32,
    _event_data: *mut std::ffi::c_void,
    _context: *mut std::ffi::c_void,
) -> u32 {
    let _ = &G_STATUS_HANDLE;
    match control {
        SERVICE_CONTROL_STOP | SERVICE_CONTROL_SHUTDOWN => {
            report_service_state(SERVICE_STOP_PENDING, NO_ERROR, 3000);
            stop_active_service_core(0);
            let stop_ev = G_STOP_EVENT_PTR.load(Ordering::Acquire) as HANDLE;
            if !stop_ev.is_null() {
                SetEvent(stop_ev);
            }
            NO_ERROR
        }
        SERVICE_CONTROL_INTERROGATE => NO_ERROR,
        _ => 120, // ERROR_CALL_NOT_IMPLEMENTED
    }
}

fn run_pipe_accept_loop(stop_ev: HANDLE) {
    let sddl_w = to_wide_nul("D:(A;;GA;;;SY)(A;;GA;;;BA)(A;;GRGW;;;AU)");
    let mut sd: PSECURITY_DESCRIPTOR = ptr::null_mut();
    unsafe {
        ConvertStringSecurityDescriptorToSecurityDescriptorW(
            sddl_w.as_ptr(),
            SDDL_REVISION_1,
            &mut sd,
            ptr::null_mut(),
        );
    }
    let _sd_guard = OwnedLocalMem(sd);

    let sa = SECURITY_ATTRIBUTES {
        nLength: std::mem::size_of::<SECURITY_ATTRIBUTES>() as u32,
        lpSecurityDescriptor: sd,
        bInheritHandle: FALSE,
    };
    let pipe_name_w = to_wide_nul(PIPE_NAME);

    while unsafe { WaitForSingleObject(stop_ev, 0) } != WAIT_OBJECT_0 {
        let raw_pipe = unsafe {
            CreateNamedPipeW(
                pipe_name_w.as_ptr(),
                PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED,
                PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT,
                PIPE_UNLIMITED_INSTANCES,
                16384,
                16384,
                2000,
                if sd.is_null() { ptr::null() } else { &sa },
            )
        };
        let Some(pipe) = OwnedHandle::new(raw_pipe) else {
            if unsafe { WaitForSingleObject(stop_ev, 300) } == WAIT_OBJECT_0 {
                break;
            }
            continue;
        };

        let ev_raw = unsafe { CreateEventW(ptr::null(), TRUE, FALSE, ptr::null()) };
        let Some(ev) = OwnedHandle::new(ev_raw) else {
            break;
        };
        let mut ov: OVERLAPPED = unsafe { std::mem::zeroed() };
        ov.hEvent = ev.raw();

        let mut connected = false;
        if unsafe { ConnectNamedPipe(pipe.raw(), &mut ov) } == TRUE {
            connected = true;
        } else {
            let err = last_os_error_code();
            if err == ERROR_PIPE_CONNECTED {
                connected = true;
            } else if err == ERROR_IO_PENDING {
                let waits: [HANDLE; 2] = [stop_ev, ev.raw()];
                let wr = unsafe { WaitForMultipleObjects(2, waits.as_ptr(), FALSE, INFINITE) };
                if wr == WAIT_OBJECT_0 + 1 {
                    let mut dummy = 0u32;
                    connected =
                        unsafe { GetOverlappedResult(pipe.raw(), &ov, &mut dummy, FALSE) } == TRUE;
                } else {
                    unsafe {
                        CancelIoEx(pipe.raw(), &ov);
                    }
                }
            }
        }
        drop(ev);

        if !connected {
            continue;
        }

        std::thread::spawn(move || {
            handle_pipe_client(pipe);
        });
    }
}

unsafe extern "system" fn win32_service_main(_argc: u32, _argv: *mut *mut u16) {
    let svc_w = to_wide_nul(SERVICE_NAME);
    let status_h =
        RegisterServiceCtrlHandlerExW(svc_w.as_ptr(), Some(service_ctrl_handler), ptr::null_mut());
    if status_h.is_null() {
        return;
    }
    G_STATUS_HANDLE_PTR.store(status_h as usize, Ordering::Release);
    report_service_state(SERVICE_START_PENDING, NO_ERROR, 2000);

    let ev_raw = CreateEventW(ptr::null(), TRUE, FALSE, ptr::null());
    let Some(stop_ev) = OwnedHandle::new(ev_raw) else {
        report_service_state(SERVICE_STOPPED, last_os_error_code(), 0);
        return;
    };
    G_STOP_EVENT_PTR.store(stop_ev.raw() as usize, Ordering::Release);

    AllocConsole();
    SetConsoleCtrlHandler(None, TRUE);

    report_service_state(SERVICE_RUNNING, NO_ERROR, 0);
    run_pipe_accept_loop(stop_ev.raw());

    stop_active_service_core(0);
    G_STOP_EVENT_PTR.store(0, Ordering::Release);
    drop(stop_ev);
    report_service_state(SERVICE_STOPPED, NO_ERROR, 0);
}

pub fn run_service_main() -> i32 {
    let mut svc_w = to_wide_nul(SERVICE_NAME);
    let table = [
        SERVICE_TABLE_ENTRYW {
            lpServiceName: svc_w.as_mut_ptr(),
            lpServiceProc: Some(win32_service_main),
        },
        SERVICE_TABLE_ENTRYW {
            lpServiceName: ptr::null_mut(),
            lpServiceProc: None,
        },
    ];
    if unsafe { StartServiceCtrlDispatcherW(table.as_ptr()) } == TRUE {
        0
    } else {
        1
    }
}

pub fn install_and_start_service() -> bool {
    let Some(exe) = get_current_exe_path() else {
        return false;
    };
    let bin_path = format!("\"{}\" --tun-service", exe.to_string_lossy());
    let bin_w = to_wide_nul(&bin_path);
    let svc_name_w = to_wide_nul(SERVICE_NAME);
    let disp_w = to_wide_nul("AXIOM TUN Helper Service");

    let Some(scm) = OwnedScHandle::new(unsafe {
        OpenSCManagerW(ptr::null(), ptr::null(), SC_MANAGER_ALL_ACCESS)
    }) else {
        return false;
    };

    let svc = if let Some(existing) = OwnedScHandle::new(unsafe {
        OpenServiceW(scm.raw(), svc_name_w.as_ptr(), SERVICE_ALL_ACCESS)
    }) {
        let mut st: SERVICE_STATUS = unsafe { std::mem::zeroed() };
        if unsafe { QueryServiceStatus(existing.raw(), &mut st) } == TRUE
            && st.dwCurrentState != SERVICE_STOPPED
        {
            unsafe {
                ControlService(existing.raw(), SERVICE_CONTROL_STOP, &mut st);
            }
            for _ in 0..25 {
                unsafe {
                    Sleep(120);
                }
                if unsafe { QueryServiceStatus(existing.raw(), &mut st) } == TRUE
                    && st.dwCurrentState == SERVICE_STOPPED
                {
                    break;
                }
            }
        }
        unsafe {
            ChangeServiceConfigW(
                existing.raw(),
                SERVICE_WIN32_OWN_PROCESS,
                SERVICE_AUTO_START,
                SERVICE_ERROR_NORMAL,
                bin_w.as_ptr(),
                ptr::null(),
                ptr::null_mut(),
                ptr::null(),
                ptr::null(),
                ptr::null(),
                disp_w.as_ptr(),
            );
        }
        existing
    } else {
        let Some(created) = OwnedScHandle::new(unsafe {
            CreateServiceW(
                scm.raw(),
                svc_name_w.as_ptr(),
                disp_w.as_ptr(),
                SERVICE_ALL_ACCESS,
                SERVICE_WIN32_OWN_PROCESS,
                SERVICE_AUTO_START,
                SERVICE_ERROR_NORMAL,
                bin_w.as_ptr(),
                ptr::null(),
                ptr::null_mut(),
                ptr::null(),
                ptr::null(),
                ptr::null(),
            )
        }) else {
            return false;
        };
        created
    };

    let mut desc_w = to_wide_nul("Runs sing-box Wintun adapter for AXIOM without UAC prompts.");
    let desc = SERVICE_DESCRIPTIONW {
        lpDescription: desc_w.as_mut_ptr(),
    };
    unsafe {
        ChangeServiceConfig2W(
            svc.raw(),
            SERVICE_CONFIG_DESCRIPTION,
            (&desc as *const SERVICE_DESCRIPTIONW).cast(),
        );
    }

    let started = unsafe { StartServiceW(svc.raw(), 0, ptr::null()) };
    let err = if started == TRUE {
        NO_ERROR
    } else {
        last_os_error_code()
    };
    let mut running = started == TRUE || err == ERROR_SERVICE_ALREADY_RUNNING;
    if running {
        let mut st: SERVICE_STATUS = unsafe { std::mem::zeroed() };
        for _ in 0..25 {
            if unsafe { QueryServiceStatus(svc.raw(), &mut st) } == TRUE
                && st.dwCurrentState == SERVICE_RUNNING
            {
                running = true;
                break;
            }
            unsafe {
                Sleep(100);
            }
        }
    }
    running
}

pub fn uninstall_service() -> bool {
    let _ = stop_core_via_service();
    let Some(scm) = OwnedScHandle::new(unsafe {
        OpenSCManagerW(ptr::null(), ptr::null(), SC_MANAGER_ALL_ACCESS)
    }) else {
        return false;
    };
    let svc_name_w = to_wide_nul(SERVICE_NAME);
    let Some(svc) = OwnedScHandle::new(unsafe {
        OpenServiceW(
            scm.raw(),
            svc_name_w.as_ptr(),
            SERVICE_STOP | SERVICE_QUERY_STATUS | DELETE,
        )
    }) else {
        return last_os_error_code() == ERROR_SERVICE_DOES_NOT_EXIST;
    };

    let mut st: SERVICE_STATUS = unsafe { std::mem::zeroed() };
    if unsafe { QueryServiceStatus(svc.raw(), &mut st) } == TRUE
        && st.dwCurrentState != SERVICE_STOPPED
    {
        unsafe {
            ControlService(svc.raw(), SERVICE_CONTROL_STOP, &mut st);
        }
        for _ in 0..25 {
            unsafe {
                Sleep(120);
            }
            if unsafe { QueryServiceStatus(svc.raw(), &mut st) } == TRUE
                && st.dwCurrentState == SERVICE_STOPPED
            {
                break;
            }
        }
    }

    let deleted = unsafe { DeleteService(svc.raw()) };
    deleted == TRUE || last_os_error_code() == ERROR_SERVICE_MARKED_FOR_DELETE
}

pub fn query_status() -> (bool, bool) {
    let Some(scm) =
        OwnedScHandle::new(unsafe { OpenSCManagerW(ptr::null(), ptr::null(), GENERIC_READ) })
    else {
        return (false, false);
    };
    let svc_name_w = to_wide_nul(SERVICE_NAME);
    let Some(svc) = OwnedScHandle::new(unsafe {
        OpenServiceW(scm.raw(), svc_name_w.as_ptr(), SERVICE_QUERY_STATUS)
    }) else {
        return (false, false);
    };
    let mut st: SERVICE_STATUS = unsafe { std::mem::zeroed() };
    let running = unsafe { QueryServiceStatus(svc.raw(), &mut st) } == TRUE
        && st.dwCurrentState == SERVICE_RUNNING;
    (true, running)
}

pub fn is_service_running() -> bool {
    let (inst, run) = query_status();
    inst && run
}

pub fn set_service_enabled_interactive(enable: bool) -> bool {
    if is_current_process_admin() {
        return if enable {
            install_and_start_service()
        } else {
            uninstall_service()
        };
    }

    let Some(exe) = get_current_exe_path() else {
        return false;
    };
    let exe_w = to_wide_nul(&exe.to_string_lossy());
    let verb_w = to_wide_nul("runas");
    let flag_w = to_wide_nul(if enable {
        "--install-service"
    } else {
        "--uninstall-service"
    });

    let mut sei: SHELLEXECUTEINFOW = unsafe { std::mem::zeroed() };
    sei.cbSize = std::mem::size_of::<SHELLEXECUTEINFOW>() as u32;
    sei.fMask = SEE_MASK_NOCLOSEPROCESS;
    sei.lpVerb = verb_w.as_ptr();
    sei.lpFile = exe_w.as_ptr();
    sei.lpParameters = flag_w.as_ptr();
    sei.nShow = SW_HIDE;

    if unsafe { ShellExecuteExW(&mut sei) } == FALSE {
        return false;
    }
    if let Some(proc_h) = OwnedHandle::new(sei.hProcess) {
        unsafe {
            WaitForSingleObject(proc_h.raw(), 15_000);
        }
    }
    let (installed, running) = query_status();
    if enable {
        installed && running
    } else {
        !installed
    }
}

pub fn start_core_via_service(
    config_path: &str,
    work_dir: &str,
) -> Result<(OwnedHandle, u32), String> {
    let pipe_w = to_wide_nul(PIPE_NAME);
    if unsafe { WaitNamedPipeW(pipe_w.as_ptr(), 1500) } == FALSE {
        return Err("AXIOMTunService named pipe unavailable".to_string());
    }
    let raw_pipe = unsafe {
        CreateFileW(
            pipe_w.as_ptr(),
            GENERIC_READ | GENERIC_WRITE,
            0,
            ptr::null(),
            OPEN_EXISTING,
            0,
            ptr::null_mut(),
        )
    };
    let Some(pipe) = OwnedHandle::new(raw_pipe) else {
        return Err("Failed to connect to AXIOMTunService pipe".to_string());
    };

    let req = format!("START\t{config_path}\t{work_dir}\n");
    let mut written = 0u32;
    let ok = unsafe {
        WriteFile(
            pipe.raw(),
            req.as_ptr(),
            req.len() as u32,
            &mut written,
            ptr::null_mut(),
        )
    };
    if ok == FALSE || written as usize != req.len() {
        return Err("Failed to send START command to service".to_string());
    }

    // Read strictly byte-by-byte up to '\n' so subsequent log stream bytes remain intact.
    let mut resp = Vec::with_capacity(64);
    while resp.len() < 512 {
        let mut ch = 0u8;
        let mut got = 0u32;
        if unsafe { ReadFile(pipe.raw(), &mut ch, 1, &mut got, ptr::null_mut()) } == FALSE
            || got == 0
        {
            return Err("AXIOMTunService closed handshake prematurely".to_string());
        }
        if ch == b'\n' {
            if resp.last() == Some(&b'\r') {
                resp.pop();
            }
            break;
        }
        resp.push(ch);
    }

    let resp_str = String::from_utf8_lossy(&resp);
    if let Some(pid_str) = resp_str.strip_prefix("OK\t") {
        let pid = pid_str.trim().parse::<u32>().unwrap_or(1);
        return Ok((pipe, pid));
    }
    Err(resp_str
        .strip_prefix("ERR\t")
        .unwrap_or(&resp_str)
        .to_string())
}

pub fn stop_core_via_service() -> bool {
    let pipe_w = to_wide_nul(PIPE_NAME);
    if unsafe { WaitNamedPipeW(pipe_w.as_ptr(), 400) } == FALSE {
        return false;
    }
    let raw_pipe = unsafe {
        CreateFileW(
            pipe_w.as_ptr(),
            GENERIC_READ | GENERIC_WRITE,
            0,
            ptr::null(),
            OPEN_EXISTING,
            0,
            ptr::null_mut(),
        )
    };
    let Some(pipe) = OwnedHandle::new(raw_pipe) else {
        return false;
    };
    let mut written = 0u32;
    unsafe {
        WriteFile(pipe.raw(), b"STOP\n".as_ptr(), 5, &mut written, ptr::null_mut());
    }
    let mut buf = [0u8; 32];
    let mut got = 0u32;
    unsafe {
        ReadFile(
            pipe.raw(),
            buf.as_mut_ptr(),
            (buf.len() - 1) as u32,
            &mut got,
            ptr::null_mut(),
        );
    }
    true
}

fn run_hidden_capture_stdout(cmd_line: &str, timeout_ms: u32) -> Option<String> {
    let sa = SECURITY_ATTRIBUTES {
        nLength: std::mem::size_of::<SECURITY_ATTRIBUTES>() as u32,
        lpSecurityDescriptor: ptr::null_mut(),
        bInheritHandle: TRUE,
    };
    let mut r_raw: HANDLE = ptr::null_mut();
    let mut w_raw: HANDLE = ptr::null_mut();
    if unsafe { CreatePipe(&mut r_raw, &mut w_raw, &sa, 0) } == FALSE {
        return None;
    }
    let r_pipe = OwnedHandle::new(r_raw)?;
    let w_pipe = OwnedHandle::new(w_raw)?;
    unsafe {
        SetHandleInformation(r_pipe.raw(), HANDLE_FLAG_INHERIT, 0);
    }

    let mut cmd_w = to_wide_nul(cmd_line);
    let mut si: STARTUPINFOW = unsafe { std::mem::zeroed() };
    si.cb = std::mem::size_of::<STARTUPINFOW>() as u32;
    si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
    si.wShowWindow = SW_HIDE as u16;
    si.hStdOutput = w_pipe.raw();
    si.hStdError = w_pipe.raw();

    let mut pi: PROCESS_INFORMATION = unsafe { std::mem::zeroed() };
    let created = unsafe {
        CreateProcessW(
            ptr::null(),
            cmd_w.as_mut_ptr(),
            ptr::null(),
            ptr::null(),
            TRUE,
            CREATE_NO_WINDOW | CREATE_UNICODE_ENVIRONMENT,
            ptr::null(),
            ptr::null(),
            &si,
            &mut pi,
        )
    };
    drop(w_pipe);
    if created == FALSE {
        return None;
    }
    drop(OwnedHandle::new(pi.hThread));
    let proc_h = OwnedHandle::new(pi.hProcess)?;

    let mut out = Vec::new();
    let mut buf = [0u8; 1024];
    let mut got = 0u32;
    while unsafe {
        ReadFile(
            r_pipe.raw(),
            buf.as_mut_ptr(),
            buf.len() as u32,
            &mut got,
            ptr::null_mut(),
        )
    } == TRUE
        && got > 0
    {
        if out.len() < 512 * 1024 {
            out.extend_from_slice(&buf[..got as usize]);
        }
    }
    drop(r_pipe);

    unsafe {
        WaitForSingleObject(proc_h.raw(), timeout_ms);
    }
    let mut exit_code = 1u32;
    unsafe {
        GetExitCodeProcess(proc_h.raw(), &mut exit_code);
    }
    if exit_code == 0 {
        Some(String::from_utf8_lossy(&out).into_owned())
    } else {
        None
    }
}

pub fn list_uwp_loopback_apps() -> Vec<UwpAppEntry> {
    let exempt_lower = run_hidden_capture_stdout("CheckNetIsolation.exe LoopbackExempt -s", 6000)
        .unwrap_or_default()
        .to_ascii_lowercase();

    let mappings_key = to_wide_nul(
        "Software\\Classes\\Local Settings\\Software\\Microsoft\\Windows\\CurrentVersion\\AppContainer\\Mappings",
    );
    let mut raw_root: HKEY = ptr::null_mut();
    if unsafe {
        RegOpenKeyExW(
            HKEY_CURRENT_USER,
            mappings_key.as_ptr(),
            0,
            KEY_READ,
            &mut raw_root,
        )
    } != ERROR_SUCCESS
    {
        return Vec::new();
    }
    let Some(root) = OwnedRegKey::new(raw_root) else {
        return Vec::new();
    };

    let mut entries = Vec::new();
    let mut idx = 0u32;
    let disp_name_w = to_wide_nul("DisplayName");
    let mon_name_w = to_wide_nul("Moniker");

    loop {
        let mut sid_buf = [0u16; 256];
        let mut sid_len = sid_buf.len() as u32;
        let st = unsafe {
            RegEnumKeyExW(
                root.raw(),
                idx,
                sid_buf.as_mut_ptr(),
                &mut sid_len,
                ptr::null_mut(),
                ptr::null_mut(),
                ptr::null_mut(),
                ptr::null_mut(),
            )
        };
        if st != ERROR_SUCCESS {
            break;
        }
        idx += 1;

        let mut disp_buf = [0u16; 512];
        let mut disp_sz = (disp_buf.len() * 2) as u32;
        unsafe {
            RegGetValueW(
                root.raw(),
                sid_buf.as_ptr(),
                disp_name_w.as_ptr(),
                RRF_RT_REG_SZ,
                ptr::null_mut(),
                disp_buf.as_mut_ptr().cast(),
                &mut disp_sz,
            );
        }

        let mut mon_buf = [0u16; 512];
        let mut mon_sz = (mon_buf.len() * 2) as u32;
        unsafe {
            RegGetValueW(
                root.raw(),
                sid_buf.as_ptr(),
                mon_name_w.as_ptr(),
                RRF_RT_REG_SZ,
                ptr::null_mut(),
                mon_buf.as_mut_ptr().cast(),
                &mut mon_sz,
            );
        }

        let sid_str = String::from_utf16_lossy(&sid_buf[..sid_len as usize]);
        let disp_str = from_wide_nul(&disp_buf);
        let mon_str = from_wide_nul(&mon_buf);
        if let Some(item) = build_uwp_entry(&sid_str, &disp_str, &mon_str, &exempt_lower) {
            entries.push(item);
        }
    }

    entries.sort_by(|a, b| {
        b.exempt
            .cmp(&a.exempt)
            .then_with(|| a.display_name.cmp(&b.display_name))
    });
    entries
}

pub fn set_uwp_loopback_exempt(sid: &str, exempt: bool) -> bool {
    if !is_safe_uwp_sid(sid) {
        return false;
    }
    let flag = if exempt { "-a" } else { "-d" };
    let cmd = format!("CheckNetIsolation.exe LoopbackExempt {flag} -p={}", sid.trim());
    run_hidden_capture_stdout(&cmd, 6000).is_some()
}
