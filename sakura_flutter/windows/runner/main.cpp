#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

namespace {
struct FindSakuraWindowCtx {
  HWND found = nullptr;
};

BOOL CALLBACK EnumSakuraWindowProc(HWND hwnd, LPARAM lparam) {
  wchar_t cls[64] = {};
  if (::GetClassNameW(hwnd, cls, 64) > 0 &&
      ::wcscmp(cls, L"FLUTTER_RUNNER_WIN32_WINDOW") == 0) {
    wchar_t title[256] = {};
    if (::GetWindowTextW(hwnd, title, 256) > 0 &&
        ::wcsstr(title, L"\u6a31\u82b1TV") != nullptr) {
      auto* ctx = reinterpret_cast<FindSakuraWindowCtx*>(lparam);
      ctx->found = hwnd;
      return FALSE;
    }
  }
  return TRUE;
}
}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Single-instance check: wake existing tray window if already running.
  HANDLE single_instance_mutex =
      ::CreateMutexW(nullptr, TRUE, L"SakuraTV_SingleInstance_Mutex_v1");
  if (single_instance_mutex != nullptr &&
      ::GetLastError() == ERROR_ALREADY_EXISTS) {
    FindSakuraWindowCtx ctx;
    ::EnumWindows(EnumSakuraWindowProc, reinterpret_cast<LPARAM>(&ctx));
    HWND existing = ctx.found;
    if (existing != nullptr) {
      UINT restore_msg =
          ::RegisterWindowMessageW(L"SakuraTV_RestoreFromTray");
      ::PostMessageW(existing, restore_msg, 0, 0);
    }
    ::CloseHandle(single_instance_mutex);
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 780);
  if (!window.Create(L"\u6a31\u82b1TV", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (single_instance_mutex != nullptr) {
    ::CloseHandle(single_instance_mutex);
  }
  return EXIT_SUCCESS;
}
