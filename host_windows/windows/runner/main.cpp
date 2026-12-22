#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // One host per user. A second copy cannot listen on the port the first
  // holds, so it would show a pairing code no phone can reach. Bring the
  // running one forward instead. The mutex is released when this process
  // exits, however it exits.
  ::CreateMutexW(nullptr, TRUE, L"Local\\MouselyHostSingleInstance");
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    if (HWND existing = ::FindWindowW(nullptr, L"Mousely Host")) {
      ::ShowWindow(existing, SW_SHOW);
      ::ShowWindow(existing, SW_RESTORE);
      ::SetForegroundWindow(existing);
    }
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

  // Set by the "Start with Windows" entry: run quietly in the tray.
  bool start_hidden = false;
  for (const auto& argument : command_line_arguments) {
    if (argument == "--minimized") start_hidden = true;
  }

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, start_hidden);

  // A tall, narrow control panel rather than a document window: the host shows
  // a pairing PIN and a short settings list, and spends most of its life
  // minimised while the phone does the driving.
  const int kWidth = 470;
  const int kHeight = 790;
  Win32Window::Size size(kWidth, kHeight);

  // Open centred on the primary display.
  Win32Window::Point origin(
      (::GetSystemMetrics(SM_CXSCREEN) - kWidth) / 2,
      (::GetSystemMetrics(SM_CYSCREEN) - kHeight) / 2);

  if (!window.Create(L"Mousely Host", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
