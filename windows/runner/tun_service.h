#ifndef RUNNER_TUN_SERVICE_H_
#define RUNNER_TUN_SERVICE_H_

#include <windows.h>

#include <string>
#include <vector>

struct UwpAppEntry {
  std::string sid;
  std::string display_name;
  std::string package_family;
  bool exempt = false;
};

class AxiomTunService {
 public:
  static constexpr const wchar_t kServiceName[] = L"AXIOMTunService";
  static constexpr const wchar_t kPipeName[] =
      L"\\\\.\\pipe\\AXIOM_TunService_v1";

  // Entry point when `AXIOM.exe` is started by Windows SCM with `--tun-service`.
  static int RunServiceMain();

  // Admin CLI actions (`--install-service` / `--uninstall-service`).
  static bool InstallAndStartService();
  static bool UninstallService();

  // Non-admin status query via SCM (`GENERIC_READ`).
  static void QueryStatus(bool* out_installed, bool* out_running);
  static bool IsServiceRunning();

  // Installs or uninstalls `AXIOMTunService`, elevating via `ShellExecuteExW(L"runas")`
  // once when the current UI process is not running as Administrator.
  static bool SetServiceEnabledInteractive(bool enable);

  // Connects to `AXIOMTunService` over named pipe, validates & launches `<service_dir>\sing-box.exe`,
  // and returns an open readable pipe `HANDLE` that streams core stdout/stderr lines until core exit.
  static bool StartCoreViaService(const std::wstring& config_path,
                                  const std::wstring& work_dir,
                                  HANDLE* out_stream_pipe,
                                  DWORD* out_pid,
                                  std::string* out_error);

  // Signals `AXIOMTunService` to gracefully stop the active `sing-box.exe` instance.
  static bool StopCoreViaService();

  // UWP AppContainer Loopback Exemption (`CheckNetIsolation.exe`).
  static std::vector<UwpAppEntry> ListUwpLoopbackApps();
  static bool SetUwpLoopbackExempt(const std::wstring& sid, bool exempt);
};

#endif  // RUNNER_TUN_SERVICE_H_
