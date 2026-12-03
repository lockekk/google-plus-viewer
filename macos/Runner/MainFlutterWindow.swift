import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.title = "Google+ Archive Viewer"
    self.minSize = NSSize(width: 900, height: 600)
    // Developer aid: GP2P_WINDOW=1600x1000 opens at that content size (for
    // screenshots) and leaves the saved size alone. Otherwise restore the
    // size and place the user left the window at.
    let dev = ProcessInfo.processInfo.environment["GP2P_WINDOW"]?.split(separator: "x").compactMap { Double($0) }
    if let d = dev, d.count == 2 {
      self.isRestorable = false
      self.setContentSize(NSSize(width: d[0], height: d[1]))
      self.center()
    } else {
      self.setFrameAutosaveName("ViewerWindow")
    }

    RegisterGeneratedPlugins(registry: flutterViewController)

    // The title follows what is open (the archive and document), set from Dart.
    let channel = FlutterMethodChannel(name: "gp2p/window", binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "setTitle", let title = call.arguments as? String {
        self?.title = title
        result(nil)
      } else if call.method == "close" {
        self?.performClose(nil)
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }
}
