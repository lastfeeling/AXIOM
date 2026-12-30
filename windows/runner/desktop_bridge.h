#ifndef RUNNER_DESKTOP_BRIDGE_H_
#define RUNNER_DESKTOP_BRIDGE_H_

#include <windows.h>
#include <shellapi.h>

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <cstdint>
#include <memory>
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

 private:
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
};

#endif  // RUNNER_DESKTOP_BRIDGE_H_
