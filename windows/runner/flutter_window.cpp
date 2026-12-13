#include "flutter_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <winrt/Windows.Security.Authorization.AppCapabilityAccess.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {

// Unlike Geolocator::RequestAccessAsync, CheckAccess never prompts the user.
bool HasLocationAccess() {
  using namespace winrt::Windows::Security::Authorization::AppCapabilityAccess;
  try {
    return AppCapability::Create(L"location").CheckAccess() ==
           AppCapabilityAccessStatus::Allowed;
  } catch (const winrt::hresult_error&) {
    // Older systems may not provide AppCapability.
    return false;
  }
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  AppLaunchBridge::MarkWindowAsReceiver(GetHandle());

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
  app_launch_bridge_.Configure(flutter_controller_->engine()->messenger());
  flutter::MethodChannel<> location_channel(
      flutter_controller_->engine()->messenger(),
      "tw.avianjay.taiwanbus.flutter/passive_location",
      &flutter::StandardMethodCodec::GetInstance());
  location_channel.SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() == "checkAccess") {
      result->Success(flutter::EncodableValue(HasLocationAccess()));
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
  AppLaunchBridge::UnmarkWindowAsReceiver(GetHandle());
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (app_launch_bridge_.HandleWindowMessage(message, wparam, lparam)) {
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
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
