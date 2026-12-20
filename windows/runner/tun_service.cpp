#include "tun_service.h"

#include <sddl.h>
#include <shellapi.h>

#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <cwchar>
#include <mutex>

namespace {

std::wstring ToWide(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  int count = MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                                  static_cast<int>(utf8.size()), nullptr, 0);
  if (count <= 0) return std::wstring();
  std::wstring out(static_cast<size_t>(count), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()),
                      &out[0], count);
  return out;
}

std::string ToUtf8(const std::wstring& wide) {
  if (wide.empty()) return std::string();
  int count = WideCharToMultiByte(CP_UTF8, 0, wide.c_str(),
                                  static_cast<int>(wide.size()), nullptr, 0,
                                  nullptr, nullptr);
  if (count <= 0) return std::string();
  std::string out(static_cast<size_t>(count), '\0');
  WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()),
                      &out[0], count, nullptr, nullptr);
  return out;
}

bool FileExistsWide(const std::wstring& path) {
  if (path.empty()) return false;
  const DWORD attrs = GetFileAttributesW(path.c_str());
  return attrs != INVALID_FILE_ATTRIBUTES &&
         (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

std::wstring GetCurrentExePath() {
  wchar_t buf[MAX_PATH * 2] = {0};
  const DWORD len = GetModuleFileNameW(nullptr, buf, MAX_PATH * 2);
  if (len == 0 || len >= MAX_PATH * 2) return std::wstring();
  return std::wstring(buf, len);
}

std::wstring GetCurrentExeDir() {
  const std::wstring exe = GetCurrentExePath();
  const size_t slash = exe.find_last_of(L"\\/");
  if (slash == std::wstring::npos) return std::wstring();
  return exe.substr(0, slash);
}

std::wstring ResolveTrustedSingBoxPath() {
  const std::wstring dir = GetCurrentExeDir();
  if (dir.empty()) return std::wstring();
  const std::wstring direct = dir + L"\\sing-box.exe";
  if (FileExistsWide(direct)) return direct;
  const std::wstring cores = dir + L"\\cores\\sing-box.exe";
  if (FileExistsWide(cores)) return cores;
  return std::wstring();
}

bool IsCurrentProcessAdmin() {
  HANDLE token = nullptr;
  if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) {
    return false;
  }
  TOKEN_ELEVATION elev{};
  DWORD sz = sizeof(elev);
  const BOOL ok =
      GetTokenInformation(token, TokenElevation, &elev, sizeof(elev), &sz);
  CloseHandle(token);
  return ok != FALSE && elev.TokenIsElevated != 0;
}

// ==================== Windows Service State ====================

SERVICE_STATUS_HANDLE g_status_handle = nullptr;
SERVICE_STATUS g_service_status{};
HANDLE g_stop_event = nullptr;

struct ServiceManagedCore {
  HANDLE process_handle = nullptr;
  HANDLE job_handle = nullptr;
  DWORD pid = 0;
};

std::mutex& CoreMutex() {
  static std::mutex m;
  return m;
}

ServiceManagedCore g_service_core{};

void StopActiveServiceCore(DWORD only_if_pid = 0) {
  ServiceManagedCore local{};
  {
    std::lock_guard<std::mutex> lock(CoreMutex());
    if (g_service_core.process_handle == nullptr) return;
    if (only_if_pid != 0 && g_service_core.pid != only_if_pid) return;
    local = g_service_core;
    g_service_core = ServiceManagedCore{};
  }
  if (local.process_handle != nullptr) {
    GenerateConsoleCtrlEvent(CTRL_BREAK_EVENT, local.pid);
    if (WaitForSingleObject(local.process_handle, 900) != WAIT_OBJECT_0) {
      TerminateProcess(local.process_handle, 0);
      WaitForSingleObject(local.process_handle, 300);
    }
    CloseHandle(local.process_handle);
  }
  if (local.job_handle != nullptr) {
    CloseHandle(local.job_handle);
  }
}

bool OverlappedWriteAll(HANDLE pipe, const char* data, DWORD total_len) {
  DWORD offset = 0;
  while (offset < total_len) {
    OVERLAPPED ov{};
    ov.hEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (ov.hEvent == nullptr) return false;
    DWORD written = 0;
    const BOOL ok =
        WriteFile(pipe, data + offset, total_len - offset, &written, &ov);
    if (!ok) {
      if (GetLastError() != ERROR_IO_PENDING) {
        CloseHandle(ov.hEvent);
        return false;
      }
      if (WaitForSingleObject(ov.hEvent, 4000) != WAIT_OBJECT_0 ||
          !GetOverlappedResult(pipe, &ov, &written, FALSE)) {
        CancelIoEx(pipe, &ov);
        CloseHandle(ov.hEvent);
        return false;
      }
    }
    CloseHandle(ov.hEvent);
    if (written == 0) return false;
    offset += written;
  }
  return true;
}

bool OverlappedReadLine(HANDLE pipe, std::string* out_line, size_t max_len) {
  out_line->clear();
  while (out_line->size() < max_len) {
    OVERLAPPED ov{};
    ov.hEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (ov.hEvent == nullptr) return false;
    char ch = 0;
    DWORD got = 0;
    const BOOL ok = ReadFile(pipe, &ch, 1, &got, &ov);
    if (!ok) {
      if (GetLastError() != ERROR_IO_PENDING) {
        CloseHandle(ov.hEvent);
        return false;
      }
      if (WaitForSingleObject(ov.hEvent, 5000) != WAIT_OBJECT_0 ||
          !GetOverlappedResult(pipe, &ov, &got, FALSE)) {
        CancelIoEx(pipe, &ov);
        CloseHandle(ov.hEvent);
        return false;
      }
    }
    CloseHandle(ov.hEvent);
    if (got == 0) return false;
    if (ch == '\n') {
      if (!out_line->empty() && out_line->back() == '\r') {
        out_line->pop_back();
      }
      return true;
    }
    out_line->push_back(ch);
  }
  return false;
}

bool EndsWithCaseInsensitive(const std::wstring& s, const std::wstring& suf) {
  if (s.size() < suf.size()) return false;
  return _wcsicmp(s.c_str() + (s.size() - suf.size()), suf.c_str()) == 0;
}

DWORD WINAPI HandlePipeClientThreadProc(LPVOID param) {
  HANDLE client_pipe = static_cast<HANDLE>(param);
  std::string line;
  if (!OverlappedReadLine(client_pipe, &line, 4096)) {
    DisconnectNamedPipe(client_pipe);
    CloseHandle(client_pipe);
    return 0;
  }

  if (line == "PING") {
    OverlappedWriteAll(client_pipe, "OK\n", 3);
    FlushFileBuffers(client_pipe);
    DisconnectNamedPipe(client_pipe);
    CloseHandle(client_pipe);
    return 0;
  }

  if (line == "STOP") {
    StopActiveServiceCore();
    OverlappedWriteAll(client_pipe, "OK\n", 3);
    FlushFileBuffers(client_pipe);
    DisconnectNamedPipe(client_pipe);
    CloseHandle(client_pipe);
    return 0;
  }

  if (line.rfind("START\t", 0) == 0) {
    const std::string rest = line.substr(6);
    const size_t tab = rest.find('\t');
    const std::wstring cfg_path =
        ToWide(tab == std::string::npos ? rest : rest.substr(0, tab));
    const std::wstring work_dir =
        ToWide(tab == std::string::npos ? std::string() : rest.substr(tab + 1));

    auto send_err = [client_pipe](const std::string& reason) {
      const std::string msg = "ERR\t" + reason + "\n";
      OverlappedWriteAll(client_pipe, msg.data(),
                         static_cast<DWORD>(msg.size()));
      FlushFileBuffers(client_pipe);
      DisconnectNamedPipe(client_pipe);
      CloseHandle(client_pipe);
    };

    if (cfg_path.empty() || cfg_path.find(L'"') != std::wstring::npos ||
        work_dir.find(L'"') != std::wstring::npos ||
        !EndsWithCaseInsensitive(cfg_path, L".json") ||
        !FileExistsWide(cfg_path)) {
      send_err("Invalid or missing config.json path");
      return 0;
    }

    const std::wstring sb_exe = ResolveTrustedSingBoxPath();
    if (sb_exe.empty()) {
      send_err("Trusted sing-box.exe not found in service directory");
      return 0;
    }

    StopActiveServiceCore();

    SECURITY_ATTRIBUTES sa{};
    sa.nLength = sizeof(sa);
    sa.bInheritHandle = TRUE;
    HANDLE out_read = nullptr;
    HANDLE out_write = nullptr;
    if (!CreatePipe(&out_read, &out_write, &sa, 0)) {
      send_err("CreatePipe failed");
      return 0;
    }
    SetHandleInformation(out_read, HANDLE_FLAG_INHERIT, 0);

    HANDLE job = CreateJobObjectW(nullptr, nullptr);
    if (job != nullptr) {
      JOBOBJECT_EXTENDED_LIMIT_INFORMATION jeli{};
      jeli.BasicLimitInformation.LimitFlags =
          JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
      SetInformationJobObject(job, JobObjectExtendedLimitInformation, &jeli,
                              sizeof(jeli));
    }

    std::wstring cmd = L"\"" + sb_exe + L"\" run -c \"" + cfg_path + L"\"";
    if (!work_dir.empty()) {
      cmd += L" -D \"" + work_dir + L"\"";
    }
    std::vector<wchar_t> mutable_cmd(cmd.begin(), cmd.end());
    mutable_cmd.push_back(L'\0');

    STARTUPINFOW si{};
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
    si.wShowWindow = SW_HIDE;
    si.hStdOutput = out_write;
    si.hStdError = out_write;
    si.hStdInput = nullptr;

    PROCESS_INFORMATION pi{};
    const BOOL created = CreateProcessW(
        sb_exe.c_str(), mutable_cmd.data(), nullptr, nullptr, TRUE,
        CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP | CREATE_UNICODE_ENVIRONMENT,
        nullptr, work_dir.empty() ? nullptr : work_dir.c_str(), &si, &pi);

    CloseHandle(out_write);

    if (!created) {
      const DWORD err = GetLastError();
      CloseHandle(out_read);
      if (job != nullptr) CloseHandle(job);
      send_err("CreateProcessW failed (" + std::to_string(err) + ")");
      return 0;
    }

    if (job != nullptr) {
      AssignProcessToJobObject(job, pi.hProcess);
    }
    CloseHandle(pi.hThread);
    const DWORD spawned_pid = pi.dwProcessId;

    {
      std::lock_guard<std::mutex> lock(CoreMutex());
      g_service_core.process_handle = pi.hProcess;
      g_service_core.job_handle = job;
      g_service_core.pid = spawned_pid;
    }

    const std::string ok_line = "OK\t" + std::to_string(spawned_pid) + "\n";
    if (!OverlappedWriteAll(client_pipe, ok_line.data(),
                            static_cast<DWORD>(ok_line.size()))) {
      CloseHandle(out_read);
      StopActiveServiceCore(spawned_pid);
      DisconnectNamedPipe(client_pipe);
      CloseHandle(client_pipe);
      return 0;
    }

    // Stream sing-box logs to client; if client pipe breaks (UI crashed/closed), stop core cleanly.
    char buf[2048];
    DWORD bytes_read = 0;
    bool client_broken = false;
    while (ReadFile(out_read, buf, sizeof(buf), &bytes_read, nullptr) &&
           bytes_read > 0) {
      if (!OverlappedWriteAll(client_pipe, buf, bytes_read)) {
        client_broken = true;
        break;
      }
    }
    CloseHandle(out_read);

    if (client_broken) {
      StopActiveServiceCore(spawned_pid);
    } else {
      // Natural exit of sing-box.exe -> release handles if still registered
      StopActiveServiceCore(spawned_pid);
    }

    FlushFileBuffers(client_pipe);
    DisconnectNamedPipe(client_pipe);
    CloseHandle(client_pipe);
    return 0;
  }

  OverlappedWriteAll(client_pipe, "ERR\tUnknown command\n", 20);
  DisconnectNamedPipe(client_pipe);
  CloseHandle(client_pipe);
  return 0;
}

void ReportServiceState(DWORD current_state,
                        DWORD win32_exit_code,
                        DWORD wait_hint_ms) {
  static DWORD check_point = 1;
  g_service_status.dwServiceType = SERVICE_WIN32_OWN_PROCESS;
  g_service_status.dwCurrentState = current_state;
  g_service_status.dwControlsAccepted =
      (current_state == SERVICE_START_PENDING)
          ? 0
          : (SERVICE_ACCEPT_STOP | SERVICE_ACCEPT_SHUTDOWN);
  g_service_status.dwWin32ExitCode = win32_exit_code;
  g_service_status.dwServiceSpecificExitCode = 0;
  g_service_status.dwWaitHint = wait_hint_ms;
  g_service_status.dwCheckPoint =
      (current_state == SERVICE_RUNNING || current_state == SERVICE_STOPPED)
          ? 0
          : check_point++;
  if (g_status_handle != nullptr) {
    SetServiceStatus(g_status_handle, &g_service_status);
  }
}

DWORD WINAPI ServiceCtrlHandlerEx(DWORD control,
                                  DWORD event_type,
                                  LPVOID event_data,
                                  LPVOID context) {
  (void)event_type;
  (void)event_data;
  (void)context;
  switch (control) {
    case SERVICE_CONTROL_STOP:
    case SERVICE_CONTROL_SHUTDOWN:
      ReportServiceState(SERVICE_STOP_PENDING, NO_ERROR, 3000);
      StopActiveServiceCore();
      if (g_stop_event != nullptr) {
        SetEvent(g_stop_event);
      }
      return NO_ERROR;
    case SERVICE_CONTROL_INTERROGATE:
      return NO_ERROR;
    default:
      return ERROR_CALL_NOT_IMPLEMENTED;
  }
}

void RunPipeAcceptLoop() {
  PSECURITY_DESCRIPTOR sd = nullptr;
  // Allow SYSTEM (SY), Administrators (BA), and Authenticated local Users (AU)
  ConvertStringSecurityDescriptorToSecurityDescriptorW(
      L"D:(A;;GA;;;SY)(A;;GA;;;BA)(A;;GRGW;;;AU)", SDDL_REVISION_1, &sd,
      nullptr);

  SECURITY_ATTRIBUTES sa{};
  sa.nLength = sizeof(sa);
  sa.lpSecurityDescriptor = sd;
  sa.bInheritHandle = FALSE;

  while (WaitForSingleObject(g_stop_event, 0) != WAIT_OBJECT_0) {
    HANDLE pipe = CreateNamedPipeW(
        AxiomTunService::kPipeName,
        PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED,
        PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT,
        PIPE_UNLIMITED_INSTANCES, 16384, 16384, 2000,
        sd != nullptr ? &sa : nullptr);
    if (pipe == INVALID_HANDLE_VALUE) {
      if (WaitForSingleObject(g_stop_event, 300) == WAIT_OBJECT_0) break;
      continue;
    }

    OVERLAPPED ov{};
    ov.hEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (ov.hEvent == nullptr) {
      CloseHandle(pipe);
      break;
    }

    bool connected = false;
    if (ConnectNamedPipe(pipe, &ov)) {
      connected = true;
    } else {
      const DWORD err = GetLastError();
      if (err == ERROR_PIPE_CONNECTED) {
        connected = true;
      } else if (err == ERROR_IO_PENDING) {
        HANDLE waits[2] = {g_stop_event, ov.hEvent};
        const DWORD wr = WaitForMultipleObjects(2, waits, FALSE, INFINITE);
        if (wr == WAIT_OBJECT_0 + 1) {
          DWORD dummy = 0;
          connected = (GetOverlappedResult(pipe, &ov, &dummy, FALSE) != FALSE);
        } else {
          CancelIoEx(pipe, &ov);
        }
      }
    }
    CloseHandle(ov.hEvent);

    if (!connected) {
      CloseHandle(pipe);
      continue;
    }

    HANDLE worker = CreateThread(nullptr, 0, HandlePipeClientThreadProc, pipe,
                                 0, nullptr);
    if (worker != nullptr) {
      CloseHandle(worker);
    } else {
      DisconnectNamedPipe(pipe);
      CloseHandle(pipe);
    }
  }

  if (sd != nullptr) {
    LocalFree(sd);
  }
}

VOID WINAPI Win32ServiceMain(DWORD argc, LPWSTR* argv) {
  (void)argc;
  (void)argv;
  g_status_handle = RegisterServiceCtrlHandlerExW(
      AxiomTunService::kServiceName, ServiceCtrlHandlerEx, nullptr);
  if (g_status_handle == nullptr) return;

  ReportServiceState(SERVICE_START_PENDING, NO_ERROR, 2000);
  g_stop_event = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (g_stop_event == nullptr) {
    ReportServiceState(SERVICE_STOPPED, GetLastError(), 0);
    return;
  }

  // Create its own invisible console so CTRL_BREAK_EVENT works cleanly for child sing-box.exe
  AllocConsole();
  SetConsoleCtrlHandler(nullptr, TRUE);

  ReportServiceState(SERVICE_RUNNING, NO_ERROR, 0);
  RunPipeAcceptLoop();

  StopActiveServiceCore();
  CloseHandle(g_stop_event);
  g_stop_event = nullptr;
  ReportServiceState(SERVICE_STOPPED, NO_ERROR, 0);
}

bool RunHiddenProcessCaptureStdout(const std::wstring& cmd_line,
                                   std::string* out_stdout,
                                   DWORD timeout_ms = 6000) {
  SECURITY_ATTRIBUTES sa{};
  sa.nLength = sizeof(sa);
  sa.bInheritHandle = TRUE;
  HANDLE r_pipe = nullptr;
  HANDLE w_pipe = nullptr;
  if (!CreatePipe(&r_pipe, &w_pipe, &sa, 0)) return false;
  SetHandleInformation(r_pipe, HANDLE_FLAG_INHERIT, 0);

  std::vector<wchar_t> mutable_cmd(cmd_line.begin(), cmd_line.end());
  mutable_cmd.push_back(L'\0');

  STARTUPINFOW si{};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
  si.wShowWindow = SW_HIDE;
  si.hStdOutput = w_pipe;
  si.hStdError = w_pipe;

  PROCESS_INFORMATION pi{};
  const BOOL ok = CreateProcessW(
      nullptr, mutable_cmd.data(), nullptr, nullptr, TRUE,
      CREATE_NO_WINDOW | CREATE_UNICODE_ENVIRONMENT, nullptr, nullptr, &si,
      &pi);
  CloseHandle(w_pipe);
  if (!ok) {
    CloseHandle(r_pipe);
    return false;
  }

  if (out_stdout != nullptr) {
    out_stdout->clear();
  }
  char buf[1024];
  DWORD got = 0;
  while (ReadFile(r_pipe, buf, sizeof(buf), &got, nullptr) && got > 0) {
    if (out_stdout != nullptr && out_stdout->size() < 512 * 1024) {
      out_stdout->append(buf, got);
    }
  }
  CloseHandle(r_pipe);

  WaitForSingleObject(pi.hProcess, timeout_ms);
  DWORD code = 1;
  GetExitCodeProcess(pi.hProcess, &code);
  CloseHandle(pi.hThread);
  CloseHandle(pi.hProcess);
  return code == 0;
}

}  // namespace

int AxiomTunService::RunServiceMain() {
  wchar_t svc_name[] = L"AXIOMTunService";
  SERVICE_TABLE_ENTRYW table[2] = {{svc_name, Win32ServiceMain},
                                   {nullptr, nullptr}};
  return StartServiceCtrlDispatcherW(table) ? EXIT_SUCCESS : EXIT_FAILURE;
}

bool AxiomTunService::InstallAndStartService() {
  const std::wstring exe = GetCurrentExePath();
  if (exe.empty()) return false;
  const std::wstring bin_path = L"\"" + exe + L"\" --tun-service";

  SC_HANDLE scm = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_ALL_ACCESS);
  if (scm == nullptr) return false;

  SC_HANDLE svc = OpenServiceW(scm, kServiceName, SERVICE_ALL_ACCESS);
  if (svc != nullptr) {
    // Update binary path in case portable folder moved
    SERVICE_STATUS st{};
    if (QueryServiceStatus(svc, &st) && st.dwCurrentState != SERVICE_STOPPED) {
      ControlService(svc, SERVICE_CONTROL_STOP, &st);
      for (int i = 0; i < 25; ++i) {
        Sleep(120);
        if (QueryServiceStatus(svc, &st) &&
            st.dwCurrentState == SERVICE_STOPPED) {
          break;
        }
      }
    }
    ChangeServiceConfigW(svc, SERVICE_WIN32_OWN_PROCESS, SERVICE_AUTO_START,
                         SERVICE_ERROR_NORMAL, bin_path.c_str(), nullptr,
                         nullptr, nullptr, nullptr, nullptr,
                         L"AXIOM TUN Helper Service");
  } else {
    svc = CreateServiceW(
        scm, kServiceName, L"AXIOM TUN Helper Service", SERVICE_ALL_ACCESS,
        SERVICE_WIN32_OWN_PROCESS, SERVICE_AUTO_START, SERVICE_ERROR_NORMAL,
        bin_path.c_str(), nullptr, nullptr, nullptr, nullptr, nullptr);
  }

  if (svc == nullptr) {
    CloseServiceHandle(scm);
    return false;
  }

  SERVICE_DESCRIPTIONW desc{};
  wchar_t desc_text[] =
      L"Runs sing-box Wintun adapter for AXIOM without UAC prompts.";
  desc.lpDescription = desc_text;
  ChangeServiceConfig2W(svc, SERVICE_CONFIG_DESCRIPTION, &desc);

  const BOOL started = StartServiceW(svc, 0, nullptr);
  const DWORD err = started ? NO_ERROR : GetLastError();
  bool running = (started != FALSE || err == ERROR_SERVICE_ALREADY_RUNNING);
  if (running) {
    SERVICE_STATUS st{};
    for (int i = 0; i < 25; ++i) {
      if (QueryServiceStatus(svc, &st) &&
          st.dwCurrentState == SERVICE_RUNNING) {
        running = true;
        break;
      }
      Sleep(100);
    }
  }

  CloseServiceHandle(svc);
  CloseServiceHandle(scm);
  return running;
}

bool AxiomTunService::UninstallService() {
  StopCoreViaService();
  SC_HANDLE scm = OpenSCManagerW(nullptr, nullptr, SC_MANAGER_ALL_ACCESS);
  if (scm == nullptr) return false;

  SC_HANDLE svc =
      OpenServiceW(scm, kServiceName, SERVICE_STOP | SERVICE_QUERY_STATUS | DELETE);
  if (svc == nullptr) {
    const bool not_found = (GetLastError() == ERROR_SERVICE_DOES_NOT_EXIST);
    CloseServiceHandle(scm);
    return not_found;
  }

  SERVICE_STATUS st{};
  if (QueryServiceStatus(svc, &st) && st.dwCurrentState != SERVICE_STOPPED) {
    ControlService(svc, SERVICE_CONTROL_STOP, &st);
    for (int i = 0; i < 25; ++i) {
      Sleep(120);
      if (QueryServiceStatus(svc, &st) &&
          st.dwCurrentState == SERVICE_STOPPED) {
        break;
      }
    }
  }

  const BOOL deleted = DeleteService(svc);
  const DWORD err = deleted ? NO_ERROR : GetLastError();
  CloseServiceHandle(svc);
  CloseServiceHandle(scm);
  return deleted != FALSE || err == ERROR_SERVICE_MARKED_FOR_DELETE;
}

void AxiomTunService::QueryStatus(bool* out_installed, bool* out_running) {
  if (out_installed) *out_installed = false;
  if (out_running) *out_running = false;

  SC_HANDLE scm = OpenSCManagerW(nullptr, nullptr, GENERIC_READ);
  if (scm == nullptr) return;

  SC_HANDLE svc = OpenServiceW(scm, kServiceName, SERVICE_QUERY_STATUS);
  if (svc == nullptr) {
    CloseServiceHandle(scm);
    return;
  }

  if (out_installed) *out_installed = true;
  SERVICE_STATUS st{};
  if (QueryServiceStatus(svc, &st) && st.dwCurrentState == SERVICE_RUNNING) {
    if (out_running) *out_running = true;
  }

  CloseServiceHandle(svc);
  CloseServiceHandle(scm);
}

bool AxiomTunService::IsServiceRunning() {
  bool installed = false;
  bool running = false;
  QueryStatus(&installed, &running);
  return installed && running;
}

bool AxiomTunService::SetServiceEnabledInteractive(bool enable) {
  if (IsCurrentProcessAdmin()) {
    return enable ? InstallAndStartService() : UninstallService();
  }

  const std::wstring exe = GetCurrentExePath();
  if (exe.empty()) return false;
  const wchar_t* flag = enable ? L"--install-service" : L"--uninstall-service";

  SHELLEXECUTEINFOW sei{};
  sei.cbSize = sizeof(sei);
  sei.fMask = SEE_MASK_NOCLOSEPROCESS;
  sei.lpVerb = L"runas";
  sei.lpFile = exe.c_str();
  sei.lpParameters = flag;
  sei.nShow = SW_HIDE;

  if (!ShellExecuteExW(&sei)) {
    return false;
  }
  if (sei.hProcess != nullptr) {
    WaitForSingleObject(sei.hProcess, 15000);
    CloseHandle(sei.hProcess);
  }

  bool installed = false;
  bool running = false;
  QueryStatus(&installed, &running);
  return enable ? (installed && running) : !installed;
}

bool AxiomTunService::StartCoreViaService(const std::wstring& config_path,
                                          const std::wstring& work_dir,
                                          HANDLE* out_stream_pipe,
                                          DWORD* out_pid,
                                          std::string* out_error) {
  if (out_stream_pipe) *out_stream_pipe = nullptr;
  if (out_pid) *out_pid = 0;

  if (!WaitNamedPipeW(kPipeName, 1500)) {
    if (out_error) *out_error = "AXIOMTunService named pipe unavailable";
    return false;
  }

  HANDLE pipe = CreateFileW(kPipeName, GENERIC_READ | GENERIC_WRITE, 0, nullptr,
                            OPEN_EXISTING, 0, nullptr);
  if (pipe == INVALID_HANDLE_VALUE) {
    if (out_error) *out_error = "Failed to connect to AXIOMTunService pipe";
    return false;
  }

  const std::string req =
      "START\t" + ToUtf8(config_path) + "\t" + ToUtf8(work_dir) + "\n";
  DWORD written = 0;
  if (!WriteFile(pipe, req.data(), static_cast<DWORD>(req.size()), &written,
                 nullptr) ||
      written != static_cast<DWORD>(req.size())) {
    CloseHandle(pipe);
    if (out_error) *out_error = "Failed to send START command to service";
    return false;
  }

  // Read strictly byte-by-byte up to the first '\n' so subsequent log stream bytes stay intact.
  std::string resp;
  while (resp.size() < 512) {
    char ch = 0;
    DWORD got = 0;
    if (!ReadFile(pipe, &ch, 1, &got, nullptr) || got == 0) {
      CloseHandle(pipe);
      if (out_error) *out_error = "AXIOMTunService closed handshake prematurely";
      return false;
    }
    if (ch == '\n') {
      if (!resp.empty() && resp.back() == '\r') resp.pop_back();
      break;
    }
    resp.push_back(ch);
  }

  if (resp.rfind("OK\t", 0) == 0) {
    const unsigned long parsed_pid =
        std::strtoul(resp.c_str() + 3, nullptr, 10);
    if (out_stream_pipe) *out_stream_pipe = pipe;
    if (out_pid) *out_pid = static_cast<DWORD>(parsed_pid);
    return true;
  }

  CloseHandle(pipe);
  if (out_error) {
    *out_error = resp.rfind("ERR\t", 0) == 0 ? resp.substr(4) : resp;
  }
  return false;
}

bool AxiomTunService::StopCoreViaService() {
  if (!WaitNamedPipeW(kPipeName, 400)) return false;
  HANDLE pipe = CreateFileW(kPipeName, GENERIC_READ | GENERIC_WRITE, 0, nullptr,
                            OPEN_EXISTING, 0, nullptr);
  if (pipe == INVALID_HANDLE_VALUE) return false;
  DWORD written = 0;
  WriteFile(pipe, "STOP\n", 5, &written, nullptr);
  char buf[32] = {0};
  DWORD got = 0;
  ReadFile(pipe, buf, sizeof(buf) - 1, &got, nullptr);
  CloseHandle(pipe);
  return true;
}

// ==================== UWP Loopback Exemption ====================

std::vector<UwpAppEntry> AxiomTunService::ListUwpLoopbackApps() {
  std::vector<UwpAppEntry> result;

  std::string exempt_out;
  RunHiddenProcessCaptureStdout(L"CheckNetIsolation.exe LoopbackExempt -s",
                                &exempt_out);
  std::string exempt_lower = exempt_out;
  std::transform(
      exempt_lower.begin(), exempt_lower.end(), exempt_lower.begin(),
      [](unsigned char c) { return static_cast<char>(std::tolower(c)); });

  constexpr const wchar_t kMappingsKey[] =
      L"Software\\Classes\\Local Settings\\Software\\Microsoft\\Windows\\"
      L"CurrentVersion\\AppContainer\\Mappings";
  HKEY root = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, kMappingsKey, 0, KEY_READ, &root) !=
      ERROR_SUCCESS) {
    return result;
  }

  DWORD idx = 0;
  wchar_t sid_buf[256] = {0};
  while (true) {
    DWORD sid_len = 256;
    const LSTATUS st = RegEnumKeyExW(root, idx++, sid_buf, &sid_len, nullptr,
                                     nullptr, nullptr, nullptr);
    if (st != ERROR_SUCCESS) break;

    wchar_t disp_buf[512] = {0};
    DWORD disp_sz = sizeof(disp_buf);
    RegGetValueW(root, sid_buf, L"DisplayName", RRF_RT_REG_SZ, nullptr,
                 disp_buf, &disp_sz);

    wchar_t mon_buf[512] = {0};
    DWORD mon_sz = sizeof(mon_buf);
    RegGetValueW(root, sid_buf, L"Moniker", RRF_RT_REG_SZ, nullptr, mon_buf,
                 &mon_sz);

    const std::string sid_utf8 = ToUtf8(std::wstring(sid_buf, sid_len));
    const std::string mon_utf8 = ToUtf8(mon_buf);
    std::string disp_utf8 = ToUtf8(disp_buf);

    if (mon_utf8.empty() && disp_utf8.empty()) continue;
    // Filter pure framework runtime containers
    if (mon_utf8.rfind("Microsoft.VCLibs.", 0) == 0 ||
        mon_utf8.rfind("Microsoft.NET.Native.", 0) == 0 ||
        mon_utf8.rfind("Microsoft.UI.Xaml.", 0) == 0) {
      continue;
    }

    // Fallback when DisplayName is an unresolved `@{...}` MRT resource reference
    if (disp_utf8.empty() || disp_utf8[0] == '@') {
      if (mon_utf8.empty()) continue;
      const size_t us = mon_utf8.find('_');
      disp_utf8 = (us == std::string::npos) ? mon_utf8 : mon_utf8.substr(0, us);
    }

    std::string sid_low = sid_utf8;
    std::transform(
        sid_low.begin(), sid_low.end(), sid_low.begin(),
        [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    std::string mon_low = mon_utf8;
    std::transform(
        mon_low.begin(), mon_low.end(), mon_low.begin(),
        [](unsigned char c) { return static_cast<char>(std::tolower(c)); });

    const bool is_exempt =
        (!sid_low.empty() && exempt_lower.find(sid_low) != std::string::npos) ||
        (!mon_low.empty() && exempt_lower.find(mon_low) != std::string::npos);

    UwpAppEntry entry;
    entry.sid = sid_utf8;
    entry.display_name = disp_utf8;
    entry.package_family = mon_utf8.empty() ? sid_utf8 : mon_utf8;
    entry.exempt = is_exempt;
    result.push_back(std::move(entry));
  }

  RegCloseKey(root);

  std::sort(result.begin(), result.end(),
            [](const UwpAppEntry& a, const UwpAppEntry& b) {
              if (a.exempt != b.exempt) return a.exempt;
              return a.display_name < b.display_name;
            });
  return result;
}

bool AxiomTunService::SetUwpLoopbackExempt(const std::wstring& sid,
                                           bool exempt) {
  if (sid.empty() || sid.find(L'"') != std::wstring::npos ||
      sid.find(L' ') != std::wstring::npos) {
    return false;
  }
  const std::wstring cmd = std::wstring(L"CheckNetIsolation.exe LoopbackExempt ") +
                           (exempt ? L"-a" : L"-d") + L" -p=" + sid;
  return RunHiddenProcessCaptureStdout(cmd, nullptr);
}
