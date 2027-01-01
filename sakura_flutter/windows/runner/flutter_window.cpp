#include "flutter_window.h"

#include <flutter/standard_method_codec.h>

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {
constexpr UINT kTrayIconId = 1001;
constexpr UINT kWmTrayIcon = WM_APP + 101;
constexpr UINT kTrayMenuShow = 2001;
constexpr UINT kTrayMenuExit = 2002;
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  RegisterPlugins(flutter_controller_->engine());

  taskbar_created_msg_ = ::RegisterWindowMessageW(L"TaskbarCreated");
  restore_from_tray_msg_ = ::RegisterWindowMessageW(L"SakuraTV_RestoreFromTray");
  SetupWindowChannel();
  InitTrayIcon();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  RemoveTrayIcon();
  window_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::SetupWindowChannel() {
  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "sakura_tv/window",
          &flutter::StandardMethodCodec::GetInstance());

  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const auto& method = call.method_name();
        if (method == "setNativeFullscreen") {
          bool full = false;
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it = map->find(flutter::EncodableValue("fullscreen"));
            if (it != map->end()) {
              if (const auto* v = std::get_if<bool>(&it->second)) {
                full = *v;
              }
            }
          }
          SetNativeFullscreen(full);
          result->Success(flutter::EncodableValue(is_native_fullscreen_));
        } else if (method == "isNativeFullscreen") {
          result->Success(flutter::EncodableValue(is_native_fullscreen_));
        } else if (method == "hideToTray") {
          HideToTray();
          result->Success(flutter::EncodableValue(true));
        } else if (method == "restoreFromTray") {
          RestoreFromTray();
          result->Success(flutter::EncodableValue(true));
        } else if (method == "exitApp") {
          result->Success(flutter::EncodableValue(true));
          ExitApplication();
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::SetNativeFullscreen(bool fullscreen) {
  HWND hwnd = GetHandle();
  if (!hwnd || is_native_fullscreen_ == fullscreen) {
    return;
  }

  HWND flutter_view =
      flutter_controller_ ? flutter_controller_->view()->GetNativeWindow()
                          : nullptr;

  if (fullscreen) {
    saved_was_maximized_ = ::IsZoomed(hwnd) != FALSE;
    saved_style_ = ::GetWindowLongPtr(hwnd, GWL_STYLE);
    saved_ex_style_ = ::GetWindowLongPtr(hwnd, GWL_EXSTYLE);
    saved_placement_.length = sizeof(WINDOWPLACEMENT);
    ::GetWindowPlacement(hwnd, &saved_placement_);

    MONITORINFO mi = {};
    mi.cbSize = sizeof(MONITORINFO);
    HMONITOR monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
    if (!::GetMonitorInfo(monitor, &mi)) {
      return;
    }

    const RECT& r = mi.rcMonitor;
    LONG_PTR fs_style =
        saved_style_ & ~(WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX |
                         WS_MAXIMIZEBOX | WS_SYSMENU | WS_MAXIMIZE);
    LONG_PTR fs_ex_style =
        saved_ex_style_ & ~(WS_EX_DLGMODALFRAME | WS_EX_WINDOWEDGE |
                            WS_EX_CLIENTEDGE | WS_EX_STATICEDGE);

    ::SetWindowLongPtr(hwnd, GWL_STYLE, fs_style);
    ::SetWindowLongPtr(hwnd, GWL_EXSTYLE, fs_ex_style);
    ::SetWindowPos(hwnd, HWND_TOP, r.left, r.top, r.right - r.left,
                   r.bottom - r.top,
                   SWP_NOOWNERZORDER | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    if (flutter_view) {
      ::MoveWindow(flutter_view, 0, 0, r.right - r.left, r.bottom - r.top,
                   TRUE);
      ::SetFocus(flutter_view);
    }
    is_native_fullscreen_ = true;
  } else {
    is_native_fullscreen_ = false;
    ::SetWindowLongPtr(hwnd, GWL_STYLE, saved_style_);
    ::SetWindowLongPtr(hwnd, GWL_EXSTYLE, saved_ex_style_);
    ::SetWindowPlacement(hwnd, &saved_placement_);
    ::SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                       SWP_NOOWNERZORDER | SWP_FRAMECHANGED | SWP_SHOWWINDOW);
    if (saved_was_maximized_) {
      ::ShowWindow(hwnd, SW_SHOWMAXIMIZED);
    }
    if (flutter_view) {
      RECT client = GetClientArea();
      ::MoveWindow(flutter_view, client.left, client.top,
                   client.right - client.left, client.bottom - client.top,
                   TRUE);
      ::SetFocus(flutter_view);
    }
  }
}

void FlutterWindow::InitTrayIcon() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;

  if (!tray_icon_) {
    tray_icon_ = static_cast<HICON>(::LoadImageW(
        ::GetModuleHandle(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
        ::GetSystemMetrics(SM_CXSMICON), ::GetSystemMetrics(SM_CYSMICON),
        LR_DEFAULTCOLOR));
    if (!tray_icon_) {
      tray_icon_ = ::LoadIcon(::GetModuleHandle(nullptr),
                              MAKEINTRESOURCE(IDI_APP_ICON));
    }
  }

  NOTIFYICONDATAW nid = {};
  nid.cbSize = sizeof(NOTIFYICONDATAW);
  nid.hWnd = hwnd;
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  nid.uCallbackMessage = kWmTrayIcon;
  nid.hIcon = tray_icon_;
  wcscpy_s(nid.szTip,
           L"\u6a31\u82b1TV - \u9ad8\u6e05\u756a\u5267\u5ba2\u6237\u7aef");

  if (tray_added_) {
    ::Shell_NotifyIconW(NIM_MODIFY, &nid);
  } else {
    tray_added_ = (::Shell_NotifyIconW(NIM_ADD, &nid) == TRUE);
  }
}

void FlutterWindow::RemoveTrayIcon() {
  HWND hwnd = GetHandle();
  if (tray_added_ && hwnd) {
    NOTIFYICONDATAW nid = {};
    nid.cbSize = sizeof(NOTIFYICONDATAW);
    nid.hWnd = hwnd;
    nid.uID = kTrayIconId;
    ::Shell_NotifyIconW(NIM_DELETE, &nid);
    tray_added_ = false;
  }
  if (tray_icon_) {
    ::DestroyIcon(tray_icon_);
    tray_icon_ = nullptr;
  }
}

void FlutterWindow::HideToTray() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;

  if (is_native_fullscreen_) {
    SetNativeFullscreen(false);
  }

  // Notify Dart to pause active playback and flush progress before hiding.
  if (window_channel_) {
    window_channel_->InvokeMethod("onHiddenToTray", nullptr);
  }

  if (!tray_added_) {
    InitTrayIcon();
  }

  ::ShowWindow(hwnd, SW_HIDE);

  if (tray_added_ && !tray_balloon_shown_) {
    tray_balloon_shown_ = true;
    NOTIFYICONDATAW nid = {};
    nid.cbSize = sizeof(NOTIFYICONDATAW);
    nid.hWnd = hwnd;
    nid.uID = kTrayIconId;
    nid.uFlags = NIF_INFO;
    nid.dwInfoFlags = NIIF_INFO | NIIF_NOSOUND;
    wcscpy_s(nid.szInfoTitle,
             L"\u6a31\u82b1TV \u5df2\u5728\u4efb\u52a1\u680f\u6258\u76d8\u5e38\u9a7b");
    wcscpy_s(nid.szInfo,
             L"\u70b9\u51fb\u6258\u76d8\u56fe\u6807\u53ef\u968f\u65f6\u6253\u5f00\u7a97\u53e3\uff0c\u53f3\u952e\u53ef\u5f7b\u5e95\u9000\u51fa\u3002");
    ::Shell_NotifyIconW(NIM_MODIFY, &nid);
  }
}

void FlutterWindow::RestoreFromTray() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;

  if (!::IsWindowVisible(hwnd)) {
    ::ShowWindow(hwnd, SW_SHOW);
  }
  if (::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_RESTORE);
  }
  ::SetForegroundWindow(hwnd);
  ::BringWindowToTop(hwnd);
  if (flutter_controller_ && flutter_controller_->view()) {
    ::SetFocus(flutter_controller_->view()->GetNativeWindow());
  }
}

void FlutterWindow::ShowTrayContextMenu() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;

  HMENU menu = ::CreatePopupMenu();
  if (!menu) return;

  ::AppendMenuW(menu, MF_STRING, kTrayMenuShow, L"\u6253\u5f00 \u6a31\u82b1TV");
  ::SetMenuDefaultItem(menu, kTrayMenuShow, FALSE);
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kTrayMenuExit, L"\u9000\u51fa \u6a31\u82b1TV");

  POINT pt;
  ::GetCursorPos(&pt);
  ::SetForegroundWindow(hwnd);
  UINT cmd = ::TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, pt.x, pt.y, 0, hwnd,
      nullptr);
  ::DestroyMenu(menu);
  ::PostMessage(hwnd, WM_NULL, 0, 0);

  if (cmd == kTrayMenuShow) {
    RestoreFromTray();
  } else if (cmd == kTrayMenuExit) {
    ExitApplication();
  }
}

void FlutterWindow::ExitApplication() {
  HWND hwnd = GetHandle();
  allow_exit_ = true;
  if (window_channel_) {
    window_channel_->InvokeMethod("onExitRequested", nullptr);
  }
  RemoveTrayIcon();
  if (hwnd) {
    ::DestroyWindow(hwnd);
  } else {
    ::PostQuitMessage(0);
  }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // 1) Recreate tray icon automatically if Explorer restarts.
  if (taskbar_created_msg_ != 0 && message == taskbar_created_msg_) {
    tray_added_ = false;
    InitTrayIcon();
    return 0;
  }

  // 2) Wake existing window from tray on secondary instance launch.
  if (restore_from_tray_msg_ != 0 && message == restore_from_tray_msg_) {
    RestoreFromTray();
    return 0;
  }

  // 3) Tray icon interaction: left click restores, right click opens menu.
  if (message == kWmTrayIcon) {
    const UINT evt = LOWORD(lparam);
    if (evt == WM_LBUTTONUP || evt == WM_LBUTTONDBLCLK) {
      RestoreFromTray();
      return 0;
    }
    if (evt == WM_RBUTTONUP || evt == WM_CONTEXTMENU) {
      ShowTrayContextMenu();
      return 0;
    }
    return 0;
  }

  // 4) Intercept close button to minimize into system tray unless Exit was chosen.
  if (message == WM_CLOSE && !allow_exit_) {
    HideToTray();
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
