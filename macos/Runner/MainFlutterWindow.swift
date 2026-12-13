import Cocoa
import FlutterMacOS

private struct TabletSample {
  let x, y, time: Double
  let axes: Int32
}
private let tabletLock = NSLock()
private var tabletHistory = [TabletSample?](repeating: nil, count: 128)
private var nextSample = 0

@_cdecl("study_pen_axes")
public func studyPenAxes(_ x: Double, _ y: Double) -> Int32 {
  tabletLock.lock()
  defer { tabletLock.unlock() }
  let now = ProcessInfo.processInfo.systemUptime
  for i in 1...tabletHistory.count {
    let index = (nextSample + tabletHistory.count - i) % tabletHistory.count
    guard let item = tabletHistory[index], now - item.time <= 0.2 else { break }
    if abs(x-item.x) <= 1.5 && abs(y-item.y) <= 1.5 { return item.axes }
  }
  return -1
}

class MainFlutterWindow: NSWindow {
  private var tabletMonitor: Any?
  private var usesEraser = false

  deinit {
    if let monitor = tabletMonitor { NSEvent.removeMonitor(monitor) }
  }
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    tabletMonitor = NSEvent.addLocalMonitorForEvents(matching: [
      .tabletPoint, .tabletProximity, .leftMouseDown, .leftMouseDragged, .leftMouseUp
    ]) { [weak self, weak view = flutterViewController.view] event in
      guard let self = self, let view = view else { return event }
      if event.type == .tabletProximity {
        self.usesEraser = event.isEnteringProximity && event.pointingDeviceType == .eraser
        return event
      }
      guard event.window === self,
            event.type == .tabletPoint || event.subtype == .tabletPoint else { return event }
      let position = view.convert(event.locationInWindow, from: nil)
      let scale = self.backingScaleFactor
      let y = view.isFlipped ? position.y : view.bounds.height - position.y
      let pressure = Int32(max(0,min(1,event.pressure))*1023)
      let tx = Int32(max(-1,min(1,event.tilt.x))*90)+90
      let ty = Int32(max(-1,min(1,event.tilt.y))*90)+90
      let axes = pressure | (tx << 11) | (ty << 19) | (self.usesEraser ? (1 << 27) : 0)
      tabletLock.lock()
      tabletHistory[nextSample] = TabletSample(x: Double(position.x*scale), y: Double(y*scale),
        time: ProcessInfo.processInfo.systemUptime, axes: axes)
      nextSample = (nextSample+1) % tabletHistory.count
      tabletLock.unlock()
      return event
    }

    super.awakeFromNib()
  }
}
