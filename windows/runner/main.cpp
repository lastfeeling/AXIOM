#include <windows.h>
#include <objbase.h>

#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include "axiom_win_native.h"
#include "desktop_bridge.h"
#include "flutter_window.h"
#include "utils.h"

namespace {

bool IsSupportedDeepLinkArg(const std::string& arg) {
  std::string lower = arg;
  std::transform(lower.begin(), lower.end(), lower.begin(),
                 [](unsigned char c) {
                   return static_cast<char>(std::tolower(c));
                 });
  return lower.rfind("clash://", 0) == 0 ||
         lower.rfind("clashmeta://", 0) == 0 ||
         lower.rfind("sing-box://", 0) == 0 ||
         lower.rfind("axiom://", 0) == 0;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t* command_line, _In_ int show_command) {
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  std::vector<std::string> command_line_arguments = GetCommandLineArguments();
  bool is_elevated_relaunch = false;
  bool auto_connect_requested = false;
  std::string initial_deep_link;

  for (size_t i = 0; i < command_line_arguments.size(); ++i) {
    const std::string& arg = command_line_arguments[i];
    if (arg == "--tun-service") {
      return axiom_win_tun_run_service_main();
    }
    if (arg == "--install-service") {
      return axiom_win_tun_install_service() ? EXIT_SUCCESS : EXIT_FAILURE;
    }
    if (arg == "--uninstall-service") {
      return axiom_win_tun_uninstall_service() ? EXIT_SUCCESS : EXIT_FAILURE;
    }
    if (arg == "--cleanup-proxy") {
      axiom_win_proxy_cleanup_startup();
      return EXIT_SUCCESS;
    }
    if (arg == "--watch-proxy") {
      uint32_t parent_pid = 0;
      if (i + 1 < command_line_arguments.size()) {
        parent_pid = static_cast<uint32_t>(
            std::strtoul(command_line_arguments[i + 1].c_str(), nullptr, 10));
      }
      return axiom_win_proxy_run_watchdog(parent_pid);
    }
    if (arg == "--elevated-relaunch") is_elevated_relaunch = true;
    if (arg == "--auto-connect") auto_connect_requested = true;
    if (initial_deep_link.empty() && IsSupportedDeepLinkArg(arg)) {
      initial_deep_link = arg;
    }
  }

  if (!axiom_win_acquire_single_instance(is_elevated_relaunch,
                                         initial_deep_link.c_str())) {
    return EXIT_SUCCESS;
  }

  axiom_win_proxy_cleanup_startup();

  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, auto_connect_requested, initial_deep_link);
  Win32Window::Point origin(80, 60);
  Win32Window::Size size(1180, 760);
  if (!window.Create(L"AXIOM", origin, size)) {
    axiom_win_release_single_instance();
    ::CoUninitialize();
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  axiom_win_release_single_instance();
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
