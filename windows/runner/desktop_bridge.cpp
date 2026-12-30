#include "desktop_bridge.h"

#include <cwchar>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <shellapi.h>
#include <wtsapi32.h>

#include "axiom_win_native.h"
#include "resource.h"

namespace {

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

}  // namespace

DesktopBridge::DesktopBridge(HWND hwnd,
                             flutter::BinaryMessenger* messenger,
                             bool auto_connect_requested,
                             const std::string& initial_deep_link)
    : hwnd_(hwnd),
      messenger_(messenger),
      auto_connect_requested_(auto_connect_requested),
      initial_deep_link_(initial_deep_link) {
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
  axiom_win_bridge_attach(hwnd_);
  RegisterMethodChannel();
  LoadStatusIcons();
  SetupTrayIcon();
  ApplyVisualStatus(true);
}

DesktopBridge::~DesktopBridge() {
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
  axiom_win_bridge_shutdown();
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
          axiom_win_tun_query_status(&svc_installed, &svc_running);
          tun_service_running_ = svc_running;
          flutter::EncodableMap res;
          res[flutter::EncodableValue("isAdmin")] =
              flutter::EncodableValue(axiom_win_is_admin());
          res[flutter::EncodableValue("autoStart")] =
              flutter::EncodableValue(axiom_win_is_auto_start());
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
          axiom_win_tun_query_status(&svc_installed, &svc_running);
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
          const bool ok = axiom_win_tun_set_enabled_interactive(enable);
          bool svc_installed = false;
          bool svc_running = false;
          axiom_win_tun_query_status(&svc_installed, &svc_running);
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
          AxiomUwpListC apps = axiom_win_uwp_list_apps();
          flutter::EncodableList list;
          list.reserve(apps.len);
          for (size_t i = 0; i < apps.len; ++i) {
            const AxiomUwpItemC& app = apps.ptr[i];
            flutter::EncodableMap item;
            item[flutter::EncodableValue("sid")] = flutter::EncodableValue(
                app.sid ? std::string(app.sid) : std::string());
            item[flutter::EncodableValue("displayName")] =
                flutter::EncodableValue(app.display_name
                                            ? std::string(app.display_name)
                                            : std::string());
            item[flutter::EncodableValue("packageFamily")] =
                flutter::EncodableValue(app.package_family
                                            ? std::string(app.package_family)
                                            : std::string());
            item[flutter::EncodableValue("exempt")] =
                flutter::EncodableValue(app.exempt);
            list.push_back(flutter::EncodableValue(std::move(item)));
          }
          axiom_win_free_uwp_list(apps);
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
          const bool ok = axiom_win_uwp_set_exempt(sid.c_str(), exempt);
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
          const std::string server = host + ":" + std::to_string(port);
          const bool ok = axiom_win_proxy_enable(server.c_str(), bypass.c_str());
          result->Success(flutter::EncodableValue(ok));
          return;
        }

        if (method == "disableSystemProxy") {
          const bool ok = axiom_win_proxy_disable();
          result->Success(flutter::EncodableValue(ok));
          return;
        }

        if (method == "isRunningAsAdmin") {
          result->Success(flutter::EncodableValue(axiom_win_is_admin()));
          return;
        }

        if (method == "relaunchAsAdmin") {
          std::string extra = "--elevated-relaunch --auto-connect";
          if (args != nullptr) {
            if (const auto* a = GetStringArg(*args, "args")) extra = *a;
          }
          const bool launched = axiom_win_relaunch_as_admin(extra.c_str());
          result->Success(flutter::EncodableValue(launched));
          if (launched) {
            close_to_tray_ = false;
            ShutdownCleanup();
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
          const bool ok = axiom_win_set_auto_start(enabled);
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
            axiom_win_apply_backdrop(hwnd_, acrylic_enabled_,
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
            if (const auto* m = GetStringArg(*args, "mode")) current_mode_ = *m;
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
              if (*p > 0 && *p <= 65535) mixed_port_ = *p;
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
            if (const auto* v =
                    GetStringArg(*args, "labelStatusDisconnected")) {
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
          char* raw_err = nullptr;
          const bool ok = axiom_win_core_start(
              hwnd_, exe->c_str(), cmd_args->c_str(),
              work_dir ? work_dir->c_str() : "",
              cfg_path ? cfg_path->c_str() : "",
              use_svc != nullptr && *use_svc, ephem != nullptr && *ephem,
              &raw_err);
          std::string err_str;
          if (raw_err != nullptr) {
            err_str.assign(raw_err);
            axiom_win_free_cstring(raw_err);
          }
          flutter::EncodableMap res;
          res[flutter::EncodableValue("ok")] = flutter::EncodableValue(ok);
          res[flutter::EncodableValue("error")] =
              flutter::EncodableValue(err_str);
          result->Success(flutter::EncodableValue(res));
          return;
        }

        if (method == "stopCoreProcess") {
          bool ephem = false;
          if (args != nullptr) {
            if (const auto* e = GetBoolArg(*args, "ephemeral")) ephem = *e;
          }
          axiom_win_core_stop(ephem);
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
            NotifyDartEvent("windowMinimized", "");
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
            const BOOL reg_ok = RegisterHotKey(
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
          const bool ok = axiom_win_export_backup(
              hwnd_, suggested.c_str(),
              reinterpret_cast<const uint8_t*>(content.data()), content.size());
          result->Success(flutter::EncodableValue(ok));
          return;
        }

        if (method == "importBackupFile") {
          char* raw_content = axiom_win_import_backup(hwnd_);
          if (raw_content != nullptr) {
            std::string content(raw_content);
            axiom_win_free_cstring(raw_content);
            result->Success(flutter::EncodableValue(content));
          } else {
            result->Success(flutter::EncodableValue());
          }
          return;
        }

        if (method == "pickProfileFile") {
          AxiomPickedFile picked = axiom_win_pick_profile(hwnd_);
          if (picked.ok) {
            flutter::EncodableMap res;
            res[flutter::EncodableValue("name")] = flutter::EncodableValue(
                picked.name ? std::string(picked.name) : std::string());
            res[flutter::EncodableValue("content")] = flutter::EncodableValue(
                picked.content ? std::string(picked.content) : std::string());
            axiom_win_free_picked_file(picked);
            result->Success(flutter::EncodableValue(res));
          } else {
            axiom_win_free_picked_file(picked);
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
          AxiomByteBuf png_buf =
              axiom_win_extract_process_icon_png(raw_path.c_str());
          if (png_buf.ptr != nullptr && png_buf.len > 0) {
            std::vector<uint8_t> png(png_buf.ptr, png_buf.ptr + png_buf.len);
            axiom_win_free_byte_buf(png_buf);
            result->Success(flutter::EncodableValue(std::move(png)));
          } else {
            axiom_win_free_byte_buf(png_buf);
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

  if (tray_added_) {
    nid_.hIcon = CurrentTrayIcon();
    wcsncpy_s(nid_.szTip, last_tooltip_.c_str(), _TRUNCATE);
    nid_.uFlags = NIF_ICON | NIF_TIP;
    Shell_NotifyIconW(NIM_MODIFY, &nid_);
  }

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
      if (tray_disconnected_icon_ != nullptr) {
        small_icon = tray_disconnected_icon_;
      }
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
  NotifyDartEvent("windowRestored", "");
}

void DesktopBridge::ShowTrayContextMenu() {
  if (hwnd_ == nullptr) return;
  HMENU menu = CreatePopupMenu();
  if (menu == nullptr) return;

  const bool is_admin = axiom_win_is_admin() || tun_service_running_;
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
  if (wm_taskbar_created_ != 0 && message == wm_taskbar_created_) {
    tray_added_ = false;
    SetupTrayIcon();
    ApplyVisualStatus(true);
    *out_result = 0;
    return true;
  }

  switch (message) {
    case 0x02E0: {  // WM_DPICHANGED
      LoadStatusIcons();
      ApplyVisualStatus(true);
      return false;
    }

    case WM_DWMCOLORIZATIONCOLORCHANGED: {
      axiom_win_apply_backdrop(hwnd, acrylic_enabled_, dark_mode_override_);
      *out_result = 0;
      return true;
    }

    case WM_SETTINGCHANGE: {
      if (lparam != 0 &&
          _wcsicmp(reinterpret_cast<const wchar_t*>(lparam),
                   L"ImmersiveColorSet") == 0) {
        axiom_win_apply_backdrop(hwnd, acrylic_enabled_, dark_mode_override_);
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
          } else {
            NotifyDartEvent("powerResume", "display_on");
          }
        }
      }
      return false;
    }

    case WM_SHOWWINDOW: {
      if (wparam != FALSE && !IsIconic(hwnd)) {
        NotifyDartEvent("windowRestored", "");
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
      if (wparam != 0) {
        ShutdownCleanup();
      }
      *out_result = 0;
      return true;

    case WM_CLOSE:
      if (close_to_tray_) {
        ShowWindow(hwnd, SW_HIDE);
        NotifyDartEvent("windowMinimized", "");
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
      const UINT cmd = LOWORD(wparam);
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
      char* joined = axiom_win_core_drain_logs();
      if (joined != nullptr) {
        std::string text(joined);
        axiom_win_free_cstring(joined);
        size_t start = 0;
        while (start <= text.size()) {
          const size_t nl = text.find('\n', start);
          const std::string line = (nl == std::string::npos)
                                       ? text.substr(start)
                                       : text.substr(start, nl - start);
          if (!line.empty()) {
            NotifyDartEvent("coreLog", line);
          }
          if (nl == std::string::npos) break;
          start = nl + 1;
        }
      }
      *out_result = 0;
      return true;
    }

    case kWmCoreProcessExited: {
      const uint32_t exited_pid = static_cast<uint32_t>(wparam);
      const int exit_code = static_cast<int>(lparam);
      if (axiom_win_core_on_exited(exited_pid)) {
        is_connected_ = false;
        visual_state_ = ProxyVisualState::kDisconnected;
        ApplyVisualStatus(true);
        NotifyDartEvent("coreExited", std::to_string(exit_code));
      }
      *out_result = 0;
      return true;
    }
  }
  return false;
}
