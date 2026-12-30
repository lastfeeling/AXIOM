#ifndef RUNNER_AXIOM_WIN_NATIVE_H_
#define RUNNER_AXIOM_WIN_NATIVE_H_

#include <windows.h>

#include <cstddef>
#include <cstdint>

extern "C" {

struct AxiomByteBuf {
  uint8_t* ptr;
  size_t len;
  size_t cap;
};

struct AxiomPickedFile {
  bool ok;
  char* name;
  char* content;
};

struct AxiomUwpItemC {
  char* sid;
  char* display_name;
  char* package_family;
  bool exempt;
};

struct AxiomUwpListC {
  AxiomUwpItemC* ptr;
  size_t len;
  size_t cap;
};

void axiom_win_free_cstring(char* ptr);
void axiom_win_free_byte_buf(AxiomByteBuf buf);
void axiom_win_free_picked_file(AxiomPickedFile pf);
void axiom_win_free_uwp_list(AxiomUwpListC list);

// CLI & Single-Instance Lifecycle
int32_t axiom_win_tun_run_service_main();
bool axiom_win_tun_install_service();
bool axiom_win_tun_uninstall_service();
int32_t axiom_win_proxy_run_watchdog(uint32_t parent_pid);
void axiom_win_proxy_cleanup_startup();
bool axiom_win_acquire_single_instance(bool is_elevated_relaunch,
                                       const char* deep_link_utf8);
void axiom_win_release_single_instance();

// TUN Service & UWP Loopback
void axiom_win_tun_query_status(bool* out_installed, bool* out_running);
bool axiom_win_tun_set_enabled_interactive(bool enable);
AxiomUwpListC axiom_win_uwp_list_apps();
bool axiom_win_uwp_set_exempt(const char* sid_utf8, bool exempt);

// System Proxy + Crash Watchdog
bool axiom_win_proxy_enable(const char* server_utf8, const char* bypass_utf8);
bool axiom_win_proxy_disable();
bool axiom_win_proxy_is_managed();

// Process & Log Pipe Controller
void axiom_win_bridge_attach(HWND hwnd);
void axiom_win_bridge_shutdown();
bool axiom_win_core_start(HWND hwnd,
                          const char* exe_path_utf8,
                          const char* args_utf8,
                          const char* work_dir_utf8,
                          const char* config_path_utf8,
                          bool use_tun_service,
                          bool is_ephemeral,
                          char** out_error);
void axiom_win_core_stop(bool is_ephemeral);
bool axiom_win_core_on_exited(uint32_t exited_pid);
char* axiom_win_core_drain_logs();

// Shell, Admin, Backdrop, Dialogs & Icons
bool axiom_win_is_admin();
bool axiom_win_relaunch_as_admin(const char* extra_args_utf8);
bool axiom_win_is_auto_start();
bool axiom_win_set_auto_start(bool enabled);
void axiom_win_apply_backdrop(HWND hwnd,
                              bool acrylic_enabled,
                              int32_t dark_mode_override);
bool axiom_win_export_backup(HWND hwnd,
                             const char* suggested_name_utf8,
                             const uint8_t* content_ptr,
                             size_t content_len);
char* axiom_win_import_backup(HWND hwnd);
AxiomPickedFile axiom_win_pick_profile(HWND hwnd);
AxiomByteBuf axiom_win_extract_process_icon_png(const char* raw_path_utf8);

}  // extern "C"

#endif  // RUNNER_AXIOM_WIN_NATIVE_H_
