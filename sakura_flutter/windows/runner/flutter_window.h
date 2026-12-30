#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <shellapi.h>

#include <memory>

#include "win32_window.h"

// A window that hosts a Flutter view, native Win32 true fullscreen, and system tray residency.
class FlutterWindow : public Win32Window {
 public:
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void SetupWindowChannel();
  void SetNativeFullscreen(bool fullscreen);
  void InitTrayIcon();
  void RemoveTrayIcon();
  void HideToTray();
  void RestoreFromTray();
  void ShowTrayContextMenu();
  void ExitApplication();

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Native bridge channel ("sakura_tv/window").
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> window_channel_;

  // True monitor fullscreen state.
  bool is_native_fullscreen_ = false;
  bool saved_was_maximized_ = false;
  LONG_PTR saved_style_ = 0;
  LONG_PTR saved_ex_style_ = 0;
  WINDOWPLACEMENT saved_placement_ = {sizeof(WINDOWPLACEMENT)};

  // System tray residency state.
  bool tray_added_ = false;
  bool tray_balloon_shown_ = false;
  bool allow_exit_ = false;
  HICON tray_icon_ = nullptr;
  UINT taskbar_created_msg_ = 0;
  UINT restore_from_tray_msg_ = 0;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
