#ifndef RUNNER_NATIVE_SHELL_H_
#define RUNNER_NATIVE_SHELL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <optional>
#include <string>

// The parts of the host that only the native window can do: a tray icon that
// stays reachable while the panel is hidden or turned into the pointer
// overlay, a global panic hotkey, close-to-tray, and asking Windows whether
// each network is Public or Private.
//
// Everything is exposed to Dart over one method channel, "mousely/shell".
class NativeShell {
 public:
  NativeShell(flutter::BinaryMessenger* messenger, HWND window);
  ~NativeShell();

  // Handles tray, hotkey and close messages. Returns a result when the
  // message was consumed.
  std::optional<LRESULT> HandleMessage(HWND hwnd, UINT message, WPARAM wparam,
                                       LPARAM lparam);

 private:
  void HandleCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  void AddTrayIcon();
  void RemoveTrayIcon();
  void UpdateTray(const std::wstring& tooltip);
  void Notify(const std::wstring& title, const std::wstring& body);
  void ShowMenu();
  void ShowPanel();
  void Invoke(const std::string& method);
  flutter::EncodableValue NetworkCategories();

  HWND window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  bool tray_added_ = false;
  bool close_to_tray_ = true;
  bool paused_ = false;
  bool hotkey_registered_ = false;
  UINT taskbar_created_ = 0;
  std::wstring tooltip_ = L"Mousely Host";
};

#endif  // RUNNER_NATIVE_SHELL_H_
