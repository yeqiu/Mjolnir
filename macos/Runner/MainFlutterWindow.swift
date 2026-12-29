import Cocoa
import QuickLookUI
import FlutterMacOS

class MainFlutterWindow: NSWindow, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
  private var quickLookURL: URL?
  private let adbBonjour = AdbBonjourDiscovery()

  private func activateScrcpy(pid: pid_t, until deadline: TimeInterval, result: @escaping FlutterResult) {
    guard kill(pid, 0) == 0 else {
      result("exited")
      return
    }
    guard ProcessInfo.processInfo.systemUptime < deadline else {
      result("timeout")
      return
    }
    // Wait for SDL's normal window, not just for the command-line process to exist.
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                            kCGNullWindowID) as? [[String: Any]]
    let hasWindow = windows?.contains {
      $0[kCGWindowOwnerPID as String] as? pid_t == pid &&
        $0[kCGWindowLayer as String] as? Int == 0
    } ?? false
    if hasWindow, let app = NSRunningApplication(processIdentifier: pid) {
      // Don't take focus back if the user chose another app while scrcpy was starting.
      guard NSApp.isActive || app.isActive else {
        result("inactive")
        return
      }
      if app.isActive {
        result("activated")
      } else if #available(macOS 14.0, *) {
        NSApp.yieldActivation(to: app)
        result(app.activate(from: .current, options: []) ? "activated" : "inactive")
      } else {
        result(app.activate(options: [.activateIgnoringOtherApps]) ? "activated" : "inactive")
      }
      return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150)) { [weak self] in
      guard let self = self else { result("exited"); return }
      self.activateScrcpy(pid: pid, until: deadline, result: result)
    }
  }

  func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
    return quickLookURL == nil ? 0 : 1
  }

  func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
    return quickLookURL as NSURL?
  }

  override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
    return true
  }

  override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
    panel.dataSource = self
    panel.delegate = self
  }

  override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
    panel.dataSource = nil
    panel.delegate = nil
  }

  private func showQuickLookFile(_ path: String) -> Bool {
    let url = URL(fileURLWithPath: path)
    guard FileManager.default.fileExists(atPath: url.path) else { return false }
    quickLookURL = url
    guard let panel = QLPreviewPanel.shared() else { return false }
    makeKeyAndOrderFront(nil)
    panel.updateController()
    panel.dataSource = self
    panel.delegate = self
    panel.currentPreviewItemIndex = 0
    panel.reloadData()
    panel.makeKeyAndOrderFront(nil)
    return true
  }

  override func awakeFromNib() {
    #if DEBUG
    // Load this build's icon directly instead of reusing the Launch Services
    // cache shared by the debug and installed apps with the same bundle ID.
    if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
       let icon = NSImage(contentsOf: url) {
      NSApp.applicationIconImage = icon
    }
    #endif
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.minSize = NSSize(width: 960, height: 640)
    let targetSize = NSSize(
      width: max(windowFrame.width, 1120),
      height: max(windowFrame.height, 740)
    )
    self.setFrame(NSRect(origin: windowFrame.origin, size: targetSize), display: true)
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)
    let channel = FlutterMethodChannel(name: "mjolnir/macos",
                                       binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(FlutterMethodNotImplemented); return }
      switch call.method {
      case "adbBonjourServices":
        result(self.adbBonjour.services())
      case "activateScrcpy":
        guard let pid = call.arguments as? Int32, pid > 0 else { result(false); return }
        self.activateScrcpy(pid: pid, until: ProcessInfo.processInfo.systemUptime + 8, result: result)
      case "setClipboardImage":
        guard let bytes = call.arguments as? FlutterStandardTypedData else { result(false); return }
        let data = bytes.data
        guard let image = NSImage(data: data), let tiff = image.tiffRepresentation else {
          result(false)
          return
        }
        let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        var written = pasteboard.setData(tiff, forType: .tiff)
        if let png {
          written = pasteboard.setData(png, forType: .png) || written
        }
        result(written)
      case "setClipboardFile":
        guard let path = call.arguments as? String else { result(false); return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        result(pasteboard.writeObjects([URL(fileURLWithPath: path) as NSURL]))
      case "quickLookFile":
        guard let path = call.arguments as? String else { result(false); return }
        result(self.showQuickLookFile(path))
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }
}

// ADB's own multicast backend may report no devices on a Mac with multiple interfaces.
// Browse via system Bonjour independently of the ADB daemon and its network settings.
private final class AdbBonjourDiscovery: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
  private var browsers: [NetServiceBrowser] = []
  private var pending: [String: NetService] = [:]
  private var resolved: [String: [[String: String]]] = [:]

  func services() -> [[String: String]] {
    if browsers.isEmpty {
      for type in ["_adb-tls-pairing._tcp.", "_adb-tls-connect._tcp."] {
        let browser = NetServiceBrowser()
        browser.delegate = self
        browsers.append(browser)
        browser.searchForServices(ofType: type, inDomain: "local.")
      }
    }
    return resolved.values.flatMap { $0 }
  }

  private func key(_ service: NetService) -> String {
    return "\(service.name).\(service.type)\(service.domain)"
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
    let id = key(service)
    guard pending[id] == nil else { return }
    pending[id] = service
    service.delegate = self
    service.resolve(withTimeout: 4)
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
    let id = key(service)
    pending.removeValue(forKey: id)?.stop()
    resolved.removeValue(forKey: id)
  }

  func netServiceDidResolveAddress(_ service: NetService) {
    let id = key(service)
    guard pending[id] === service, service.port > 0 else { return }
    var endpoints: [String] = []
    for data in service.addresses ?? [] {
      let address: String? = data.withUnsafeBytes { bytes in
        guard let base = bytes.baseAddress, bytes.count >= MemoryLayout<sockaddr>.size else { return nil }
        var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let socket = base.assumingMemoryBound(to: sockaddr.self)
        guard getnameinfo(socket, socklen_t(bytes.count), &text, socklen_t(text.count),
                          nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        return String(cString: text)
      }
      guard let address = address else { continue }
      if address.contains(":") {
        endpoints.append("[\(address)]:\(service.port)")
      } else {
        endpoints.insert("\(address):\(service.port)", at: 0)
      }
    }
    resolved[id] = endpoints.map { ["name": service.name, "type": service.type, "address": $0] }
  }

  func netService(_ service: NetService, didNotResolve errorDict: [String: NSNumber]) {
    let id = key(service)
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak service] in
      guard let self = self, let service = service, self.pending[id] === service else { return }
      service.resolve(withTimeout: 4)
    }
  }
}
