#include "desktop_bridge.h"

#include <commdlg.h>
#include <cwchar>
#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <shellapi.h>
#include <tlhelp32.h>
#include <wininet.h>
#include <wtsapi32.h>

#include "resource.h"
#include "tun_service.h"

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

#ifndef DWMWA_SYSTEMBACKDROP_TYPE
#define DWMWA_SYSTEMBACKDROP_TYPE 38
#endif

namespace {

constexpr const wchar_t kPersonalizeRegKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kAppsUseLightThemeValue[] = L"AppsUseLightTheme";
constexpr const wchar_t kSingleInstanceMutexName[] =
    L"Local\\AXIOM_Desktop_SingleInstance_Mutex";

constexpr const wchar_t kInternetSettingsKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings";
constexpr const wchar_t kAxiomGuardKey[] = L"Software\\AXIOM\\ProxyGuard";
constexpr const wchar_t kAutoRunKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr const wchar_t kRunOnceKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\RunOnce";
constexpr const wchar_t kAutoRunValueName[] = L"AXIOM";
constexpr const wchar_t kRunOnceCleanupValueName[] = L"AXIOMProxyCleanup";

constexpr UINT kCmdTrayShow = 40001;
constexpr UINT kCmdTrayToggleConnect = 40002;
constexpr UINT kCmdTrayModeSystemProxy = 40003;
constexpr UINT kCmdTrayModeTun = 40004;
constexpr UINT kCmdTrayModeProxyOnly = 40005;
constexpr UINT kCmdTrayExit = 40006;
constexpr UINT kCmdTrayRoutingRule = 40010;
constexpr UINT kCmdTrayRoutingSelective = 40011;
constexpr UINT kCmdTrayRoutingGlobal = 40012;
constexpr UINT kCmdTrayRoutingDirect = 40013;
constexpr UINT kCmdTrayDynamicBase = 41000;
constexpr UINT kCmdTrayDynamicLimit = 41950;

// GUID_CONSOLE_DISPLAY_STATE: {6FE69556-704A-47A0-8F24-C28D936FDA47}
const GUID kGuidConsoleDisplayState = {
    0x6fe69556,
    0x704a,
    0x47a0,
    {0x8f, 0x24, 0xc2, 0x8d, 0x93, 0x6f, 0xda, 0x47}};

uint32_t ComputePngCrc32(const uint8_t* data, size_t len) {
  uint32_t crc = 0xFFFFFFFFu;
  for (size_t i = 0; i < len; ++i) {
    crc ^= data[i];
    for (int bit = 0; bit < 8; ++bit) {
      crc = ((crc & 1u) != 0u) ? ((crc >> 1) ^ 0xEDB88320u) : (crc >> 1);
    }
  }
  return ~crc;
}

void AppendBigEndian32(std::vector<uint8_t>* out, uint32_t val) {
  out->push_back(static_cast<uint8_t>((val >> 24) & 0xFF));
  out->push_back(static_cast<uint8_t>((val >> 16) & 0xFF));
  out->push_back(static_cast<uint8_t>((val >> 8) & 0xFF));
  out->push_back(static_cast<uint8_t>(val & 0xFF));
}

void AppendPngChunk(std::vector<uint8_t>* out,
                    const char type[4],
                    const uint8_t* payload,
                    size_t payload_len) {
  AppendBigEndian32(out, static_cast<uint32_t>(payload_len));
  const size_t type_offset = out->size();
  out->push_back(static_cast<uint8_t>(type[0]));
  out->push_back(static_cast<uint8_t>(type[1]));
  out->push_back(static_cast<uint8_t>(type[2]));
  out->push_back(static_cast<uint8_t>(type[3]));
  if (payload_len > 0 && payload != nullptr) {
    out->insert(out->end(), payload, payload + payload_len);
  }
  const uint32_t crc =
      ComputePngCrc32(out->data() + type_offset, 4 + payload_len);
  AppendBigEndian32(out, crc);
}

std::vector<uint8_t> EncodeRgba32Png(const uint8_t* rgba,
                                     int width,
                                     int height) {
  if (rgba == nullptr || width <= 0 || height <= 0) return {};
  const size_t raw_len =
      static_cast<size_t>(height) * (1 + static_cast<size_t>(width) * 4);
  if (raw_len > 65535) return {};

  std::vector<uint8_t> raw;
  raw.reserve(raw_len);
  for (int y = 0; y < height; ++y) {
    raw.push_back(0);  // PNG filter type 0 (None)
    const uint8_t* row = rgba + static_cast<size_t>(y) * width * 4;
    raw.insert(raw.end(), row, row + width * 4);
  }

  uint32_t s1 = 1;
  uint32_t s2 = 0;
  for (uint8_t b : raw) {
    s1 = (s1 + b) % 65521u;
    s2 = (s2 + s1) % 65521u;
  }
  const uint32_t adler = (s2 << 16) | s1;

  std::vector<uint8_t> zstream;
  zstream.reserve(raw.size() + 11);
  zstream.push_back(0x78);  // zlib header (deflate, 32K window)
  zstream.push_back(0x01);  // FCHECK
  zstream.push_back(0x01);  // final stored block (BFINAL=1, BTYPE=00)
  const uint16_t len16 = static_cast<uint16_t>(raw.size());
  const uint16_t nlen16 = static_cast<uint16_t>(~len16);
  zstream.push_back(static_cast<uint8_t>(len16 & 0xFF));
  zstream.push_back(static_cast<uint8_t>((len16 >> 8) & 0xFF));
  zstream.push_back(static_cast<uint8_t>(nlen16 & 0xFF));
  zstream.push_back(static_cast<uint8_t>((nlen16 >> 8) & 0xFF));
  zstream.insert(zstream.end(), raw.begin(), raw.end());
  AppendBigEndian32(&zstream, adler);

  std::vector<uint8_t> png = {0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n'};
  png.reserve(zstream.size() + 64);

  uint8_t ihdr[13] = {0};
  ihdr[0] = static_cast<uint8_t>((width >> 24) & 0xFF);
  ihdr[1] = static_cast<uint8_t>((width >> 16) & 0xFF);
  ihdr[2] = static_cast<uint8_t>((width >> 8) & 0xFF);
  ihdr[3] = static_cast<uint8_t>(width & 0xFF);
  ihdr[4] = static_cast<uint8_t>((height >> 24) & 0xFF);
  ihdr[5] = static_cast<uint8_t>((height >> 16) & 0xFF);
  ihdr[6] = static_cast<uint8_t>((height >> 8) & 0xFF);
  ihdr[7] = static_cast<uint8_t>(height & 0xFF);
  ihdr[8] = 8;  // bit depth
  ihdr[9] = 6;  // RGBA color type
  AppendPngChunk(&png, "IHDR", ihdr, sizeof(ihdr));
  AppendPngChunk(&png, "IDAT", zstream.data(), zstream.size());
  AppendPngChunk(&png, "IEND", nullptr, 0);
  return png;
}

std::wstring ResolveExecutablePathIfBare(const std::wstring& input) {
  if (input.empty()) return input;
  const DWORD attrs = GetFileAttributesW(input.c_str());
  if (attrs != INVALID_FILE_ATTRIBUTES &&
      (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0) {
    return input;
  }

  std::wstring base = input;
  const size_t slash = base.find_last_of(L"\\/");
  if (slash != std::wstring::npos) {
    base = base.substr(slash + 1);
  }
  if (base.empty()) return input;

  wchar_t search_buf[MAX_PATH] = {0};
  if (SearchPathW(nullptr, base.c_str(), L".exe", MAX_PATH, search_buf,
                  nullptr) > 0) {
    return std::wstring(search_buf);
  }

  std::wstring target_exe = base;
  if (target_exe.size() < 4 ||
      _wcsicmp(target_exe.c_str() + target_exe.size() - 4, L".exe") != 0) {
    target_exe += L".exe";
  }

  HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snap != INVALID_HANDLE_VALUE) {
    PROCESSENTRY32W pe{};
    pe.dwSize = sizeof(pe);
    if (Process32FirstW(snap, &pe)) {
      do {
        if (_wcsicmp(pe.szExeFile, target_exe.c_str()) == 0 ||
            _wcsicmp(pe.szExeFile, base.c_str()) == 0) {
          HANDLE proc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE,
                                    pe.th32ProcessID);
          if (proc != nullptr) {
            wchar_t full_path[MAX_PATH * 2] = {0};
            DWORD cap = MAX_PATH * 2;
            const BOOL ok =
                QueryFullProcessImageNameW(proc, 0, full_path, &cap);
            CloseHandle(proc);
            if (ok && cap > 0) {
              CloseHandle(snap);
              return std::wstring(full_path, cap);
            }
          }
        }
      } while (Process32NextW(snap, &pe));
    }
    CloseHandle(snap);
  }
  return input;
}

HANDLE g_single_instance_mutex = nullptr;

struct PipeReaderContext {
  std::shared_ptr<DesktopBridge::SharedLogQueue> log_state;
  HANDLE read_pipe;
  HWND target_hwnd;
  bool forward_logs;
  bool notify_exit_on_eof;
  DWORD service_pid;
};

struct ProcessWaitContext {
  HANDLE process_handle;
  DWORD pid;
  HWND target_hwnd;
};

DWORD WINAPI PipeReaderThreadProc(LPVOID param) {
  auto* ctx = static_cast<PipeReaderContext*>(param);
  char buffer[2048];
  std::string leftover;
  DWORD bytes_read = 0;
  while (ReadFile(ctx->read_pipe, buffer, sizeof(buffer) - 1, &bytes_read,
                  nullptr) &&
         bytes_read > 0) {
    if (!ctx->forward_logs || !ctx->log_state ||
        !ctx->log_state->alive.load()) {
      continue;
    }
    buffer[bytes_read] = '\0';
    leftover.append(buffer, bytes_read);
    size_t pos = 0;
    bool enqueued_any = false;
    while ((pos = leftover.find('\n')) != std::string::npos) {
      std::string line = leftover.substr(0, pos);
      if (!line.empty() && line.back() == '\r') line.pop_back();
      leftover.erase(0, pos + 1);
      if (!line.empty()) {
        std::lock_guard<std::mutex> lock(ctx->log_state->mutex);
        if (ctx->log_state->pending_logs.size() < 250) {
          ctx->log_state->pending_logs.push_back(std::move(line));
          enqueued_any = true;
        }
      }
    }
    // Coalesce PostMessageW so bursts of stdout lines never flood the Win32 queue
    if (enqueued_any && ctx->log_state->alive.load() &&
        ctx->target_hwnd != nullptr && IsWindow(ctx->target_hwnd)) {
      if (!ctx->log_state->post_pending.exchange(true)) {
        PostMessageW(ctx->target_hwnd, DesktopBridge::kWmCoreLogLine, 0, 0);
      }
    }
  }
  CloseHandle(ctx->read_pipe);
  if (ctx->notify_exit_on_eof && ctx->service_pid != 0 &&
      ctx->target_hwnd != nullptr && IsWindow(ctx->target_hwnd)) {
    PostMessageW(ctx->target_hwnd, DesktopBridge::kWmCoreProcessExited,
                 static_cast<WPARAM>(ctx->service_pid), static_cast<LPARAM>(0));
  }
  delete ctx;
  return 0;
}

DWORD WINAPI ProcessWaitThreadProc(LPVOID param) {
  auto* ctx = static_cast<ProcessWaitContext*>(param);
  WaitForSingleObject(ctx->process_handle, INFINITE);
  DWORD code = 0;
  GetExitCodeProcess(ctx->process_handle, &code);
  CloseHandle(ctx->process_handle);
  if (ctx->target_hwnd != nullptr && IsWindow(ctx->target_hwnd)) {
    PostMessageW(ctx->target_hwnd, DesktopBridge::kWmCoreProcessExited,
                 static_cast<WPARAM>(ctx->pid), static_cast<LPARAM>(code));
  }
  delete ctx;
  return 0;
}

std::wstring WideFromUtf8(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  int count = MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                                  static_cast<int>(utf8.size()), nullptr, 0);
  if (count <= 0) return std::wstring();
  std::wstring out(static_cast<size_t>(count), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()),
                      &out[0], count);
  return out;
}

std::string Utf8FromWide(const std::wstring& wide) {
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

std::wstring ReadRegString(HKEY root,
                           const wchar_t* subkey,
                           const wchar_t* value_name,
                           bool* out_exists) {
  wchar_t buf[2048] = {0};
  DWORD sz = sizeof(buf);
  if (RegGetValueW(root, subkey, value_name, RRF_RT_REG_SZ, nullptr, buf,
                   &sz) == ERROR_SUCCESS) {
    if (out_exists) *out_exists = true;
    return std::wstring(buf);
  }
  if (out_exists) *out_exists = false;
  return std::wstring();
}

const std::string* GetStringArg(const flutter::EncodableMap& map,
                                const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return nullptr;
  return std::get_if<std::string>(&it->second);
}

const bool* GetBoolArg(const flutter::EncodableMap& map, const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return nullptr;
  return std::get_if<bool>(&it->second);
}

const int32_t* GetIntArg(const flutter::EncodableMap& map, const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return nullptr;
  return std::get_if<int32_t>(&it->second);
}

void RefreshWinInet() {
  InternetSetOptionW(nullptr, INTERNET_OPTION_SETTINGS_CHANGED, nullptr, 0);
  InternetSetOptionW(nullptr, INTERNET_OPTION_REFRESH, nullptr, 0);
}

BOOL WINAPI AxiomCtrlBreakGuard(DWORD ctrl_type) {
  if (ctrl_type == CTRL_C_EVENT || ctrl_type == CTRL_BREAK_EVENT) {
    return TRUE;
  }
  return FALSE;
}

bool TryGracefulTerminateChild(DWORD pid,
                               HANDLE process_handle,
                               DWORD wait_ms) {
  if (pid == 0 || process_handle == nullptr) return false;
  if (WaitForSingleObject(process_handle, 0) == WAIT_OBJECT_0) {
    return true;
  }
  const bool had_console = (GetConsoleWindow() != nullptr);
  if (had_console) {
    FreeConsole();
  }
  bool signaled = false;
  if (AttachConsole(pid)) {
    SetConsoleCtrlHandler(AxiomCtrlBreakGuard, TRUE);
    signaled = (GenerateConsoleCtrlEvent(CTRL_BREAK_EVENT, pid) != FALSE);
    if (signaled) {
      Sleep(15);
    }
    FreeConsole();
    SetConsoleCtrlHandler(AxiomCtrlBreakGuard, FALSE);
  }
  if (!signaled) {
    return false;
  }
  return WaitForSingleObject(process_handle, wait_ms) == WAIT_OBJECT_0;
}

}  // namespace

void DesktopBridge::SetSingleInstanceMutex(HANDLE mutex_handle) {
  g_single_instance_mutex = mutex_handle;
}

void DesktopBridge::ReleaseSingleInstanceMutex() {
  if (g_single_instance_mutex != nullptr) {
    ReleaseMutex(g_single_instance_mutex);
    CloseHandle(g_single_instance_mutex);
    g_single_instance_mutex = nullptr;
  }
}

void DesktopBridge::CleanupResidualSystemProxyOnStartup() {
  if (IsSystemProxyManagedByAxiom()) {
    DisableSystemProxyNative();
  }
}

DesktopBridge::DesktopBridge(HWND hwnd,
                             flutter::BinaryMessenger* messenger,
                             bool auto_connect_requested,
                             const std::string& initial_deep_link)
    : hwnd_(hwnd),
      messenger_(messenger),
      auto_connect_requested_(auto_connect_requested),
      initial_deep_link_(initial_deep_link),
      log_state_(std::make_shared<SharedLogQueue>()) {
  wm_taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
  if (hwnd_ != nullptr) {
    ChangeWindowMessageFilterEx(hwnd_, kWmWakeExistingWindow, MSGFLT_ALLOW,
                                nullptr);
    ChangeWindowMessageFilterEx(hwnd_, WM_COPYDATA, MSGFLT_ALLOW, nullptr);
    ChangeWindowMessageFilterEx(hwnd_, WM_DROPFILES, MSGFLT_ALLOW, nullptr);
    ChangeWindowMessageFilterEx(hwnd_, 0x0049, MSGFLT_ALLOW, nullptr);
    DragAcceptFiles(hwnd_, TRUE);
    if (wm_taskbar_created_ != 0) {
      ChangeWindowMessageFilterEx(hwnd_, wm_taskbar_created_, MSGFLT_ALLOW,
                                  nullptr);
    }
    if (WTSRegisterSessionNotification(hwnd_, NOTIFY_FOR_THIS_SESSION)) {
      wts_registered_ = true;
    }
    display_power_notify_ = RegisterPowerSettingNotification(
        hwnd_, &kGuidConsoleDisplayState, DEVICE_NOTIFY_WINDOW_HANDLE);
  }
  RegisterUrlProtocolsNative();
  RegisterMethodChannel();
  LoadStatusIcons();
  SetupTrayIcon();
  ApplyVisualStatus(true);
}

DesktopBridge::~DesktopBridge() {
  if (log_state_) {
    log_state_->alive.store(false);
  }
  ShutdownCleanup();
}

void DesktopBridge::ShutdownCleanup() {
  if (hwnd_ != nullptr && IsWindow(hwnd_)) {
    DragAcceptFiles(hwnd_, FALSE);
  }
  if (hotkey_registered_ && hwnd_ != nullptr) {
    UnregisterHotKey(hwnd_, kHotkeyToggleProxyId);
    hotkey_registered_ = false;
  }
  if (wts_registered_ && hwnd_ != nullptr && IsWindow(hwnd_)) {
    WTSUnRegisterSessionNotification(hwnd_);
    wts_registered_ = false;
  }
  if (display_power_notify_ != nullptr) {
    UnregisterPowerSettingNotification(display_power_notify_);
    display_power_notify_ = nullptr;
  }
  RemoveTrayIcon();
  DestroyStatusIcons();
  StopHiddenProcess(false);
  StopHiddenProcess(true);
  if (IsSystemProxyManagedByAxiom()) {
    DisableSystemProxyNative();
  }
}

void DesktopBridge::RegisterMethodChannel() {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger_, "app.mifan.client/desktop_control",
      &flutter::StandardMethodCodec::GetInstance());

  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        const auto* args =
            call.arguments()
                ? std::get_if<flutter::EncodableMap>(call.arguments())
                : nullptr;

        if (method == "getInitialDesktopState") {
          bool svc_installed = false;
          bool svc_running = false;
          AxiomTunService::QueryStatus(&svc_installed, &svc_running);
          tun_service_running_ = svc_running;
          flutter::EncodableMap res;
          res[flutter::EncodableValue("isAdmin")] =
              flutter::EncodableValue(IsRunningAsAdminNative());
          res[flutter::EncodableValue("autoStart")] =
              flutter::EncodableValue(IsAutoStartEnabledNative());
          res[flutter::EncodableValue("autoConnect")] =
              flutter::EncodableValue(auto_connect_requested_);
          res[flutter::EncodableValue("initialDeepLink")] =
              flutter::EncodableValue(initial_deep_link_);
          res[flutter::EncodableValue("tunServiceInstalled")] =
              flutter::EncodableValue(svc_installed);
          res[flutter::EncodableValue("tunServiceRunning")] =
              flutter::EncodableValue(svc_running);
          auto_connect_requested_ = false;
          initial_deep_link_.clear();
          result->Success(flutter::EncodableValue(res));
          return;
        }

        if (method == "queryTunServiceStatus") {
          bool svc_installed = false;
          bool svc_running = false;
          AxiomTunService::QueryStatus(&svc_installed, &svc_running);
          tun_service_running_ = svc_running;
          flutter::EncodableMap res;
          res[flutter::EncodableValue("installed")] =
              flutter::EncodableValue(svc_installed);
          res[flutter::EncodableValue("running")] =
              flutter::EncodableValue(svc_running);
          result->Success(flutter::EncodableValue(res));
          return;
        }

        if (method == "setTunServiceEnabled") {
          bool enable = false;
          if (args != nullptr) {
            if (const auto* e = GetBoolArg(*args, "enabled")) enable = *e;
          }
          const bool ok = AxiomTunService::SetServiceEnabledInteractive(enable);
          bool svc_installed = false;
          bool svc_running = false;
          AxiomTunService::QueryStatus(&svc_installed, &svc_running);
          tun_service_running_ = svc_running;
          flutter::EncodableMap res;
          res[flutter::EncodableValue("ok")] = flutter::EncodableValue(ok);
          res[flutter::EncodableValue("installed")] =
              flutter::EncodableValue(svc_installed);
          res[flutter::EncodableValue("running")] =
              flutter::EncodableValue(svc_running);
          result->Success(flutter::EncodableValue(res));
          return;
        }

        if (method == "listUwpLoopbackApps") {
          const std::vector<UwpAppEntry> apps =
              AxiomTunService::ListUwpLoopbackApps();
          flutter::EncodableList list;
          list.reserve(apps.size());
          for (const auto& app : apps) {
            flutter::EncodableMap item;
            item[flutter::EncodableValue("sid")] =
                flutter::EncodableValue(app.sid);
            item[flutter::EncodableValue("displayName")] =
                flutter::EncodableValue(app.display_name);
            item[flutter::EncodableValue("packageFamily")] =
                flutter::EncodableValue(app.package_family);
            item[flutter::EncodableValue("exempt")] =
                flutter::EncodableValue(app.exempt);
            list.push_back(flutter::EncodableValue(std::move(item)));
          }
          result->Success(flutter::EncodableValue(list));
          return;
        }

        if (method == "setUwpLoopbackExempt") {
          std::string sid;
          bool exempt = true;
          if (args != nullptr) {
            if (const auto* s = GetStringArg(*args, "sid")) sid = *s;
            if (const auto* e = GetBoolArg(*args, "exempt")) exempt = *e;
          }
          const bool ok =
              AxiomTunService::SetUwpLoopbackExempt(WideFromUtf8(sid), exempt);
          result->Success(flutter::EncodableValue(ok));
          return;
        }

        if (method == "enableSystemProxy") {
          std::string host = "127.0.0.1";
          int32_t port = 10808;
          std::string bypass =
              "localhost;127.*;10.*;172.16.*;172.17.*;172.18.*;172.19.*;"
              "172.20.*;172.21.*;172.22.*;172.23.*;172.24.*;172.25.*;172.26.*;"
              "172.27.*;172.28.*;172.29.*;172.30.*;172.31.*;192.168.*;<local>";
          if (args != nullptr) {
            if (const auto* h = GetStringArg(*args, "host")) host = *h;
            if (const auto* p = GetIntArg(*args, "port")) port = *p;
            if (const auto* b = GetStringArg(*args, "bypass")) bypass = *b;
          }
          std::wstring server =
              WideFromUtf8(host + ":" + std::to_string(port));
          bool ok = EnableSystemProxyNative(server, WideFromUtf8(bypass));
          result->Success(flutter::EncodableValue(ok));
          return;
        }

        if (method == "disableSystemProxy") {
          bool ok = DisableSystemProxyNative();
          result->Success(flutter::EncodableValue(ok));
          return;
        }

        if (method == "isRunningAsAdmin") {
          result->Success(flutter::EncodableValue(IsRunningAsAdminNative()));
          return;
        }

        if (method == "relaunchAsAdmin") {
          std::wstring extra = L"--elevated-relaunch --auto-connect";
          if (args != nullptr) {
            if (const auto* a = GetStringArg(*args, "args")) {
              extra = WideFromUtf8(*a);
            }
          }
          bool launched = RelaunchAsAdminNative(extra);
          result->Success(flutter::EncodableValue(launched));
          if (launched) {
            if (hwnd_ != nullptr) {
              PostMessageW(hwnd_, kWmAsyncDestroyWindow, 0, 0);
            } else {
              PostQuitMessage(0);
            }
          }
          return;
        }

        if (method == "setAutoStart") {
          bool enabled = false;
          if (args != nullptr) {
            if (const auto* e = GetBoolArg(*args, "enabled")) enabled = *e;
          }
          bool ok = SetAutoStartEnabledNative(enabled);
          result->Success(flutter::EncodableValue(ok));
          return;
        }

        if (method == "setCloseToTray") {
          if (args != nullptr) {
            if (const auto* c = GetBoolArg(*args, "enabled")) {
              close_to_tray_ = *c;
            }
          }
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (method == "setWindowAcrylic") {
          bool enabled = true;
          int32_t dark_mode = -1;
          if (args != nullptr) {
            if (const auto* e = GetBoolArg(*args, "enabled")) enabled = *e;
            if (const auto* d = GetIntArg(*args, "darkMode")) dark_mode = *d;
          }
          acrylic_enabled_ = enabled;
          dark_mode_override_ = dark_mode;
          if (hwnd_ != nullptr) {
            ApplyWindowBackdropNative(hwnd_, acrylic_enabled_,
                                      dark_mode_override_);
          }
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (method == "updateTrayStatus") {
          if (args != nullptr) {
            if (const auto* c = GetBoolArg(*args, "connected")) {
              is_connected_ = *c;
            }
            if (const auto* s = GetStringArg(*args, "status")) {
              if (*s == "connected") {
                visual_state_ = ProxyVisualState::kConnected;
                is_connected_ = true;
              } else if (*s == "connecting") {
                visual_state_ = ProxyVisualState::kConnecting;
              } else {
                visual_state_ = ProxyVisualState::kDisconnected;
                is_connected_ = false;
              }
            } else {
              visual_state_ = is_connected_ ? ProxyVisualState::kConnected
                                            : ProxyVisualState::kDisconnected;
            }
            if (const auto* m = GetStringArg(*args, "mode")) {
              current_mode_ = *m;
            }
            if (const auto* rp = GetStringArg(*args, "routingPreset")) {
              routing_preset_ = *rp;
            }
            if (const auto* fp = GetBoolArg(*args, "isFullProfile")) {
              is_full_profile_ = *fp;
            }
            if (const auto* tsr = GetBoolArg(*args, "tunServiceRunning")) {
              tun_service_running_ = *tsr;
            }
            if (const auto* p = GetIntArg(*args, "mixedPort")) {
              if (*p > 0 && *p <= 65535) {
                mixed_port_ = *p;
              }
            }
            if (const auto* lan = GetBoolArg(*args, "allowLan")) {
              allow_lan_ = *lan;
            }
            if (const auto* v = GetStringArg(*args, "labelStatusConnected")) {
              label_status_connected_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelStatusConnecting")) {
              label_status_connecting_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelStatusDisconnected")) {
              label_status_disconnected_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelLocal")) {
              label_local_prefix_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelLan")) {
              label_lan_prefix_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelShow")) {
              label_show_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelDisconnect")) {
              label_disconnect_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelConnect")) {
              label_connect_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelModeSystemProxy")) {
              label_mode_system_proxy_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelModeTun")) {
              label_mode_tun_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelModeTunAdmin")) {
              label_mode_tun_admin_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelModeProxyOnly")) {
              label_mode_proxy_only_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelMenuNodes")) {
              label_menu_nodes_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelMenuRouting")) {
              label_menu_routing_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelMenuInbound")) {
              label_menu_inbound_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelRoutingRule")) {
              label_routing_rule_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelRoutingSelective")) {
              label_routing_selective_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelRoutingGlobal")) {
              label_routing_global_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelRoutingDirect")) {
              label_routing_direct_ = WideFromUtf8(*v);
            }
            if (const auto* v = GetStringArg(*args, "labelQuit")) {
              label_quit_ = WideFromUtf8(*v);
            }
            auto groups_it = args->find(flutter::EncodableValue("trayGroups"));
            if (groups_it != args->end()) {
              if (const auto* raw_groups =
                      std::get_if<flutter::EncodableList>(&groups_it->second)) {
                tray_groups_.clear();
                for (const auto& g_val : *raw_groups) {
                  const auto* g_map = std::get_if<flutter::EncodableMap>(&g_val);
                  if (g_map == nullptr) continue;
                  TrayMenuGroupSpec group_spec;
                  if (const auto* gt = GetStringArg(*g_map, "title")) {
                    group_spec.title = WideFromUtf8(*gt);
                  }
                  auto items_it =
                      g_map->find(flutter::EncodableValue("items"));
                  if (items_it != g_map->end()) {
                    if (const auto* raw_items =
                            std::get_if<flutter::EncodableList>(
                                &items_it->second)) {
                      for (const auto& i_val : *raw_items) {
                        const auto* i_map =
                            std::get_if<flutter::EncodableMap>(&i_val);
                        if (i_map == nullptr) continue;
                        TrayMenuItemSpec item_spec;
                        if (const auto* sep =
                                GetBoolArg(*i_map, "separator")) {
                          item_spec.is_separator = *sep;
                        }
                        if (!item_spec.is_separator) {
                          if (const auto* lbl = GetStringArg(*i_map, "label")) {
                            item_spec.label = WideFromUtf8(*lbl);
                          }
                          if (const auto* pl =
                                  GetStringArg(*i_map, "payload")) {
                            item_spec.payload = *pl;
                          }
                          if (const auto* chk =
                                  GetBoolArg(*i_map, "checked")) {
                            item_spec.checked = *chk;
                          }
                          if (item_spec.label.empty()) continue;
                        }
                        group_spec.items.push_back(std::move(item_spec));
                      }
                    }
                  }
                  if (!group_spec.items.empty()) {
                    tray_groups_.push_back(std::move(group_spec));
                  }
                }
              }
            }
            if (const auto* t = GetStringArg(*args, "tooltip")) {
              UpdateTrayTooltip(WideFromUtf8(*t));
            }
            ApplyVisualStatus();
          }
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (method == "startCoreProcess") {
          if (args == nullptr) {
            result->Error("INVALID_ARGS", "Missing arguments");
            return;
          }
          const auto* exe = GetStringArg(*args, "exePath");
          const auto* cmd_args = GetStringArg(*args, "args");
          const auto* work_dir = GetStringArg(*args, "workingDir");
          const auto* cfg_path = GetStringArg(*args, "configPath");
          const auto* use_svc = GetBoolArg(*args, "useTunService");
          const auto* ephem = GetBoolArg(*args, "ephemeral");
          if (exe == nullptr || cmd_args == nullptr) {
            result->Error("INVALID_ARGS", "Missing exePath or args");
            return;
          }
          std::string err;
          bool ok = StartHiddenProcess(
              WideFromUtf8(*exe), WideFromUtf8(*cmd_args),
              work_dir ? WideFromUtf8(*work_dir) : L"",
              cfg_path ? WideFromUtf8(*cfg_path) : L"",
              use_svc != nullptr && *use_svc,
              ephem != nullptr && *ephem, &err);
          flutter::EncodableMap res;
          res[flutter::EncodableValue("ok")] = flutter::EncodableValue(ok);
          res[flutter::EncodableValue("error")] = flutter::EncodableValue(err);
          result->Success(flutter::EncodableValue(res));
          return;
        }

        if (method == "stopCoreProcess") {
          bool ephem = false;
          if (args != nullptr) {
            if (const auto* e = GetBoolArg(*args, "ephemeral")) ephem = *e;
          }
          StopHiddenProcess(ephem);
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (method == "showWindow") {
          RestoreMainWindow();
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (method == "hideWindow") {
          if (hwnd_ != nullptr) {
            ShowWindow(hwnd_, SW_HIDE);
          }
          result->Success(flutter::EncodableValue(true));
          return;
        }

        if (method == "setGlobalHotkey") {
          bool enabled = false;
          int32_t modifiers = 0;
          int32_t vk_code = 0;
          std::string label;
          if (args != nullptr) {
            if (const auto* e = GetBoolArg(*args, "enabled")) enabled = *e;
            if (const auto* m = GetIntArg(*args, "modifiers")) modifiers = *m;
            if (const auto* k = GetIntArg(*args, "vkCode")) vk_code = *k;
            if (const auto* l = GetStringArg(*args, "label")) label = *l;
          }
          if (hotkey_registered_ && hwnd_ != nullptr) {
            UnregisterHotKey(hwnd_, kHotkeyToggleProxyId);
            hotkey_registered_ = false;
          }
          bool ok = true;
          bool conflict = false;
          if (!enabled || vk_code <= 0 || hwnd_ == nullptr) {
            hotkey_label_.clear();
          } else {
            BOOL reg_ok = RegisterHotKey(
                hwnd_, kHotkeyToggleProxyId,
                static_cast<UINT>(modifiers) | MOD_NOREPEAT,
                static_cast<UINT>(vk_code));
            hotkey_registered_ = (reg_ok != FALSE);
            ok = hotkey_registered_;
            conflict = !hotkey_registered_;
            hotkey_label_ = hotkey_registered_ ? WideFromUtf8(label) : L"";
          }
          flutter::EncodableMap res;
          res[flutter::EncodableValue("ok")] = flutter::EncodableValue(ok);
          res[flutter::EncodableValue("conflict")] =
              flutter::EncodableValue(conflict);
          result->Success(flutter::EncodableValue(res));
          return;
        }

        if (method == "exportBackupFile") {
          std::string suggested = "axiom_backup.json";
          std::string content;
          if (args != nullptr) {
            if (const auto* s = GetStringArg(*args, "suggestedName")) {
              suggested = *s;
            }
            if (const auto* c = GetStringArg(*args, "content")) {
              content = *c;
            }
          }
          bool ok = ExportBackupFileNative(WideFromUtf8(suggested), content);
          result->Success(flutter::EncodableValue(ok));
          return;
        }

        if (method == "importBackupFile") {
          std::string content;
          if (ImportBackupFileNative(&content)) {
            result->Success(flutter::EncodableValue(content));
          } else {
            result->Success(flutter::EncodableValue());
          }
          return;
        }

        if (method == "pickProfileFile") {
          std::string name;
          std::string content;
          if (PickProfileFileNative(&name, &content)) {
            flutter::EncodableMap res;
            res[flutter::EncodableValue("name")] = flutter::EncodableValue(name);
            res[flutter::EncodableValue("content")] =
                flutter::EncodableValue(content);
            result->Success(flutter::EncodableValue(res));
          } else {
            result->Success(flutter::EncodableValue());
          }
          return;
        }

        if (method == "getProcessIcon") {
          std::string raw_path;
          if (args != nullptr) {
            if (const auto* p = GetStringArg(*args, "path")) raw_path = *p;
          }
          if (raw_path.empty()) {
            result->Success(flutter::EncodableValue());
            return;
          }
          std::vector<uint8_t> png =
              ExtractProcessIconPngNative(WideFromUtf8(raw_path));
          if (!png.empty()) {
            result->Success(flutter::EncodableValue(png));
          } else {
            result->Success(flutter::EncodableValue());
          }
          return;
        }

        if (method == "exitApp") {
          close_to_tray_ = false;
          result->Success(flutter::EncodableValue(true));
          if (hwnd_ != nullptr) {
            PostMessageW(hwnd_, kWmAsyncDestroyWindow, 0, 0);
          } else {
            ShutdownCleanup();
            PostQuitMessage(0);
          }
          return;
        }

        result->NotImplemented();
      });
}

void DesktopBridge::LoadStatusIcons() {
  DestroyStatusIcons();
  HINSTANCE inst = GetModuleHandleW(nullptr);
  if (inst == nullptr) return;

  int sm_cx = GetSystemMetrics(SM_CXSMICON);
  int sm_cy = GetSystemMetrics(SM_CYSMICON);
  int lg_cx = GetSystemMetrics(SM_CXICON);
  int lg_cy = GetSystemMetrics(SM_CYICON);
  if (hwnd_ != nullptr) {
    const UINT dpi = FlutterDesktopGetDpiForHWND(hwnd_);
    if (dpi > 0) {
      sm_cx = MulDiv(16, static_cast<int>(dpi), 96);
      sm_cy = sm_cx;
      lg_cx = MulDiv(32, static_cast<int>(dpi), 96);
      lg_cy = lg_cx;
    }
  }
  if (sm_cx <= 0) sm_cx = 16;
  if (sm_cy <= 0) sm_cy = 16;
  if (lg_cx <= 0) lg_cx = 32;
  if (lg_cy <= 0) lg_cy = 32;

  auto load_icon = [inst](WORD id, int cx, int cy) -> HICON {
    return static_cast<HICON>(LoadImageW(inst, MAKEINTRESOURCEW(id), IMAGE_ICON,
                                         cx, cy, LR_DEFAULTCOLOR));
  };

  app_big_icon_ = load_icon(IDI_APP_ICON, lg_cx, lg_cy);
  app_small_icon_ = load_icon(IDI_APP_ICON, sm_cx, sm_cy);
  disconnected_big_icon_ = load_icon(IDI_TRAY_DISCONNECTED, lg_cx, lg_cy);
  tray_disconnected_icon_ = load_icon(IDI_TRAY_DISCONNECTED, sm_cx, sm_cy);
  tray_connecting_icon_ = load_icon(IDI_TRAY_CONNECTING, sm_cx, sm_cy);
  tray_connected_icon_ = load_icon(IDI_TRAY_CONNECTED, sm_cx, sm_cy);
  connecting_big_icon_ = load_icon(IDI_TRAY_CONNECTING, lg_cx, lg_cy);
  connected_big_icon_ = load_icon(IDI_TRAY_CONNECTED, lg_cx, lg_cy);
}

void DesktopBridge::DestroyStatusIcons() {
  auto release_icon = [](HICON& icon) {
    if (icon != nullptr) {
      DestroyIcon(icon);
      icon = nullptr;
    }
  };
  release_icon(app_big_icon_);
  release_icon(app_small_icon_);
  release_icon(disconnected_big_icon_);
  release_icon(tray_disconnected_icon_);
  release_icon(tray_connecting_icon_);
  release_icon(tray_connected_icon_);
  release_icon(connecting_big_icon_);
  release_icon(connected_big_icon_);
}

HICON DesktopBridge::CurrentTrayIcon() const {
  HICON chosen = nullptr;
  switch (visual_state_) {
    case ProxyVisualState::kConnected:
      chosen = tray_connected_icon_;
      break;
    case ProxyVisualState::kConnecting:
      chosen = tray_connecting_icon_;
      break;
    case ProxyVisualState::kDisconnected:
      chosen = tray_disconnected_icon_;
      break;
  }
  if (chosen != nullptr) return chosen;
  if (app_small_icon_ != nullptr) return app_small_icon_;
  return LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
}

void DesktopBridge::ApplyVisualStatus(bool force) {
  if (!force && visual_status_initialized_ &&
      applied_visual_state_ == visual_state_) {
    return;
  }
  visual_status_initialized_ = true;
  applied_visual_state_ = visual_state_;

  // 1. Update System Tray icon: cool-mist gray standby -> soft half-lit -> vivid full-color (zero badges)
  if (tray_added_) {
    nid_.hIcon = CurrentTrayIcon();
    wcsncpy_s(nid_.szTip, last_tooltip_.c_str(), _TRUNCATE);
    nid_.uFlags = NIF_ICON | NIF_TIP;
    Shell_NotifyIconW(NIM_MODIFY, &nid_);
  }

  // 2. Update running Window / Taskbar icon in matching pure color state (zero overlay badges)
  if (hwnd_ == nullptr || !IsWindow(hwnd_)) return;

  HICON big_icon = app_big_icon_;
  HICON small_icon = app_small_icon_;
  switch (visual_state_) {
    case ProxyVisualState::kConnected:
      if (connected_big_icon_ != nullptr) big_icon = connected_big_icon_;
      if (tray_connected_icon_ != nullptr) small_icon = tray_connected_icon_;
      break;
    case ProxyVisualState::kConnecting:
      if (connecting_big_icon_ != nullptr) big_icon = connecting_big_icon_;
      if (tray_connecting_icon_ != nullptr) small_icon = tray_connecting_icon_;
      break;
    case ProxyVisualState::kDisconnected:
      if (disconnected_big_icon_ != nullptr) big_icon = disconnected_big_icon_;
      if (tray_disconnected_icon_ != nullptr) small_icon = tray_disconnected_icon_;
      break;
  }
  if (big_icon != nullptr) {
    SendMessageW(hwnd_, WM_SETICON, ICON_BIG,
                 reinterpret_cast<LPARAM>(big_icon));
  }
  if (small_icon != nullptr) {
    SendMessageW(hwnd_, WM_SETICON, ICON_SMALL,
                 reinterpret_cast<LPARAM>(small_icon));
  }
}

void DesktopBridge::SetupTrayIcon() {
  if (hwnd_ == nullptr || tray_added_) return;
  ZeroMemory(&nid_, sizeof(nid_));
  nid_.cbSize = sizeof(NOTIFYICONDATAW);
  nid_.hWnd = hwnd_;
  nid_.uID = 1;
  nid_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  nid_.uCallbackMessage = kWmTrayCallback;
  nid_.hIcon = CurrentTrayIcon();
  wcsncpy_s(nid_.szTip, last_tooltip_.c_str(), _TRUNCATE);
  if (Shell_NotifyIconW(NIM_ADD, &nid_)) {
    tray_added_ = true;
  }
}

void DesktopBridge::RemoveTrayIcon() {
  if (tray_added_) {
    Shell_NotifyIconW(NIM_DELETE, &nid_);
    tray_added_ = false;
  }
}

void DesktopBridge::UpdateTrayTooltip(const std::wstring& tooltip) {
  if (tooltip == last_tooltip_) return;
  last_tooltip_ = tooltip;
  if (!tray_added_) return;
  wcsncpy_s(nid_.szTip, tooltip.c_str(), _TRUNCATE);
  nid_.uFlags = NIF_TIP;
  Shell_NotifyIconW(NIM_MODIFY, &nid_);
}

void DesktopBridge::RestoreMainWindow() {
  if (hwnd_ == nullptr) return;
  if (!IsWindowVisible(hwnd_)) {
    ShowWindow(hwnd_, SW_SHOW);
  }
  if (IsIconic(hwnd_)) {
    ShowWindow(hwnd_, SW_RESTORE);
  }
  SetForegroundWindow(hwnd_);
  ApplyVisualStatus(true);
}

void DesktopBridge::ShowTrayContextMenu() {
  if (hwnd_ == nullptr) return;
  HMENU menu = CreatePopupMenu();
  if (menu == nullptr) return;

  const bool is_admin = IsRunningAsAdminNative() || tun_service_running_;
  const std::wstring port_str = std::to_wstring(mixed_port_);
  std::wstring status_text;
  switch (visual_state_) {
    case ProxyVisualState::kConnected:
      status_text = label_status_connected_;
      break;
    case ProxyVisualState::kConnecting:
      status_text = label_status_connecting_;
      break;
    case ProxyVisualState::kDisconnected:
      status_text = label_status_disconnected_;
      break;
  }
  std::wstring local_info = status_text + label_local_prefix_ + port_str + L"]";
  if (allow_lan_) {
    local_info += label_lan_prefix_ + port_str + L"]";
  }

  AppendMenuW(menu, MF_STRING, kCmdTrayShow, label_show_.c_str());
  AppendMenuW(menu, MF_STRING | MF_DISABLED | MF_GRAYED, 0, local_info.c_str());
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  std::wstring toggle_label =
      is_connected_ ? label_disconnect_ : label_connect_;
  if (!hotkey_label_.empty()) {
    toggle_label += L" (" + hotkey_label_ + L")";
  }
  AppendMenuW(menu, MF_STRING, kCmdTrayToggleConnect, toggle_label.c_str());
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);

  // 1. Cascading Node / Policy Group Selection Submenu
  active_menu_payloads_.clear();
  if (!tray_groups_.empty()) {
    auto populate_submenu = [this](HMENU sub,
                                   const std::vector<TrayMenuItemSpec>& items) {
      for (const auto& item : items) {
        if (item.is_separator) {
          AppendMenuW(sub, MF_SEPARATOR, 0, nullptr);
          continue;
        }
        const UINT cmd_id =
            kCmdTrayDynamicBase +
            static_cast<UINT>(active_menu_payloads_.size());
        if (cmd_id >= kCmdTrayDynamicLimit) break;
        active_menu_payloads_.push_back(item.payload);
        AppendMenuW(sub,
                    MF_STRING | (item.checked ? MF_CHECKED : MF_UNCHECKED),
                    cmd_id, item.label.c_str());
      }
    };

    HMENU nodes_menu = CreatePopupMenu();
    if (nodes_menu != nullptr) {
      if (tray_groups_.size() == 1 && tray_groups_[0].title.empty()) {
        populate_submenu(nodes_menu, tray_groups_[0].items);
      } else {
        for (const auto& grp : tray_groups_) {
          HMENU grp_sub = CreatePopupMenu();
          if (grp_sub == nullptr) continue;
          populate_submenu(grp_sub, grp.items);
          const std::wstring& title =
              grp.title.empty() ? label_menu_nodes_ : grp.title;
          AppendMenuW(nodes_menu, MF_POPUP,
                      reinterpret_cast<UINT_PTR>(grp_sub), title.c_str());
        }
      }
      AppendMenuW(menu, MF_POPUP, reinterpret_cast<UINT_PTR>(nodes_menu),
                  label_menu_nodes_.c_str());
    }
  }

  // 2. Cascading Routing Mode Submenu (in Node List Mode)
  if (!is_full_profile_) {
    HMENU routing_menu = CreatePopupMenu();
    if (routing_menu != nullptr) {
      AppendMenuW(routing_menu,
                  MF_STRING | (routing_preset_ == "bypassLanAndCn"
                                   ? MF_CHECKED
                                   : MF_UNCHECKED),
                  kCmdTrayRoutingRule, label_routing_rule_.c_str());
      AppendMenuW(routing_menu,
                  MF_STRING | (routing_preset_ == "gfwOnly" ? MF_CHECKED
                                                            : MF_UNCHECKED),
                  kCmdTrayRoutingSelective, label_routing_selective_.c_str());
      AppendMenuW(routing_menu,
                  MF_STRING | (routing_preset_ == "globalProxy" ? MF_CHECKED
                                                                : MF_UNCHECKED),
                  kCmdTrayRoutingGlobal, label_routing_global_.c_str());
      AppendMenuW(routing_menu,
                  MF_STRING | (routing_preset_ == "directAll" ? MF_CHECKED
                                                              : MF_UNCHECKED),
                  kCmdTrayRoutingDirect, label_routing_direct_.c_str());
      AppendMenuW(menu, MF_POPUP, reinterpret_cast<UINT_PTR>(routing_menu),
                  label_menu_routing_.c_str());
    }
  }

  // 3. Cascading Inbound Takeover Mode Submenu
  HMENU inbound_menu = CreatePopupMenu();
  if (inbound_menu != nullptr) {
    AppendMenuW(
        inbound_menu,
        MF_STRING | (current_mode_ == "systemProxy" ? MF_CHECKED : MF_UNCHECKED),
        kCmdTrayModeSystemProxy, label_mode_system_proxy_.c_str());
    AppendMenuW(
        inbound_menu,
        MF_STRING | (current_mode_ == "tun" ? MF_CHECKED : MF_UNCHECKED),
        kCmdTrayModeTun,
        is_admin ? label_mode_tun_.c_str() : label_mode_tun_admin_.c_str());
    AppendMenuW(
        inbound_menu,
        MF_STRING | (current_mode_ == "proxyOnly" ? MF_CHECKED : MF_UNCHECKED),
        kCmdTrayModeProxyOnly, label_mode_proxy_only_.c_str());
    AppendMenuW(menu, MF_POPUP, reinterpret_cast<UINT_PTR>(inbound_menu),
                label_menu_inbound_.c_str());
  }

  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kCmdTrayExit, label_quit_.c_str());

  POINT pt;
  GetCursorPos(&pt);
  SetForegroundWindow(hwnd_);
  TrackPopupMenu(menu, TPM_RIGHTBUTTON | TPM_BOTTOMALIGN, pt.x, pt.y, 0, hwnd_,
                 nullptr);
  PostMessageW(hwnd_, WM_NULL, 0, 0);
  DestroyMenu(menu);
}

void DesktopBridge::NotifyDartEvent(const std::string& action,
                                    const std::string& payload) {
  if (!channel_) return;
  flutter::EncodableMap args;
  args[flutter::EncodableValue("action")] = flutter::EncodableValue(action);
  args[flutter::EncodableValue("payload")] = flutter::EncodableValue(payload);
  channel_->InvokeMethod("onDesktopEvent",
                         std::make_unique<flutter::EncodableValue>(args));
}

bool DesktopBridge::HandleWindowMessage(HWND hwnd,
                                        UINT message,
                                        WPARAM wparam,
                                        LPARAM lparam,
                                        LRESULT* out_result) {
  // Restore tray & window status icons automatically if Windows Explorer restarts
  if (wm_taskbar_created_ != 0 && message == wm_taskbar_created_) {
    tray_added_ = false;
    SetupTrayIcon();
    ApplyVisualStatus(true);
    *out_result = 0;
    return true;
  }

  switch (message) {
    case 0x02E0: {  // WM_DPICHANGED: reload DPI-matched status icons
      LoadStatusIcons();
      ApplyVisualStatus(true);
      return false;
    }

    case WM_DWMCOLORIZATIONCOLORCHANGED: {
      ApplyWindowBackdropNative(hwnd, acrylic_enabled_, dark_mode_override_);
      *out_result = 0;
      return true;
    }

    case WM_SETTINGCHANGE: {
      if (lparam != 0 &&
          _wcsicmp(reinterpret_cast<const wchar_t*>(lparam),
                   L"ImmersiveColorSet") == 0) {
        ApplyWindowBackdropNative(hwnd, acrylic_enabled_, dark_mode_override_);
      }
      return false;
    }

    case WM_WTSSESSION_CHANGE: {
      if (wparam == WTS_SESSION_LOCK || wparam == WTS_CONSOLE_DISCONNECT ||
          wparam == WTS_REMOTE_DISCONNECT) {
        NotifyDartEvent("powerPause", "session_lock");
      } else if (wparam == WTS_SESSION_UNLOCK ||
                 wparam == WTS_CONSOLE_CONNECT ||
                 wparam == WTS_REMOTE_CONNECT) {
        NotifyDartEvent("powerResume", "session_unlock");
      }
      return false;
    }

    case WM_POWERBROADCAST: {
      if (wparam == PBT_APMSUSPEND) {
        NotifyDartEvent("powerPause", "system_suspend");
      } else if (wparam == PBT_APMRESUMEAUTOMATIC ||
                 wparam == PBT_APMRESUMESUSPEND) {
        NotifyDartEvent("powerResume", "system_resume");
      } else if (wparam == PBT_POWERSETTINGCHANGE && lparam != 0) {
        const auto* pbs =
            reinterpret_cast<const POWERBROADCAST_SETTING*>(lparam);
        if (IsEqualGUID(pbs->PowerSetting, kGuidConsoleDisplayState) &&
            pbs->DataLength >= sizeof(DWORD)) {
          const DWORD display_state =
              *reinterpret_cast<const DWORD*>(pbs->Data);
          if (display_state == 0) {
            NotifyDartEvent("powerPause", "display_off");
          } else if (display_state == 1) {
            NotifyDartEvent("powerResume", "display_on");
          }
        }
      }
      return false;
    }

    case WM_SIZE: {
      if (wparam == SIZE_MINIMIZED) {
        NotifyDartEvent("windowMinimized", "");
      } else if (wparam == SIZE_RESTORED || wparam == SIZE_MAXIMIZED) {
        NotifyDartEvent("windowRestored", "");
      }
      return false;
    }

    case WM_GETMINMAXINFO: {
      auto* mmi = reinterpret_cast<MINMAXINFO*>(lparam);
      if (mmi != nullptr) {
        const UINT dpi = FlutterDesktopGetDpiForHWND(hwnd);
        const double scale = dpi > 0 ? (dpi / 96.0) : 1.0;
        mmi->ptMinTrackSize.x = static_cast<LONG>(760.0 * scale);
        mmi->ptMinTrackSize.y = static_cast<LONG>(540.0 * scale);
      }
      *out_result = 0;
      return true;
    }

    case WM_QUERYENDSESSION:
      *out_result = TRUE;
      return true;

    case WM_ENDSESSION:
      // Clear system proxy & stop child core before Windows shutdown / restart / logoff!
      if (wparam != 0) {
        ShutdownCleanup();
      }
      *out_result = 0;
      return true;

    case WM_CLOSE:
      if (close_to_tray_) {
        ShowWindow(hwnd, SW_HIDE);
        *out_result = 0;
        return true;
      }
      ShutdownCleanup();
      return false;

    case kWmWakeExistingWindow:
      RestoreMainWindow();
      *out_result = 0;
      return true;

    case WM_DROPFILES: {
      HDROP hdrop = reinterpret_cast<HDROP>(wparam);
      if (hdrop != nullptr) {
        wchar_t path_buf[MAX_PATH * 2] = {0};
        if (DragQueryFileW(hdrop, 0, path_buf,
                           static_cast<UINT>(MAX_PATH * 2)) > 0) {
          RestoreMainWindow();
          NotifyDartEvent("openLocalFile", Utf8FromWide(path_buf));
        }
        DragFinish(hdrop);
      }
      *out_result = 0;
      return true;
    }

    case WM_COPYDATA: {
      const auto* cds = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
      if (cds != nullptr && cds->dwData == kCopyDataDeepLinkId &&
          cds->lpData != nullptr && cds->cbData > 0 && cds->cbData < 16384) {
        std::string link(static_cast<const char*>(cds->lpData),
                         static_cast<size_t>(cds->cbData));
        RestoreMainWindow();
        NotifyDartEvent("deepLink", link);
        *out_result = TRUE;
        return true;
      }
      break;
    }

    case kWmAsyncDestroyWindow:
      close_to_tray_ = false;
      ShutdownCleanup();
      DestroyWindow(hwnd);
      *out_result = 0;
      return true;

    case kWmTrayCallback:
      if (lparam == WM_LBUTTONUP || lparam == WM_LBUTTONDBLCLK) {
        RestoreMainWindow();
      } else if (lparam == WM_RBUTTONUP || lparam == WM_CONTEXTMENU) {
        ShowTrayContextMenu();
      }
      *out_result = 0;
      return true;

    case WM_COMMAND: {
      UINT cmd = LOWORD(wparam);
      if (cmd == kCmdTrayShow) {
        RestoreMainWindow();
        *out_result = 0;
        return true;
      }
      if (cmd == kCmdTrayToggleConnect) {
        NotifyDartEvent("toggleConnect", "");
        *out_result = 0;
        return true;
      }
      if (cmd == kCmdTrayModeSystemProxy) {
        NotifyDartEvent("setMode", "systemProxy");
        *out_result = 0;
        return true;
      }
      if (cmd == kCmdTrayModeTun) {
        NotifyDartEvent("setMode", "tun");
        *out_result = 0;
        return true;
      }
      if (cmd == kCmdTrayModeProxyOnly) {
        NotifyDartEvent("setMode", "proxyOnly");
        *out_result = 0;
        return true;
      }
      if (cmd == kCmdTrayRoutingRule) {
        NotifyDartEvent("setRoutingPreset", "bypassLanAndCn");
        *out_result = 0;
        return true;
      }
      if (cmd == kCmdTrayRoutingSelective) {
        NotifyDartEvent("setRoutingPreset", "gfwOnly");
        *out_result = 0;
        return true;
      }
      if (cmd == kCmdTrayRoutingGlobal) {
        NotifyDartEvent("setRoutingPreset", "globalProxy");
        *out_result = 0;
        return true;
      }
      if (cmd == kCmdTrayRoutingDirect) {
        NotifyDartEvent("setRoutingPreset", "directAll");
        *out_result = 0;
        return true;
      }
      if (cmd >= kCmdTrayDynamicBase &&
          cmd < kCmdTrayDynamicBase +
                    static_cast<UINT>(active_menu_payloads_.size())) {
        const size_t idx = static_cast<size_t>(cmd - kCmdTrayDynamicBase);
        NotifyDartEvent("selectTrayItem", active_menu_payloads_[idx]);
        *out_result = 0;
        return true;
      }
      if (cmd == kCmdTrayExit) {
        NotifyDartEvent("requestExit", "");
        *out_result = 0;
        return true;
      }
      break;
    }

    case WM_HOTKEY:
      if (static_cast<int>(wparam) == kHotkeyToggleProxyId) {
        NotifyDartEvent("toggleConnect", "");
        *out_result = 0;
        return true;
      }
      break;

    case kWmCoreLogLine: {
      std::vector<std::string> batch;
      if (log_state_) {
        std::lock_guard<std::mutex> lock(log_state_->mutex);
        batch.swap(log_state_->pending_logs);
        log_state_->post_pending.store(false);
      }
      for (const auto& line : batch) {
        NotifyDartEvent("coreLog", line);
      }
      *out_result = 0;
      return true;
    }

    case kWmCoreProcessExited: {
      DWORD exited_pid = static_cast<DWORD>(wparam);
      int exit_code = static_cast<int>(lparam);
      bool was_active_main = false;
      {
        std::lock_guard<std::mutex> lock(proc_mutex_);
        if (main_core_.pid != 0 && main_core_.pid == exited_pid) {
          if (main_core_.process_handle != nullptr) {
            CloseHandle(main_core_.process_handle);
            main_core_.process_handle = nullptr;
          }
          if (main_core_.job_handle != nullptr) {
            CloseHandle(main_core_.job_handle);
            main_core_.job_handle = nullptr;
          }
          main_core_.stdout_read = nullptr;
          main_core_.via_service = false;
          main_core_.pid = 0;
          was_active_main = true;
        }
      }
      if (was_active_main) {
        is_connected_ = false;
        visual_state_ = ProxyVisualState::kDisconnected;
        ApplyVisualStatus(true);
        if (IsSystemProxyManagedByAxiom()) {
          DisableSystemProxyNative();
        }
        NotifyDartEvent("coreExited", std::to_string(exit_code));
      }
      *out_result = 0;
      return true;
    }
  }
  return false;
}

bool DesktopBridge::EnableSystemProxyNative(const std::wstring& server,
                                            const std::wstring& bypass) {
  // Save pre-existing user proxy settings BEFORE overwriting (only when not already managed by AXIOM)
  if (!IsSystemProxyManagedByAxiom()) {
    DWORD prev_enable = 0;
    DWORD sz = sizeof(prev_enable);
    RegGetValueW(HKEY_CURRENT_USER, kInternetSettingsKey, L"ProxyEnable",
                 RRF_RT_REG_DWORD, nullptr, &prev_enable, &sz);
    bool has_prev_server = false;
    bool has_prev_override = false;
    bool has_prev_pac = false;
    std::wstring prev_server = ReadRegString(
        HKEY_CURRENT_USER, kInternetSettingsKey, L"ProxyServer", &has_prev_server);
    std::wstring prev_override = ReadRegString(
        HKEY_CURRENT_USER, kInternetSettingsKey, L"ProxyOverride", &has_prev_override);
    std::wstring prev_pac = ReadRegString(
        HKEY_CURRENT_USER, kInternetSettingsKey, L"AutoConfigURL", &has_prev_pac);

    HKEY guard_save = nullptr;
    if (RegCreateKeyExW(HKEY_CURRENT_USER, kAxiomGuardKey, 0, nullptr, 0,
                        KEY_SET_VALUE, nullptr, &guard_save,
                        nullptr) == ERROR_SUCCESS) {
      RegSetValueExW(guard_save, L"PrevProxyEnable", 0, REG_DWORD,
                     reinterpret_cast<const BYTE*>(&prev_enable),
                     sizeof(prev_enable));
      DWORD flag_srv = has_prev_server ? 1 : 0;
      DWORD flag_ovr = has_prev_override ? 1 : 0;
      DWORD flag_pac = has_prev_pac ? 1 : 0;
      RegSetValueExW(guard_save, L"HasPrevServer", 0, REG_DWORD,
                     reinterpret_cast<const BYTE*>(&flag_srv), sizeof(flag_srv));
      RegSetValueExW(guard_save, L"HasPrevOverride", 0, REG_DWORD,
                     reinterpret_cast<const BYTE*>(&flag_ovr), sizeof(flag_ovr));
      RegSetValueExW(guard_save, L"HasPrevAutoConfig", 0, REG_DWORD,
                     reinterpret_cast<const BYTE*>(&flag_pac), sizeof(flag_pac));
      if (has_prev_server) {
        RegSetValueExW(
            guard_save, L"PrevProxyServer", 0, REG_SZ,
            reinterpret_cast<const BYTE*>(prev_server.c_str()),
            static_cast<DWORD>((prev_server.size() + 1) * sizeof(wchar_t)));
      }
      if (has_prev_override) {
        RegSetValueExW(
            guard_save, L"PrevProxyOverride", 0, REG_SZ,
            reinterpret_cast<const BYTE*>(prev_override.c_str()),
            static_cast<DWORD>((prev_override.size() + 1) * sizeof(wchar_t)));
      }
      if (has_prev_pac) {
        RegSetValueExW(
            guard_save, L"PrevAutoConfigUrl", 0, REG_SZ,
            reinterpret_cast<const BYTE*>(prev_pac.c_str()),
            static_cast<DWORD>((prev_pac.size() + 1) * sizeof(wchar_t)));
      }
      RegCloseKey(guard_save);
    }
  }

  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, kInternetSettingsKey, 0, KEY_SET_VALUE,
                    &key) != ERROR_SUCCESS) {
    return false;
  }

  DWORD enable = 1;
  LSTATUS s1 = RegSetValueExW(key, L"ProxyEnable", 0, REG_DWORD,
                              reinterpret_cast<const BYTE*>(&enable),
                              sizeof(enable));
  LSTATUS s2 = RegSetValueExW(
      key, L"ProxyServer", 0, REG_SZ,
      reinterpret_cast<const BYTE*>(server.c_str()),
      static_cast<DWORD>((server.size() + 1) * sizeof(wchar_t)));
  LSTATUS s3 = RegSetValueExW(
      key, L"ProxyOverride", 0, REG_SZ,
      reinterpret_cast<const BYTE*>(bypass.c_str()),
      static_cast<DWORD>((bypass.size() + 1) * sizeof(wchar_t)));
  RegDeleteValueW(key, L"AutoConfigURL");
  RegCloseKey(key);

  HKEY guard_key = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kAxiomGuardKey, 0, nullptr, 0,
                      KEY_SET_VALUE, nullptr, &guard_key,
                      nullptr) == ERROR_SUCCESS) {
    DWORD managed = 1;
    RegSetValueExW(guard_key, L"ManagedByAxiom", 0, REG_DWORD,
                   reinterpret_cast<const BYTE*>(&managed), sizeof(managed));
    RegCloseKey(guard_key);
  }

  // Register RunOnce crash-recovery entry so even hard power-off / Task Manager kill restores internet on next login!
  HKEY run_once = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kRunOnceKey, 0, nullptr, 0,
                      KEY_SET_VALUE, nullptr, &run_once,
                      nullptr) == ERROR_SUCCESS) {
    wchar_t exe_path[MAX_PATH] = {0};
    if (GetModuleFileNameW(nullptr, exe_path, MAX_PATH) > 0) {
      std::wstring cleanup_cmd =
          std::wstring(L"\"") + exe_path + L"\" --cleanup-proxy";
      RegSetValueExW(
          run_once, kRunOnceCleanupValueName, 0, REG_SZ,
          reinterpret_cast<const BYTE*>(cleanup_cmd.c_str()),
          static_cast<DWORD>((cleanup_cmd.size() + 1) * sizeof(wchar_t)));
    }
    RegCloseKey(run_once);
  }

  RefreshWinInet();
  return s1 == ERROR_SUCCESS && s2 == ERROR_SUCCESS && s3 == ERROR_SUCCESS;
}

bool DesktopBridge::DisableSystemProxyNative() {
  if (!IsSystemProxyManagedByAxiom()) {
    return true;
  }

  DWORD prev_enable = 0;
  DWORD has_prev_srv = 0;
  DWORD has_prev_ovr = 0;
  DWORD has_prev_pac = 0;
  DWORD sz = sizeof(DWORD);
  RegGetValueW(HKEY_CURRENT_USER, kAxiomGuardKey, L"PrevProxyEnable",
               RRF_RT_REG_DWORD, nullptr, &prev_enable, &sz);
  sz = sizeof(DWORD);
  RegGetValueW(HKEY_CURRENT_USER, kAxiomGuardKey, L"HasPrevServer",
               RRF_RT_REG_DWORD, nullptr, &has_prev_srv, &sz);
  sz = sizeof(DWORD);
  RegGetValueW(HKEY_CURRENT_USER, kAxiomGuardKey, L"HasPrevOverride",
               RRF_RT_REG_DWORD, nullptr, &has_prev_ovr, &sz);
  sz = sizeof(DWORD);
  RegGetValueW(HKEY_CURRENT_USER, kAxiomGuardKey, L"HasPrevAutoConfig",
               RRF_RT_REG_DWORD, nullptr, &has_prev_pac, &sz);

  std::wstring prev_server = ReadRegString(
      HKEY_CURRENT_USER, kAxiomGuardKey, L"PrevProxyServer", nullptr);
  std::wstring prev_override = ReadRegString(
      HKEY_CURRENT_USER, kAxiomGuardKey, L"PrevProxyOverride", nullptr);
  std::wstring prev_pac = ReadRegString(
      HKEY_CURRENT_USER, kAxiomGuardKey, L"PrevAutoConfigUrl", nullptr);

  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, kInternetSettingsKey, 0, KEY_SET_VALUE,
                    &key) != ERROR_SUCCESS) {
    return false;
  }
  LSTATUS s1 = RegSetValueExW(key, L"ProxyEnable", 0, REG_DWORD,
                              reinterpret_cast<const BYTE*>(&prev_enable),
                              sizeof(prev_enable));
  if (has_prev_srv == 1) {
    RegSetValueExW(
        key, L"ProxyServer", 0, REG_SZ,
        reinterpret_cast<const BYTE*>(prev_server.c_str()),
        static_cast<DWORD>((prev_server.size() + 1) * sizeof(wchar_t)));
  } else {
    RegDeleteValueW(key, L"ProxyServer");
  }
  if (has_prev_ovr == 1) {
    RegSetValueExW(
        key, L"ProxyOverride", 0, REG_SZ,
        reinterpret_cast<const BYTE*>(prev_override.c_str()),
        static_cast<DWORD>((prev_override.size() + 1) * sizeof(wchar_t)));
  } else {
    RegDeleteValueW(key, L"ProxyOverride");
  }
  if (has_prev_pac == 1) {
    RegSetValueExW(
        key, L"AutoConfigURL", 0, REG_SZ,
        reinterpret_cast<const BYTE*>(prev_pac.c_str()),
        static_cast<DWORD>((prev_pac.size() + 1) * sizeof(wchar_t)));
  } else {
    RegDeleteValueW(key, L"AutoConfigURL");
  }
  RegCloseKey(key);

  HKEY guard_key = nullptr;
  if (RegCreateKeyExW(HKEY_CURRENT_USER, kAxiomGuardKey, 0, nullptr, 0,
                      KEY_SET_VALUE, nullptr, &guard_key,
                      nullptr) == ERROR_SUCCESS) {
    DWORD managed = 0;
    RegSetValueExW(guard_key, L"ManagedByAxiom", 0, REG_DWORD,
                   reinterpret_cast<const BYTE*>(&managed), sizeof(managed));
    RegCloseKey(guard_key);
  }

  HKEY run_once = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, kRunOnceKey, 0, KEY_SET_VALUE,
                    &run_once) == ERROR_SUCCESS) {
    RegDeleteValueW(run_once, kRunOnceCleanupValueName);
    RegCloseKey(run_once);
  }

  RefreshWinInet();
  return s1 == ERROR_SUCCESS;
}

bool DesktopBridge::IsSystemProxyManagedByAxiom() {
  DWORD managed = 0;
  DWORD sz = sizeof(managed);
  if (RegGetValueW(HKEY_CURRENT_USER, kAxiomGuardKey, L"ManagedByAxiom",
                   RRF_RT_REG_DWORD, nullptr, &managed, &sz) == ERROR_SUCCESS) {
    return managed == 1;
  }
  return false;
}

bool DesktopBridge::IsRunningAsAdminNative() {
  HANDLE token = nullptr;
  if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) {
    return false;
  }
  TOKEN_ELEVATION elevation{};
  DWORD size = sizeof(TOKEN_ELEVATION);
  BOOL ok = GetTokenInformation(token, TokenElevation, &elevation,
                                sizeof(elevation), &size);
  CloseHandle(token);
  return ok && elevation.TokenIsElevated != 0;
}

bool DesktopBridge::RelaunchAsAdminNative(const std::wstring& extra_args) {
  wchar_t exe_path[MAX_PATH] = {0};
  if (GetModuleFileNameW(nullptr, exe_path, MAX_PATH) == 0) {
    return false;
  }

  ReleaseSingleInstanceMutex();

  SHELLEXECUTEINFOW sei{};
  sei.cbSize = sizeof(sei);
  sei.lpVerb = L"runas";
  sei.lpFile = exe_path;
  sei.lpParameters = extra_args.c_str();
  sei.nShow = SW_SHOWNORMAL;

  if (!ShellExecuteExW(&sei)) {
    HANDLE restored =
        ::CreateMutexW(nullptr, TRUE, kSingleInstanceMutexName);
    if (restored != nullptr) {
      SetSingleInstanceMutex(restored);
    }
    return false;
  }

  close_to_tray_ = false;
  ShutdownCleanup();
  return true;
}

void DesktopBridge::RegisterUrlProtocolsNative() {
  wchar_t exe_path[MAX_PATH] = {0};
  if (GetModuleFileNameW(nullptr, exe_path, MAX_PATH) == 0) return;

  const std::wstring cmd =
      std::wstring(L"\"") + exe_path + L"\" \"%1\"";
  const wchar_t* schemes[] = {L"clash", L"clashmeta", L"sing-box", L"axiom"};
  const wchar_t proto_desc[] = L"URL:AXIOM Protocol";
  const wchar_t empty_val[] = L"";

  for (const wchar_t* scheme : schemes) {
    std::wstring base_key = std::wstring(L"Software\\Classes\\") + scheme;
    HKEY hk = nullptr;
    if (RegCreateKeyExW(HKEY_CURRENT_USER, base_key.c_str(), 0, nullptr, 0,
                        KEY_SET_VALUE, nullptr, &hk, nullptr) == ERROR_SUCCESS) {
      RegSetValueExW(hk, nullptr, 0, REG_SZ,
                     reinterpret_cast<const BYTE*>(proto_desc),
                     static_cast<DWORD>(sizeof(proto_desc)));
      RegSetValueExW(hk, L"URL Protocol", 0, REG_SZ,
                     reinterpret_cast<const BYTE*>(empty_val),
                     static_cast<DWORD>(sizeof(empty_val)));
      RegCloseKey(hk);
    }

    std::wstring cmd_key = base_key + L"\\shell\\open\\command";
    HKEY hk_cmd = nullptr;
    if (RegCreateKeyExW(HKEY_CURRENT_USER, cmd_key.c_str(), 0, nullptr, 0,
                        KEY_SET_VALUE, nullptr, &hk_cmd,
                        nullptr) == ERROR_SUCCESS) {
      RegSetValueExW(
          hk_cmd, nullptr, 0, REG_SZ,
          reinterpret_cast<const BYTE*>(cmd.c_str()),
          static_cast<DWORD>((cmd.size() + 1) * sizeof(wchar_t)));
      RegCloseKey(hk_cmd);
    }
  }
}

bool DesktopBridge::ExportBackupFileNative(const std::wstring& suggested_name,
                                           const std::string& utf8_content) {
  wchar_t file_buf[MAX_PATH] = {0};
  wcsncpy_s(file_buf, suggested_name.c_str(), _TRUNCATE);

  OPENFILENAMEW ofn{};
  ofn.lStructSize = sizeof(ofn);
  ofn.hwndOwner = hwnd_;
  ofn.lpstrTitle = L"Export AXIOM Backup";
  ofn.lpstrFilter = L"JSON Backup (*.json)\0*.json\0\0";
  ofn.lpstrFile = file_buf;
  ofn.nMaxFile = MAX_PATH;
  ofn.lpstrDefExt = L"json";
  ofn.Flags = OFN_OVERWRITEPROMPT | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;

  if (!GetSaveFileNameW(&ofn)) {
    return false;
  }

  HANDLE h = CreateFileW(file_buf, GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                         FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) {
    return false;
  }
  DWORD written = 0;
  const DWORD total = static_cast<DWORD>(utf8_content.size());
  BOOL ok = total == 0
                ? TRUE
                : WriteFile(h, utf8_content.data(), total, &written, nullptr);
  CloseHandle(h);
  return ok != FALSE && written == total;
}

bool DesktopBridge::ImportBackupFileNative(std::string* out_utf8_content) {
  if (out_utf8_content == nullptr) return false;
  wchar_t file_buf[MAX_PATH] = {0};

  OPENFILENAMEW ofn{};
  ofn.lStructSize = sizeof(ofn);
  ofn.hwndOwner = hwnd_;
  ofn.lpstrTitle = L"Import AXIOM Backup";
  ofn.lpstrFilter =
      L"JSON Backup (*.json)\0*.json\0All Files (*.*)\0*.*\0\0";
  ofn.lpstrFile = file_buf;
  ofn.nMaxFile = MAX_PATH;
  ofn.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;

  if (!GetOpenFileNameW(&ofn)) {
    return false;
  }

  HANDLE h = CreateFileW(file_buf, GENERIC_READ, FILE_SHARE_READ, nullptr,
                         OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) {
    return false;
  }
  LARGE_INTEGER size{};
  if (!GetFileSizeEx(h, &size) || size.QuadPart < 0 ||
      size.QuadPart > 64LL * 1024 * 1024) {
    CloseHandle(h);
    return false;
  }

  std::string buf(static_cast<size_t>(size.QuadPart), '\0');
  DWORD bytes_read = 0;
  BOOL ok = buf.empty() ? TRUE
                        : ReadFile(h, &buf[0], static_cast<DWORD>(buf.size()),
                                   &bytes_read, nullptr);
  CloseHandle(h);
  if (!ok || bytes_read != buf.size()) {
    return false;
  }
  if (buf.size() >= 3 && static_cast<unsigned char>(buf[0]) == 0xEF &&
      static_cast<unsigned char>(buf[1]) == 0xBB &&
      static_cast<unsigned char>(buf[2]) == 0xBF) {
    buf.erase(0, 3);
  }
  *out_utf8_content = std::move(buf);
  return true;
}

bool DesktopBridge::PickProfileFileNative(std::string* out_name,
                                          std::string* out_utf8_content) {
  if (out_name == nullptr || out_utf8_content == nullptr) return false;
  wchar_t file_buf[MAX_PATH * 2] = {0};

  OPENFILENAMEW ofn{};
  ofn.lStructSize = sizeof(ofn);
  ofn.hwndOwner = hwnd_;
  ofn.lpstrTitle = L"Select Profile File";
  ofn.lpstrFilter =
      L"Profile Files (*.yaml;*.yml;*.json;*.txt;*.conf)\0"
      L"*.yaml;*.yml;*.json;*.txt;*.conf\0"
      L"YAML Profiles (*.yaml;*.yml)\0*.yaml;*.yml\0"
      L"All Files (*.*)\0*.*\0\0";
  ofn.lpstrFile = file_buf;
  ofn.nMaxFile = static_cast<DWORD>(MAX_PATH * 2);
  ofn.Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;

  if (!GetOpenFileNameW(&ofn)) {
    return false;
  }

  HANDLE h = CreateFileW(file_buf, GENERIC_READ, FILE_SHARE_READ, nullptr,
                         OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) {
    return false;
  }
  LARGE_INTEGER size{};
  if (!GetFileSizeEx(h, &size) || size.QuadPart < 0 ||
      size.QuadPart > 25LL * 1024 * 1024) {
    CloseHandle(h);
    return false;
  }

  std::string buf(static_cast<size_t>(size.QuadPart), '\0');
  DWORD bytes_read = 0;
  BOOL ok = buf.empty() ? TRUE
                        : ReadFile(h, &buf[0], static_cast<DWORD>(buf.size()),
                                   &bytes_read, nullptr);
  CloseHandle(h);
  if (!ok || bytes_read != buf.size()) {
    return false;
  }
  if (buf.size() >= 3 && static_cast<unsigned char>(buf[0]) == 0xEF &&
      static_cast<unsigned char>(buf[1]) == 0xBB &&
      static_cast<unsigned char>(buf[2]) == 0xBF) {
    buf.erase(0, 3);
  }

  std::wstring full_path(file_buf);
  const size_t slash = full_path.find_last_of(L"\\/");
  const std::wstring base_name =
      slash == std::wstring::npos ? full_path : full_path.substr(slash + 1);
  *out_name = Utf8FromWide(base_name);
  *out_utf8_content = std::move(buf);
  return true;
}

void DesktopBridge::ApplyWindowBackdropNative(HWND hwnd,
                                              bool acrylic_enabled,
                                              int dark_mode_override) {
  if (hwnd == nullptr) return;

  BOOL use_dark = FALSE;
  if (dark_mode_override == 1) {
    use_dark = TRUE;
  } else if (dark_mode_override == 0) {
    use_dark = FALSE;
  } else {
    DWORD light_mode = 1;
    DWORD sz = sizeof(light_mode);
    if (RegGetValueW(HKEY_CURRENT_USER, kPersonalizeRegKey,
                     kAppsUseLightThemeValue, RRF_RT_REG_DWORD, nullptr,
                     &light_mode, &sz) == ERROR_SUCCESS) {
      use_dark = (light_mode == 0) ? TRUE : FALSE;
    }
  }
  DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &use_dark,
                        sizeof(use_dark));

  MARGINS margins = {0, 0, 0, 0};
  DwmExtendFrameIntoClientArea(hwnd, &margins);

  int backdrop_type = acrylic_enabled ? 2 : 1;
  DwmSetWindowAttribute(hwnd, DWMWA_SYSTEMBACKDROP_TYPE, &backdrop_type,
                        sizeof(backdrop_type));
}

bool DesktopBridge::IsAutoStartEnabledNative() {
  wchar_t buf[MAX_PATH * 2] = {0};
  DWORD sz = sizeof(buf);
  return RegGetValueW(HKEY_CURRENT_USER, kAutoRunKey, kAutoRunValueName,
                      RRF_RT_REG_SZ, nullptr, buf, &sz) == ERROR_SUCCESS &&
         buf[0] != L'\0';
}

bool DesktopBridge::SetAutoStartEnabledNative(bool enabled) {
  HKEY key = nullptr;
  if (RegOpenKeyExW(HKEY_CURRENT_USER, kAutoRunKey, 0, KEY_SET_VALUE, &key) !=
      ERROR_SUCCESS) {
    return false;
  }
  bool ok = false;
  if (enabled) {
    wchar_t exe_path[MAX_PATH] = {0};
    GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
    std::wstring quoted = std::wstring(L"\"") + exe_path + L"\"";
    ok = RegSetValueExW(
             key, kAutoRunValueName, 0, REG_SZ,
             reinterpret_cast<const BYTE*>(quoted.c_str()),
             static_cast<DWORD>((quoted.size() + 1) * sizeof(wchar_t))) ==
         ERROR_SUCCESS;
  } else {
    LSTATUS st = RegDeleteValueW(key, kAutoRunValueName);
    ok = (st == ERROR_SUCCESS || st == ERROR_FILE_NOT_FOUND);
  }
  RegCloseKey(key);
  return ok;
}

bool DesktopBridge::StartHiddenProcess(const std::wstring& exe_path,
                                       const std::wstring& args,
                                       const std::wstring& work_dir,
                                       const std::wstring& config_path,
                                       bool use_tun_service,
                                       bool is_ephemeral,
                                       std::string* out_error) {
  StopHiddenProcess(is_ephemeral);

  // Delegate to UAC-free AXIOMTunService over local named pipe when requested & active
  if (!is_ephemeral && use_tun_service && !config_path.empty() &&
      AxiomTunService::IsServiceRunning()) {
    HANDLE svc_pipe = nullptr;
    DWORD svc_pid = 0;
    if (AxiomTunService::StartCoreViaService(config_path, work_dir, &svc_pipe,
                                             &svc_pid, out_error)) {
      {
        std::lock_guard<std::mutex> lock(proc_mutex_);
        main_core_.process_handle = nullptr;
        main_core_.job_handle = nullptr;
        main_core_.stdout_read = svc_pipe;
        main_core_.pid = svc_pid != 0 ? svc_pid : 1;
        main_core_.via_service = true;
      }
      auto* reader_ctx = new PipeReaderContext{
          log_state_, svc_pipe, hwnd_, true, true,
          svc_pid != 0 ? svc_pid : 1};
      HANDLE reader_thread = CreateThread(nullptr, 0, PipeReaderThreadProc,
                                          reader_ctx, 0, nullptr);
      if (reader_thread != nullptr) {
        CloseHandle(reader_thread);
      } else {
        CloseHandle(svc_pipe);
        delete reader_ctx;
      }
      return true;
    }
    // Fall back to direct spawn if running as Administrator; otherwise report service error
    if (!IsRunningAsAdminNative()) {
      return false;
    }
  }

  SECURITY_ATTRIBUTES sa{};
  sa.nLength = sizeof(sa);
  sa.bInheritHandle = TRUE;

  HANDLE read_pipe = nullptr;
  HANDLE write_pipe = nullptr;
  if (!CreatePipe(&read_pipe, &write_pipe, &sa, 0)) {
    if (out_error) *out_error = "CreatePipe failed";
    return false;
  }
  SetHandleInformation(read_pipe, HANDLE_FLAG_INHERIT, 0);

  HANDLE job = CreateJobObjectW(nullptr, nullptr);
  if (job != nullptr) {
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION jeli{};
    jeli.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    SetInformationJobObject(job, JobObjectExtendedLimitInformation, &jeli,
                            sizeof(jeli));
  }

  std::wstring cmd_line = L"\"" + exe_path + L"\" " + args;
  std::vector<wchar_t> mutable_cmd(cmd_line.begin(), cmd_line.end());
  mutable_cmd.push_back(L'\0');

  STARTUPINFOW si{};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
  si.wShowWindow = SW_HIDE;
  si.hStdOutput = write_pipe;
  si.hStdError = write_pipe;
  si.hStdInput = GetStdHandle(STD_INPUT_HANDLE);

  PROCESS_INFORMATION pi{};
  BOOL created = CreateProcessW(
      exe_path.c_str(), mutable_cmd.data(), nullptr, nullptr, TRUE,
      CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP | CREATE_UNICODE_ENVIRONMENT,
      nullptr, work_dir.empty() ? nullptr : work_dir.c_str(), &si, &pi);

  CloseHandle(write_pipe);

  if (!created) {
    DWORD err_code = GetLastError();
    CloseHandle(read_pipe);
    if (job != nullptr) CloseHandle(job);
    if (out_error) {
      *out_error = "CreateProcessW failed with code " + std::to_string(err_code);
    }
    return false;
  }

  if (job != nullptr) {
    AssignProcessToJobObject(job, pi.hProcess);
  }
  CloseHandle(pi.hThread);

  DWORD spawned_pid = pi.dwProcessId;
  HANDLE proc_handle_for_wait = nullptr;
  if (!is_ephemeral) {
    DuplicateHandle(GetCurrentProcess(), pi.hProcess, GetCurrentProcess(),
                    &proc_handle_for_wait, 0, FALSE, DUPLICATE_SAME_ACCESS);
  }

  {
    std::lock_guard<std::mutex> lock(proc_mutex_);
    ManagedProcess& slot = is_ephemeral ? ephemeral_core_ : main_core_;
    slot.process_handle = pi.hProcess;
    slot.job_handle = job;
    slot.stdout_read = read_pipe;
    slot.pid = spawned_pid;
  }

  auto* reader_ctx = new PipeReaderContext{
      log_state_, read_pipe, hwnd_, !is_ephemeral, false, 0};
  HANDLE reader_thread =
      CreateThread(nullptr, 0, PipeReaderThreadProc, reader_ctx, 0, nullptr);
  if (reader_thread != nullptr) {
    CloseHandle(reader_thread);
  } else {
    CloseHandle(read_pipe);
    delete reader_ctx;
  }

  if (!is_ephemeral && proc_handle_for_wait != nullptr) {
    auto* wait_ctx =
        new ProcessWaitContext{proc_handle_for_wait, spawned_pid, hwnd_};
    HANDLE wait_thread =
        CreateThread(nullptr, 0, ProcessWaitThreadProc, wait_ctx, 0, nullptr);
    if (wait_thread != nullptr) {
      CloseHandle(wait_thread);
    } else {
      CloseHandle(proc_handle_for_wait);
      delete wait_ctx;
    }
  }

  return true;
}

void DesktopBridge::StopHiddenProcess(bool is_ephemeral) {
  ManagedProcess local{};
  {
    std::lock_guard<std::mutex> lock(proc_mutex_);
    ManagedProcess& slot = is_ephemeral ? ephemeral_core_ : main_core_;
    local = slot;
    slot = ManagedProcess{};
  }

  if (local.via_service) {
    AxiomTunService::StopCoreViaService();
    return;
  }

  if (local.process_handle != nullptr) {
    const DWORD grace_ms = is_ephemeral ? 500 : 1800;
    if (!TryGracefulTerminateChild(local.pid, local.process_handle, grace_ms)) {
      TerminateProcess(local.process_handle, 0);
      WaitForSingleObject(local.process_handle, 300);
    }
    CloseHandle(local.process_handle);
  }
  if (local.job_handle != nullptr) {
    CloseHandle(local.job_handle);
  }
}

std::vector<uint8_t> DesktopBridge::ExtractProcessIconPngNative(
    const std::wstring& raw_path) {
  if (raw_path.empty()) return {};
  const std::wstring resolved = ResolveExecutablePathIfBare(raw_path);
  const DWORD attrs = GetFileAttributesW(resolved.c_str());
  const bool exists = (attrs != INVALID_FILE_ATTRIBUTES &&
                       (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0);

  SHFILEINFOW sfi{};
  UINT flags = SHGFI_ICON | SHGFI_LARGEICON;
  if (!exists) {
    flags |= SHGFI_USEFILEATTRIBUTES;
  }
  const DWORD_PTR sh_res = SHGetFileInfoW(
      resolved.c_str(), FILE_ATTRIBUTE_NORMAL, &sfi, sizeof(sfi), flags);
  if (sh_res == 0 || sfi.hIcon == nullptr) {
    return {};
  }

  constexpr int kSize = 32;
  BITMAPINFO bmi{};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = kSize;
  bmi.bmiHeader.biHeight = -kSize;  // Top-down scanlines
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;

  HDC screen_dc = GetDC(nullptr);
  HDC mem_dc = CreateCompatibleDC(screen_dc);
  void* dib_bits = nullptr;
  HBITMAP dib =
      CreateDIBSection(mem_dc, &bmi, DIB_RGB_COLORS, &dib_bits, nullptr, 0);
  if (screen_dc != nullptr) {
    ReleaseDC(nullptr, screen_dc);
  }

  if (mem_dc == nullptr || dib == nullptr || dib_bits == nullptr) {
    if (dib != nullptr) DeleteObject(dib);
    if (mem_dc != nullptr) DeleteDC(mem_dc);
    DestroyIcon(sfi.hIcon);
    return {};
  }

  ZeroMemory(dib_bits, static_cast<size_t>(kSize * kSize * 4));
  HGDIOBJ old_bmp = SelectObject(mem_dc, dib);
  DrawIconEx(mem_dc, 0, 0, sfi.hIcon, kSize, kSize, 0, nullptr, DI_NORMAL);

  const auto* bgra = static_cast<const uint8_t*>(dib_bits);
  bool has_alpha = false;
  for (int i = 0; i < kSize * kSize; ++i) {
    if (bgra[i * 4 + 3] != 0) {
      has_alpha = true;
      break;
    }
  }

  // Fallback mask extraction for legacy 24-bit/paletted Win32 icons without alpha
  std::vector<uint8_t> mask_opaque(static_cast<size_t>(kSize * kSize), 255);
  if (!has_alpha) {
    ICONINFO ii{};
    if (GetIconInfo(sfi.hIcon, &ii)) {
      if (ii.hbmMask != nullptr) {
        HDC mask_dc = CreateCompatibleDC(mem_dc);
        HBITMAP mask_dib = nullptr;
        void* mask_bits = nullptr;
        if (mask_dc != nullptr) {
          mask_dib = CreateDIBSection(mask_dc, &bmi, DIB_RGB_COLORS, &mask_bits,
                                      nullptr, 0);
          if (mask_dib != nullptr && mask_bits != nullptr) {
            HGDIOBJ old_m = SelectObject(mask_dc, mask_dib);
            DrawIconEx(mask_dc, 0, 0, sfi.hIcon, kSize, kSize, 0, nullptr,
                       DI_MASK);
            const auto* m_px = static_cast<const uint8_t*>(mask_bits);
            for (int i = 0; i < kSize * kSize; ++i) {
              // In DI_MASK, white (255) = transparent background, black (0) = opaque
              mask_opaque[static_cast<size_t>(i)] =
                  (m_px[i * 4] > 128 && m_px[i * 4 + 1] > 128 &&
                   m_px[i * 4 + 2] > 128)
                      ? 0
                      : 255;
            }
            SelectObject(mask_dc, old_m);
          }
          if (mask_dib != nullptr) DeleteObject(mask_dib);
          DeleteDC(mask_dc);
        }
        DeleteObject(ii.hbmMask);
      }
      if (ii.hbmColor != nullptr) {
        DeleteObject(ii.hbmColor);
      }
    }
  }

  std::vector<uint8_t> rgba(static_cast<size_t>(kSize * kSize * 4), 0);
  for (int i = 0; i < kSize * kSize; ++i) {
    const uint8_t b = bgra[i * 4 + 0];
    const uint8_t g = bgra[i * 4 + 1];
    const uint8_t r = bgra[i * 4 + 2];
    const uint8_t a = has_alpha ? bgra[i * 4 + 3]
                                : mask_opaque[static_cast<size_t>(i)];
    if (a == 0) continue;
    if (has_alpha && a < 255) {
      // Un-premultiply Win32 ARGB pixels to straight RGBA for PNG
      const int ur = (static_cast<int>(r) * 255 + (a / 2)) / a;
      const int ug = (static_cast<int>(g) * 255 + (a / 2)) / a;
      const int ub = (static_cast<int>(b) * 255 + (a / 2)) / a;
      rgba[i * 4 + 0] = static_cast<uint8_t>(ur > 255 ? 255 : ur);
      rgba[i * 4 + 1] = static_cast<uint8_t>(ug > 255 ? 255 : ug);
      rgba[i * 4 + 2] = static_cast<uint8_t>(ub > 255 ? 255 : ub);
    } else {
      rgba[i * 4 + 0] = r;
      rgba[i * 4 + 1] = g;
      rgba[i * 4 + 2] = b;
    }
    rgba[i * 4 + 3] = a;
  }

  SelectObject(mem_dc, old_bmp);
  DeleteObject(dib);
  DeleteDC(mem_dc);
  DestroyIcon(sfi.hIcon);

  return EncodeRgba32Png(rgba.data(), kSize, kSize);
}
