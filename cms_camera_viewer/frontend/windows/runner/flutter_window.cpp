#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"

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
  RegisterPlugins(flutter_controller_->engine());

  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "cms/window",
          &flutter::StandardMethodCodec::GetInstance());
  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        if (method == "hideToTray") {
          HideToTray();
          result->Success(flutter::EncodableValue(true));
        } else if (method == "showFromTray") {
          ShowFromTray();
          result->Success(flutter::EncodableValue(true));
        } else if (method == "forceClose") {
          allow_close_ = true;
          if (HWND hwnd = GetHandle()) {
            ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
          }
          result->Success(flutter::EncodableValue(true));
        } else if (method == "isHiddenToTray") {
          result->Success(flutter::EncodableValue(hidden_to_tray_));
        } else {
          result->NotImplemented();
        }
      });

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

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
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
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
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_CLOSE:
      if (!allow_close_) {
        HideToTray();
        return 0;
      }
      break;
    case kWmAppForceClose:
      allow_close_ = true;
      ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
      return 0;
    case kWmAppShowWindow:
      ShowFromTray();
      return 0;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}

void FlutterWindow::HideToTray() {
  if (HWND hwnd = GetHandle()) {
    ::ShowWindow(hwnd, SW_HIDE);
  }
  if (!hidden_to_tray_) {
    hidden_to_tray_ = true;
    if (window_channel_) {
      window_channel_->InvokeMethod("onHiddenToTray", nullptr);
    }
  }
}

void FlutterWindow::ShowFromTray() {
  if (HWND hwnd = GetHandle()) {
    ::ShowWindow(hwnd, SW_SHOW);
    ::ShowWindow(hwnd, SW_RESTORE);
    ::SetForegroundWindow(hwnd);
  }
  if (hidden_to_tray_) {
    hidden_to_tray_ = false;
    if (window_channel_) {
      window_channel_->InvokeMethod("onRestoredFromTray", nullptr);
    }
  }
}
