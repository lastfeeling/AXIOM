#ifndef RUNNER_DESKTOP_BRIDGE_H_
#define RUNNER_DESKTOP_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

class DesktopBridge {
 public:
  static constexpr UINT kWmTrayCallback = WM_APP + 101;
  static constexpr UINT kWmWakeExistingWindow = WM_APP + 102;
  static constexpr UINT kWmCoreProcessExited = WM_APP + 103;
  static constexpr UINT kWmCoreLogLine = WM_APP + 104;
  static constexpr UINT kWmAsyncDestroyWindow = WM_APP + 105;
  static constexpr ULONG_PTR kCopyDataDeepLinkId = 0x4158494D;
  static constexpr int kHotkeyToggleProxyId = 9001;

  struct SharedLogQueue {
    std::mutex mutex;
    std::vector<std::string> pending_logs;
    std::atomic<bool> post_pending{false};
    std::atomic<bool> alive{true};
  };

  DesktopBridge(HWND hwnd,
                flutter::BinaryMessenger* messenger,
                bool auto_connect_requested,
                const std::string& initial_deep_link);
  ~DesktopBridge();

  void ShutdownCleanup();
  bool close_to_tray() const { return close_to_tray_; }

  bool HandleWindowMessage(HWND hwnd,
                           UINT message,
                           WPARAM wparam,
                           LPARAM lparam,
                           LRESULT* out_result);

  static void CleanupResidualSystemProxyOnStartup();
  static void ReleaseSingleInstanceMutex();
  static void SetSingleInstanceMutex(HANDLE mutex_handle);

 private:
  struct ManagedProcess {
    HANDLE process_handle = nullptr;
    HANDLE job_handle = nullptr;
    HANDLE stdout_read = nullptr;
    DWORD pid = 0;
    bool via_service = false;
  };

  struct TrayMenuItemSpec {
    std::wstring label;
    std::string payload;
    bool checked = false;
    bool is_separator = false;
  };

  struct TrayMenuGroupSpec {
    std::wstring title;
    std::vector<TrayMenuItemSpec> items;
  };

  enum class ProxyVisualState {
    kDisconnected = 0,
    kConnecting = 1,
    kConnected = 2,
  };

  void RegisterMethodChannel();
  void LoadStatusIcons();
  void DestroyStatusIcons();
  HICON CurrentTrayIcon() const;
  void ApplyVisualStatus(bool force = false);
  void SetupTrayIcon();
  void RemoveTrayIcon();
  void UpdateTrayTooltip(const std::wstring& tooltip);
  void ShowTrayContextMenu();
  void RestoreMainWindow();
  void NotifyDartEvent(const std::string& action, const std::string& payload);

  // System Proxy (WinINet + Registry + Crash/Shutdown Guard)
  static bool EnableSystemProxyNative(const std::wstring& server,
                                      const std::wstring& bypass);
  static bool DisableSystemProxyNative();
  static bool IsSystemProxyManagedByAxiom();

  // UAC & Boot Auto-Start
  static bool IsRunningAsAdminNative();
  bool RelaunchAsAdminNative(const std::wstring& extra_args);
  static bool IsAutoStartEnabledNative();
  static bool SetAutoStartEnabledNative(bool enabled);
  static void ApplyWindowBackdropNative(HWND hwnd,
                                        bool acrylic_enabled,
                                        int dark_mode_override);
  static void RegisterUrlProtocolsNative();
  bool ExportBackupFileNative(const std::wstring& suggested_name,
                              const std::string& utf8_content);
  bool ImportBackupFileNative(std::string* out_utf8_content);
  bool PickProfileFileNative(std::string* out_name,
                             std::string* out_utf8_content);
  static std::vector<uint8_t> ExtractProcessIconPngNative(
      const std::wstring& raw_path);

  // Hidden Console Process Spawner (CREATE_NO_WINDOW + JobObject KILL_ON_JOB_CLOSE
  // or UAC-free AXIOMTunService named pipe when use_tun_service is true)
  bool StartHiddenProcess(const std::wstring& exe_path,
                          const std::wstring& args,
                          const std::wstring& work_dir,
                          const std::wstring& config_path,
                          bool use_tun_service,
                          bool is_ephemeral,
                          std::string* out_error);
  void StopHiddenProcess(bool is_ephemeral);

  HWND hwnd_;
  flutter::BinaryMessenger* messenger_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  UINT wm_taskbar_created_ = 0;
  bool auto_connect_requested_ = false;
  std::string initial_deep_link_;
  bool close_to_tray_ = true;
  bool acrylic_enabled_ = true;
  int dark_mode_override_ = -1;
  bool is_connected_ = false;
  ProxyVisualState visual_state_ = ProxyVisualState::kDisconnected;
  ProxyVisualState applied_visual_state_ = ProxyVisualState::kDisconnected;
  bool visual_status_initialized_ = false;
  std::string current_mode_ = "systemProxy";
  std::string routing_preset_ = "bypassLanAndCn";
  bool is_full_profile_ = false;
  bool tun_service_running_ = false;
  int32_t mixed_port_ = 10808;
  bool allow_lan_ = false;
  bool tray_added_ = false;
  bool hotkey_registered_ = false;
  bool wts_registered_ = false;
  HPOWERNOTIFY display_power_notify_ = nullptr;
  std::wstring hotkey_label_;
  NOTIFYICONDATAW nid_{};
  std::wstring last_tooltip_ = L"AXIOM \u00B7 Disconnected";
  std::wstring label_status_connected_ = L"Status: Connected  ";
  std::wstring label_status_connecting_ = L"Status: Connecting  ";
  std::wstring label_status_disconnected_ = L"Status: Disconnected  ";
  std::wstring label_local_prefix_ = L"Local:[mixed:";
  std::wstring label_lan_prefix_ = L"  LAN:[mixed:";
  std::wstring label_show_ = L"Show AXIOM";
  std::wstring label_disconnect_ = L"Disconnect Proxy";
  std::wstring label_connect_ = L"Connect Proxy";
  std::wstring label_menu_nodes_ = L"Select Node";
  std::wstring label_menu_routing_ = L"Routing Mode";
  std::wstring label_menu_inbound_ = L"Inbound Mode";
  std::wstring label_routing_rule_ = L"Rule";
  std::wstring label_routing_selective_ = L"Selective";
  std::wstring label_routing_global_ = L"Global";
  std::wstring label_routing_direct_ = L"Direct";
  std::wstring label_mode_system_proxy_ = L"Mode: System Proxy";
  std::wstring label_mode_tun_ = L"Mode: TUN Adapter";
  std::wstring label_mode_tun_admin_ = L"Mode: TUN Adapter (Admin)";
  std::wstring label_mode_proxy_only_ = L"Mode: Local Port Only";
  std::wstring label_quit_ = L"Disconnect & Quit";
  std::vector<TrayMenuGroupSpec> tray_groups_;
  std::vector<std::string> active_menu_payloads_;

  HICON app_big_icon_ = nullptr;
  HICON app_small_icon_ = nullptr;
  HICON disconnected_big_icon_ = nullptr;
  HICON tray_disconnected_icon_ = nullptr;
  HICON tray_connecting_icon_ = nullptr;
  HICON tray_connected_icon_ = nullptr;
  HICON connecting_big_icon_ = nullptr;
  HICON connected_big_icon_ = nullptr;

  std::mutex proc_mutex_;
  ManagedProcess main_core_{};
  ManagedProcess ephemeral_core_{};

  std::shared_ptr<SharedLogQueue> log_state_;
};

#endif  // RUNNER_DESKTOP_BRIDGE_H_
