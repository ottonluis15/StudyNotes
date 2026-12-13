#include "flutter_window.h"

#include <optional>
#include <commctrl.h>
#include "../../native/desktop_pen.h"

#include "flutter/generated_plugin_registrant.h"

static LRESULT CALLBACK CapturePenAxes(HWND window, UINT message, WPARAM wparam,
                                       LPARAM lparam, UINT_PTR id, DWORD_PTR) {
  if (message == WM_POINTERDOWN || message == WM_POINTERUPDATE || message == WM_POINTERUP) {
    POINTER_PEN_INFO pen{};
    if (GetPointerPenInfo(GET_POINTERID_WPARAM(wparam), &pen)) {
      POINT pt = pen.pointerInfo.ptPixelLocation;
      ScreenToClient(window, &pt);
      study_pen::record(pt.x, pt.y,
          (pen.penMask & PEN_MASK_PRESSURE) ? static_cast<int>(pen.pressure * 1023 / 1024) : 1024,
          (pen.penMask & PEN_MASK_TILT_X) ? pen.tiltX : 0,
          (pen.penMask & PEN_MASK_TILT_Y) ? pen.tiltY : 0,
          (pen.penFlags & (PEN_FLAG_INVERTED | PEN_FLAG_ERASER)) != 0);
    }
  } else if (message == WM_NCDESTROY) {
    RemoveWindowSubclass(window, CapturePenAxes, id);
  }
  return DefSubclassProc(window, message, wparam, lparam);
}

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
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  SetWindowSubclass(flutter_controller_->view()->GetNativeWindow(), CapturePenAxes, 1, 0);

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
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
