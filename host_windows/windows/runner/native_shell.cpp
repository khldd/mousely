// winsock2 must come before anything that pulls in windows.h, which would
// otherwise drag in the incompatible winsock 1 definitions.
#include <winsock2.h>
#include <ws2tcpip.h>
#include <iphlpapi.h>

#include "native_shell.h"

#include <netlistmgr.h>
#include <shellapi.h>
#include <wrl/client.h>

#include <flutter/standard_method_codec.h>

#include <map>
#include <vector>

#include "resource.h"

namespace {

constexpr UINT kTrayMessage = WM_APP + 41;
constexpr UINT kTrayId = 1;
constexpr int kPanicHotkeyId = 0x4D53;  // "MS"

enum MenuCommand : UINT {
  kMenuOpen = 1,
  kMenuPause,
  kMenuDisconnect,
  kMenuQuit,
};

std::wstring Widen(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  int size = ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                   static_cast<int>(utf8.size()), nullptr, 0);
  std::wstring out(size, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                        out.data(), size);
  return out;
}

std::string Narrow(const std::wstring& wide) {
  if (wide.empty()) return std::string();
  int size = ::WideCharToMultiByte(CP_UTF8, 0, wide.data(),
                                   static_cast<int>(wide.size()), nullptr, 0,
                                   nullptr, nullptr);
  std::string out(size, '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()),
                        out.data(), size, nullptr, nullptr);
  return out;
}

const flutter::EncodableValue* Arg(const flutter::EncodableMap* map,
                                   const char* key) {
  if (!map) return nullptr;
  auto it = map->find(flutter::EncodableValue(key));
  return it == map->end() ? nullptr : &it->second;
}

std::wstring StringArg(const flutter::EncodableMap* map, const char* key) {
  const auto* value = Arg(map, key);
  if (value && std::holds_alternative<std::string>(*value)) {
    return Widen(std::get<std::string>(*value));
  }
  return std::wstring();
}

// Copies at most |capacity - 1| characters so the shell's fixed-size fields
// are always terminated.
void CopyInto(wchar_t* dest, size_t capacity, const std::wstring& source) {
  wcsncpy_s(dest, capacity, source.c_str(), _TRUNCATE);
}

}  // namespace

NativeShell::NativeShell(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "mousely/shell",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    HandleCall(call, std::move(result));
  });

  // Explorer restarting drops every tray icon; it announces this message so
  // icons can be put back.
  taskbar_created_ = ::RegisterWindowMessage(L"TaskbarCreated");

  AddTrayIcon();

  // Ctrl+Alt+Shift+M: drop every phone and pause, from anywhere, even while
  // a phone is moving the mouse away from the window.
  hotkey_registered_ =
      ::RegisterHotKey(window_, kPanicHotkeyId,
                       MOD_CONTROL | MOD_ALT | MOD_SHIFT | MOD_NOREPEAT,
                       'M') != 0;
}

NativeShell::~NativeShell() {
  if (hotkey_registered_) ::UnregisterHotKey(window_, kPanicHotkeyId);
  RemoveTrayIcon();
}

void NativeShell::AddTrayIcon() {
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = window_;
  data.uID = kTrayId;
  data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = kTrayMessage;
  data.hIcon = static_cast<HICON>(::LoadImage(
      ::GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON), IMAGE_ICON,
      ::GetSystemMetrics(SM_CXSMICON), ::GetSystemMetrics(SM_CYSMICON), 0));
  CopyInto(data.szTip, ARRAYSIZE(data.szTip), tooltip_);
  tray_added_ = ::Shell_NotifyIconW(NIM_ADD, &data) != 0;
  if (tray_added_) {
    data.uVersion = NOTIFYICON_VERSION_4;
    ::Shell_NotifyIconW(NIM_SETVERSION, &data);
  }
}

void NativeShell::RemoveTrayIcon() {
  if (!tray_added_) return;
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = window_;
  data.uID = kTrayId;
  ::Shell_NotifyIconW(NIM_DELETE, &data);
  tray_added_ = false;
}

void NativeShell::UpdateTray(const std::wstring& tooltip) {
  tooltip_ = tooltip;
  if (!tray_added_) return;
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = window_;
  data.uID = kTrayId;
  data.uFlags = NIF_TIP | NIF_SHOWTIP;
  CopyInto(data.szTip, ARRAYSIZE(data.szTip), tooltip);
  ::Shell_NotifyIconW(NIM_MODIFY, &data);
}

void NativeShell::Notify(const std::wstring& title, const std::wstring& body) {
  if (!tray_added_) return;
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = window_;
  data.uID = kTrayId;
  data.uFlags = NIF_INFO;
  data.dwInfoFlags = NIIF_INFO | NIIF_RESPECT_QUIET_TIME;
  CopyInto(data.szInfoTitle, ARRAYSIZE(data.szInfoTitle), title);
  CopyInto(data.szInfo, ARRAYSIZE(data.szInfo), body);
  ::Shell_NotifyIconW(NIM_MODIFY, &data);
}

void NativeShell::ShowMenu() {
  HMENU menu = ::CreatePopupMenu();
  if (!menu) return;
  ::AppendMenuW(menu, MF_STRING, kMenuOpen, L"Open Mousely Host");
  ::AppendMenuW(menu, MF_STRING, kMenuPause,
                paused_ ? L"Resume" : L"Pause (refuse all phones)");
  ::AppendMenuW(menu, MF_STRING, kMenuDisconnect, L"Disconnect phones");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kMenuQuit, L"Quit");
  ::SetMenuDefaultItem(menu, kMenuOpen, FALSE);

  POINT cursor;
  ::GetCursorPos(&cursor);
  // Required for the menu to close when the user clicks elsewhere.
  ::SetForegroundWindow(window_);
  UINT command = ::TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, cursor.x, cursor.y,
      0, window_, nullptr);
  ::DestroyMenu(menu);

  switch (command) {
    case kMenuOpen:
      ShowPanel();
      Invoke("trayOpen");
      break;
    case kMenuPause:
      Invoke(paused_ ? "trayResume" : "trayPause");
      break;
    case kMenuDisconnect:
      Invoke("trayDisconnect");
      break;
    case kMenuQuit:
      Invoke("trayQuit");
      break;
  }
}

void NativeShell::ShowPanel() {
  ::ShowWindow(window_, SW_SHOW);
  if (::IsIconic(window_)) ::ShowWindow(window_, SW_RESTORE);
  ::SetForegroundWindow(window_);
}

void NativeShell::Invoke(const std::string& method) {
  channel_->InvokeMethod(method, nullptr);
}

std::optional<LRESULT> NativeShell::HandleMessage(HWND hwnd, UINT message,
                                                  WPARAM wparam,
                                                  LPARAM lparam) {
  if (message == taskbar_created_ && taskbar_created_ != 0) {
    tray_added_ = false;
    AddTrayIcon();
    return 0;
  }

  switch (message) {
    case kTrayMessage:
      switch (LOWORD(lparam)) {
        case WM_LBUTTONUP:
        case NIN_SELECT:
        case NIN_KEYSELECT:
          ShowPanel();
          Invoke("trayOpen");
          return 0;
        case WM_CONTEXTMENU:
        case WM_RBUTTONUP:
          ShowMenu();
          return 0;
        case NIN_BALLOONUSERCLICK:
          ShowPanel();
          return 0;
      }
      return 0;

    case WM_HOTKEY:
      if (wparam == kPanicHotkeyId) {
        Invoke("panic");
        return 0;
      }
      break;

    case WM_CLOSE:
      // Closing the panel keeps the host running in the tray, the same as
      // most background apps; "Quit" in the tray menu really exits.
      if (close_to_tray_ && tray_added_) {
        ::ShowWindow(hwnd, SW_HIDE);
        Invoke("hidden");
        return 0;
      }
      break;
  }
  return std::nullopt;
}

void NativeShell::HandleCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
  const std::string& method = call.method_name();

  if (method == "setTray") {
    const auto* paused = Arg(args, "paused");
    if (paused && std::holds_alternative<bool>(*paused)) {
      paused_ = std::get<bool>(*paused);
    }
    UpdateTray(StringArg(args, "tooltip"));
    result->Success();
  } else if (method == "notify") {
    Notify(StringArg(args, "title"), StringArg(args, "body"));
    result->Success();
  } else if (method == "setCloseToTray") {
    const auto* value = Arg(args, "enabled");
    if (value && std::holds_alternative<bool>(*value)) {
      close_to_tray_ = std::get<bool>(*value);
    }
    result->Success();
  } else if (method == "show") {
    ShowPanel();
    result->Success();
  } else if (method == "hide") {
    ::ShowWindow(window_, SW_HIDE);
    result->Success();
  } else if (method == "quit") {
    result->Success();
    close_to_tray_ = false;
    ::PostMessage(window_, WM_CLOSE, 0, 0);
  } else if (method == "hotkeyAvailable") {
    result->Success(flutter::EncodableValue(hotkey_registered_));
  } else if (method == "networkCategories") {
    result->Success(NetworkCategories());
  } else {
    result->NotImplemented();
  }
}

// Returns a list of {address, category, network} maps: one per IPv4 address
// on an adapter Windows has a network profile for. Category is one of
// "public", "private", "domain".
flutter::EncodableValue NativeShell::NetworkCategories() {
  flutter::EncodableList out;

  // Adapter GUID -> its IPv4 addresses.
  std::map<std::string, std::vector<std::string>> addresses;
  ULONG size = 16 * 1024;
  std::vector<BYTE> buffer(size);
  ULONG status = ERROR_BUFFER_OVERFLOW;
  for (int attempt = 0; attempt < 3 && status == ERROR_BUFFER_OVERFLOW;
       ++attempt) {
    buffer.resize(size);
    status = ::GetAdaptersAddresses(
        AF_INET,
        GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST |
            GAA_FLAG_SKIP_DNS_SERVER,
        nullptr, reinterpret_cast<PIP_ADAPTER_ADDRESSES>(buffer.data()),
        &size);
  }
  if (status != NO_ERROR) return flutter::EncodableValue(out);

  for (auto* adapter = reinterpret_cast<PIP_ADAPTER_ADDRESSES>(buffer.data());
       adapter; adapter = adapter->Next) {
    for (auto* unicast = adapter->FirstUnicastAddress; unicast;
         unicast = unicast->Next) {
      auto* sin =
          reinterpret_cast<sockaddr_in*>(unicast->Address.lpSockaddr);
      if (sin->sin_family != AF_INET) continue;
      char text[INET_ADDRSTRLEN] = {};
      ::inet_ntop(AF_INET, &sin->sin_addr, text, sizeof(text));
      std::string guid = adapter->AdapterName;
      for (auto& c : guid) c = static_cast<char>(::toupper(c));
      addresses[guid].push_back(text);
    }
  }

  Microsoft::WRL::ComPtr<INetworkListManager> manager;
  if (FAILED(::CoCreateInstance(CLSID_NetworkListManager, nullptr,
                                CLSCTX_ALL, IID_PPV_ARGS(&manager)))) {
    return flutter::EncodableValue(out);
  }

  Microsoft::WRL::ComPtr<IEnumNetworkConnections> connections;
  if (FAILED(manager->GetNetworkConnections(&connections))) {
    return flutter::EncodableValue(out);
  }

  Microsoft::WRL::ComPtr<INetworkConnection> connection;
  ULONG fetched = 0;
  while (connections->Next(1, &connection, &fetched) == S_OK && fetched) {
    GUID adapter_id;
    Microsoft::WRL::ComPtr<INetwork> network;
    if (SUCCEEDED(connection->GetAdapterId(&adapter_id)) &&
        SUCCEEDED(connection->GetNetwork(&network))) {
      NLM_NETWORK_CATEGORY category = NLM_NETWORK_CATEGORY_PUBLIC;
      network->GetCategory(&category);

      BSTR name = nullptr;
      std::string network_name;
      if (SUCCEEDED(network->GetName(&name)) && name) {
        network_name = Narrow(name);
        ::SysFreeString(name);
      }

      wchar_t guid_text[64] = {};
      ::StringFromGUID2(adapter_id, guid_text, 64);
      std::string guid = Narrow(guid_text);
      for (auto& c : guid) c = static_cast<char>(::toupper(c));

      const char* category_name =
          category == NLM_NETWORK_CATEGORY_PRIVATE ? "private"
          : category == NLM_NETWORK_CATEGORY_DOMAIN_AUTHENTICATED ? "domain"
                                                                  : "public";

      for (const auto& address : addresses[guid]) {
        flutter::EncodableMap entry;
        entry[flutter::EncodableValue("address")] =
            flutter::EncodableValue(address);
        entry[flutter::EncodableValue("category")] =
            flutter::EncodableValue(category_name);
        entry[flutter::EncodableValue("network")] =
            flutter::EncodableValue(network_name);
        out.push_back(flutter::EncodableValue(entry));
      }
    }
    connection.Reset();
  }

  return flutter::EncodableValue(out);
}
