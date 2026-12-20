#include <algorithm>
#include <cctype>
#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "desktop_bridge.h"
#include "flutter_window.h"
#include "tun_service.h"
#include "utils.h"

namespace {

bool IsSupportedDeepLinkArg(const std::string& arg) {
  std::string lower = arg;
  std::transform(lower.begin(), lower.end(), lower.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return lower.rfind("clash://", 0) == 0 ||
         lower.rfind("clashmeta://", 0) == 0 ||
         lower.rfind("sing-box://", 0) == 0 ||
         lower.rfind("axiom://", 0) == 0;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  std::vector<std::string> command_line_arguments = GetCommandLineArguments();
  bool is_elevated_relaunch = false;
  bool auto_connect_requested = false;
  std::string initial_deep_link;
  for (const auto& arg : command_line_arguments) {
    if (arg == "--tun-service") {
      return AxiomTunService::RunServiceMain();
    }
    if (arg == "--install-service") {
      return AxiomTunService::InstallAndStartService() ? EXIT_SUCCESS
                                                       : EXIT_FAILURE;
    }
    if (arg == "--uninstall-service") {
      return AxiomTunService::UninstallService() ? EXIT_SUCCESS : EXIT_FAILURE;
    }
    if (arg == "--cleanup-proxy") {
      DesktopBridge::CleanupResidualSystemProxyOnStartup();
      return EXIT_SUCCESS;
    }
    if (arg == "--elevated-relaunch") is_elevated_relaunch = true;
    if (arg == "--auto-connect") auto_connect_requested = true;
    if (initial_deep_link.empty() && IsSupportedDeepLinkArg(arg)) {
      initial_deep_link = arg;
    }
  }

  // Single-instance guard (with retry window during UAC elevation handoff)
  HANDLE mutex = nullptr;
  const int max_attempts = is_elevated_relaunch ? 25 : 1;
  for (int i = 0; i < max_attempts; ++i) {
    mutex = ::CreateMutexW(nullptr, TRUE,
                           L"Local\\AXIOM_Desktop_SingleInstance_Mutex");
    if (mutex != nullptr && ::GetLastError() != ERROR_ALREADY_EXISTS) {
      break;
    }
    if (mutex != nullptr) {
      ::CloseHandle(mutex);
      mutex = nullptr;
    }
    if (is_elevated_relaunch) {
      ::Sleep(120);
    }
  }

  if (mutex == nullptr) {
    HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"AXIOM");
    if (existing != nullptr) {
      if (!initial_deep_link.empty()) {
        COPYDATASTRUCT cds{};
        cds.dwData = DesktopBridge::kCopyDataDeepLinkId;
        cds.cbData = static_cast<DWORD>(initial_deep_link.size());
        cds.lpData = const_cast<char*>(initial_deep_link.data());
        DWORD_PTR send_res = 0;
        ::SendMessageTimeoutW(existing, WM_COPYDATA, 0,
                              reinterpret_cast<LPARAM>(&cds),
                              SMTO_ABORTIFHUNG, 1500, &send_res);
      }
      ::PostMessageW(existing, DesktopBridge::kWmWakeExistingWindow, 0, 0);
    }
    return EXIT_SUCCESS;
  }

  DesktopBridge::SetSingleInstanceMutex(mutex);
  DesktopBridge::CleanupResidualSystemProxyOnStartup();

  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, auto_connect_requested, initial_deep_link);
  Win32Window::Point origin(80, 60);
  Win32Window::Size size(1180, 760);
  if (!window.Create(L"AXIOM", origin, size)) {
    DesktopBridge::ReleaseSingleInstanceMutex();
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  DesktopBridge::ReleaseSingleInstanceMutex();
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
