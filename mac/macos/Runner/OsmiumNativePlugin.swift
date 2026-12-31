import AVFoundation
import ApplicationServices
import Cocoa
import CoreServices
import CFNetwork
import CoreGraphics
import CoreHID
import FlutterMacOS
import GameController
import ImageIO
import IOKit.pwr_mgt
import ServiceManagement
import SystemConfiguration
import UniformTypeIdentifiers
import UserNotifications

@available(macOS 15.0, *)
private final class HostGamepadDelegate: HIDVirtualDeviceDelegate {
  func hidVirtualDevice(_ device: HIDVirtualDevice, receivedSetReportRequestOfType type: HIDReportType,
      id: HIDReportID?, data: Data) async throws {}

  func hidVirtualDevice(_ device: HIDVirtualDevice, receivedGetReportRequestOfType type: HIDReportType,
      id: HIDReportID?, maxSize: Int) async throws -> Data { Data() }
}

@available(macOS 15.0, *)
@MainActor private final class HostGamepads {
  private static let descriptor = Data([
    0x05, 0x01, 0x09, 0x05, 0xa1, 0x01, 0x05, 0x09, 0x19, 0x01, 0x29, 0x0b,
    0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x0b, 0x81, 0x02, 0x95, 0x05,
    0x81, 0x03, 0x05, 0x01, 0x09, 0x39, 0x15, 0x00, 0x25, 0x07, 0x75, 0x04,
    0x95, 0x01, 0x81, 0x42, 0x81, 0x03, 0x09, 0x30, 0x09, 0x31, 0x09, 0x33,
    0x09, 0x34, 0x16, 0x00, 0x80, 0x26, 0xff, 0x7f, 0x75, 0x10, 0x95, 0x04,
    0x81, 0x02, 0x09, 0x32, 0x09, 0x35, 0x15, 0x00, 0x26, 0xff, 0x00, 0x75,
    0x08, 0x95, 0x02, 0x81, 0x02, 0xc0,
  ])
  private let delegate = HostGamepadDelegate()
  private var devices: [UInt8: HIDVirtualDevice] = [:]
  private var pending: [UInt8: Data] = [:]
  private var tasks: [UInt8: Task<Void, Never>] = [:]

  func update(_ bytes: Data) {
    guard let index = bytes.first, index < 4 else { return }
    if bytes.count == 1 {
      tasks.removeValue(forKey: index)?.cancel()
      pending[index] = nil
      devices[index] = nil
      return
    }
    guard bytes.count == 14 else { return }
    pending[index] = Data(bytes.dropFirst())
    guard tasks[index] == nil else { return }
    tasks[index] = Task { [weak self] in
      guard let self, !Task.isCancelled else { return }
      if devices[index] == nil {
        let properties = HIDVirtualDevice.Properties(descriptor: Self.descriptor, vendorID: 0,
          productID: UInt32(index) + 1, product: "Osmium Gamepad")
        if let device = HIDVirtualDevice(properties: properties) {
          await device.activate(delegate: delegate)
          if Task.isCancelled { return }
          devices[index] = device
        }
      }
      while let report = pending.removeValue(forKey: index), let device = devices[index] {
        try? await device.dispatchInputReport(data: report, timestamp: SuspendingClock.now)
        if Task.isCancelled { return }
      }
      tasks[index] = nil
    }
  }

  func reset() {
    for task in tasks.values { task.cancel() }
    tasks.removeAll()
    pending.removeAll()
    devices.removeAll()
  }
}

private final class VideoPresentationTexture: NSObject, FlutterTexture {
  private let lock = NSLock()
  private var buffer: CVPixelBuffer?

  func update(_ newBuffer: CVPixelBuffer) {
    lock.lock()
    buffer = newBuffer
    lock.unlock()
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    return buffer.map { Unmanaged.passRetained($0) }
  }
}

private final class VideoTexture: NSObject {
  private typealias Create = @convention(c) (UnsafeMutableRawPointer, @convention(c) (UnsafeMutableRawPointer?) -> Void) -> Int64
  private typealias Destroy = @convention(c) (Int64) -> Void
  private typealias Copy = @convention(c) (Int64) -> UnsafeMutableRawPointer?

  private let registry: FlutterTextureRegistry
  private let engine: UnsafeMutableRawPointer
  private let destroy: Destroy
  private let copy: Copy
  private let frameLock = NSLock()
  private var framePending = false
  // Each presentation keeps its own texture, so changing Flutter's aspect
  // ratio and texture ID together cannot stretch the previous screen.
  private var presentation = VideoPresentationTexture()
  private var presentationId: Int64 = 0
  private var presentationGeneration: Int64 = 0
  private var displayedSize: CGSize?
  private var retired: [Int64: (generation: Int64, texture: VideoPresentationTexture)] = [:]
  private var pending: (geometry: Int64, size: CGSize, buffer: CVPixelBuffer)?
  private var generation: Int64 = 0
  var onGeometry: (([String: Any]) -> Void)?
  private(set) var textureId: Int64 = 0
  private(set) var surfaceId: Int64 = 0

  init?(registry: FlutterTextureRegistry) {
    guard let url = Bundle.main.privateFrameworksURL?.appendingPathComponent("libosmium_mac_engine.dylib"),
          let engine = dlopen(url.path, RTLD_NOW | RTLD_LOCAL) else { return nil }
    guard let make = dlsym(engine, "OsmiumMac_CreateFrameSink"),
          let drop = dlsym(engine, "OsmiumMac_DestroyFrameSink"),
          let read = dlsym(engine, "OsmiumMac_CopyPixelBuffer") else {
      dlclose(engine)
      return nil
    }
    self.registry = registry
    self.engine = engine
    destroy = unsafeBitCast(drop, to: Destroy.self)
    copy = unsafeBitCast(read, to: Copy.self)
    super.init()
    surfaceId = unsafeBitCast(make, to: Create.self)(Unmanaged.passUnretained(self).toOpaque()) { ctx in
      if let ctx { Unmanaged<VideoTexture>.fromOpaque(ctx).takeUnretainedValue().frameReady() }
    }
    presentationId = registry.register(presentation)
    textureId = presentationId
    if textureId == 0 { close(); return nil }
  }

  private func frameReady() {
    frameLock.lock()
    if framePending { frameLock.unlock(); return }
    framePending = true
    frameLock.unlock()
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.frameLock.lock()
      self.framePending = false
      self.frameLock.unlock()
      guard self.textureId != 0, let raw = self.copy(self.surfaceId) else { return }
      self.stage(Unmanaged<CVPixelBuffer>.fromOpaque(raw).takeRetainedValue())
    }
  }

  private func stage(_ buffer: CVPixelBuffer) {
    let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
    if let waiting = pending, waiting.size == size {
      pending = (waiting.geometry, size, buffer)
    } else if pending == nil, displayedSize == size {
      publish(buffer, size: size)
    } else {
      generation += 1
      pending = (generation, size, buffer)
      announceGeometry()
    }
  }

  func announceGeometry() {
    guard let pending else { return }
    onGeometry?([
      "kind": "video_geometry", "textureId": textureId, "generation": pending.geometry,
      "width": Int(pending.size.width), "height": Int(pending.size.height),
    ])
  }

  func presentGeometry(_ generation: Int64) -> (id: Int64, size: CGSize)? {
    // A retry can follow a lost reply after the texture was already committed.
    if pending == nil, presentationGeneration == generation, let displayedSize {
      return (presentationId, displayedSize)
    }
    guard let waiting = pending, waiting.geometry == generation else { return nil }
    if let displayedSize, displayedSize != waiting.size {
      let next = VideoPresentationTexture()
      next.update(waiting.buffer)
      let id = registry.register(next)
      guard id != 0 else { return nil }
      retired[presentationId] = (presentationGeneration, presentation)
      presentation = next
      presentationId = id
    }
    pending = nil
    presentationGeneration = generation
    publish(waiting.buffer, size: waiting.size)
    return (presentationId, waiting.size)
  }

  func discardSupersededTextures(before generation: Int64) {
    let ids = retired.filter { $0.value.generation < generation }.map(\.key)
    for id in ids {
      registry.unregisterTexture(id)
      retired.removeValue(forKey: id)
    }
  }

  private func publish(_ buffer: CVPixelBuffer, size: CGSize) {
    displayedSize = size
    presentation.update(buffer)
    registry.textureFrameAvailable(presentationId)
  }

  func close() {
    textureId = 0
    if presentationId != 0 {
      registry.unregisterTexture(presentationId)
      presentationId = 0
    }
    for id in retired.keys { registry.unregisterTexture(id) }
    retired.removeAll()
    if surfaceId != 0 {
      destroy(surfaceId)
      surfaceId = 0
    }
    pending = nil
  }

  deinit { dlclose(engine) }
}

private func sessionWindowContentSize(videoPixels: CGSize, backingScale: CGFloat,
    available: CGSize, minimum: CGSize, toolbar: CGFloat) -> CGSize {
  let scale = max(1, backingScale)
  let video = CGSize(width: videoPixels.width / scale, height: videoPixels.height / scale)
  let factor = min(1, available.width / video.width, max(1, available.height - toolbar) / video.height)
  return CGSize(
    width: min(available.width, max(minimum.width, ceil(video.width * factor))),
    height: min(available.height, max(minimum.height, ceil(video.height * factor) + toolbar))
  )
}

private final class InputEvents: NSObject, FlutterStreamHandler {
  var sink: FlutterEventSink?
  var onChange: (() -> Void)?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    onChange?()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    onChange?()
    return nil
  }
}

private final class QuickLaunchApplication {
  let key: String
  private var owned: NSRunningApplication?
  private var stopped = false

  init(_ key: String) {
    self.key = key
  }

  func open(_ url: URL, result: @escaping FlutterResult) {
    let workspace = NSWorkspace.shared
    let existing = Set(workspace.runningApplications.map(\.processIdentifier))
    let target = url.resolvingSymlinksInPath().standardizedFileURL.path
    workspace.openApplication(at: url, configuration: .init()) { app, _ in
      DispatchQueue.main.async {
        guard let app, !app.isTerminated,
              app.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path == target else {
          result(nil)
          return
        }
        if !existing.contains(app.processIdentifier) && app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
          self.owned = app
        }
        self.waitForLaunch(app, result: result)
      }
    }
  }

  private func waitForLaunch(_ app: NSRunningApplication, result: @escaping FlutterResult) {
    if stopped || app.isTerminated {
      stop()
      result(nil)
    } else if app.isFinishedLaunching {
      result(app.processIdentifier)
    } else {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
        self.waitForLaunch(app, result: result)
      }
    }
  }

  func stop() {
    stopped = true
    guard let app = owned, !app.isTerminated else { return }
    owned = nil
    app.terminate()
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
      if !app.isTerminated { app.forceTerminate() }
    }
  }
}

final class OsmiumNativePlugin: NSObject, FlutterPlugin {
  private let appleLogin = OsmiumAppleLogin()
  private var quickLaunch: QuickLaunchApplication?
  private let registry: FlutterTextureRegistry
  private weak var window: NSWindow?
  private static weak var lastKeyWindow: NSWindow?
  private let events = InputEvents()
  private let clipboardFiles = FinderClipboardFiles()
  private var video: VideoTexture?
  private var mouseMonitor: Any?
  private var bottomEdgeMonitor: Any?
  private var systemKeyTap: CFMachPort?
  private var systemKeySource: CFRunLoopSource?
  private var interceptedKeys: [Int64: Int] = [:]
  private var sleepAssertion: IOPMAssertionID = 0
  private var gamepadTimer: Timer?
  private var hostGamepads: AnyObject?
  private static let remoteClipboardType = NSPasteboard.PasteboardType("com.osmium.clipboard.remote")
  private var pads: [GCController] = []
  private var lastStates: [Int: [String: Int]] = [:]
  // The main engine configures all session windows. Keep controller state per window.
  private static var swapFaceButtons = false
  private static var backgroundGamepad = false
  private var hostAttention = 0
  private var hostNotification: UUID?
  private weak var windowRegistrar: FlutterPluginRegistrar?
  private var initialSessionSize: NSSize?
  private var mainWindowFit: (before: NSRect, fitted: NSRect)?


  static func register(with registrar: FlutterPluginRegistrar) {
    register(with: registrar, window: NSApp.mainWindow)
  }

  @discardableResult
  static func register(with registrar: FlutterPluginRegistrar, window: NSWindow?) -> OsmiumNativePlugin {
    let plugin = OsmiumNativePlugin(registry: registrar.textures, window: window)
    OsmiumCrashDiagnostics.install(registrar.messenger)
    registrar.addMethodCallDelegate(plugin, channel: FlutterMethodChannel(
      name: "com.osmium.mac/native", binaryMessenger: registrar.messenger))
    plugin.windowRegistrar = registrar
    FlutterEventChannel(name: "com.osmium.mac/input_events", binaryMessenger: registrar.messenger)
      .setStreamHandler(plugin.events)
    FlutterEventChannel(name: "com.osmium.mac/clipboard_files", binaryMessenger: registrar.messenger)
      .setStreamHandler(plugin.clipboardFiles)
    return plugin
  }

  private init(registry: FlutterTextureRegistry, window: NSWindow?) {
    self.registry = registry
    self.window = window
    super.init()
    events.onChange = { [weak self] in
      self?.updateGamepadTimer()
      self?.video?.announceGeometry()
    }
    NotificationCenter.default.addObserver(self, selector: #selector(lostFocus),
      name: NSWindow.didResignKeyNotification, object: window)
    NotificationCenter.default.addObserver(self, selector: #selector(becameKey),
      name: NSWindow.didBecomeKeyNotification, object: window)
    NotificationCenter.default.addObserver(self, selector: #selector(clearHostAttention),
      name: NSApplication.didBecomeActiveNotification, object: NSApp)
    NotificationCenter.default.addObserver(self, selector: #selector(bossKeyHiddenChanged(_:)),
      name: .osmiumBossKeyHiddenChanged, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(stopQuickLaunch),
      name: NSApplication.willTerminateNotification, object: NSApp)
  }

  @objc private func stopQuickLaunch() {
    quickLaunch?.stop()
    quickLaunch = nil
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    let enabled = args["enabled"] as? Bool ?? false
    switch call.method {
    case "deviceKeyCreate", "deviceKeySign", "deviceKeyRemove":
      OsmiumDeviceKey.handle(call.method, args: args, result: result)
    case "appleLoginAvailable":
      result(OsmiumAppleLogin.isAvailable)
    case "appleLogin":
      appleLogin.start(args, window: window ?? NSApp.keyWindow, result: result)
    case "createSurface":
      video?.close()
      video = VideoTexture(registry: registry)
      video?.onGeometry = { [weak self] geometry in self?.events.sink?(geometry) }
      result(video.map { ["textureId": $0.textureId, "surfaceHandleId": $0.surfaceId] })
    case "presentVideoGeometry":
      guard let textureId = args["textureId"] as? Int64, video?.textureId == textureId,
            let generation = args["generation"] as? Int64,
            let presentation = video?.presentGeometry(generation)
      else { result(nil); return }
      if let toolbar = args["fitToolbarHeight"] as? Double {
        fitSessionWindow(videoPixels: presentation.size, toolbar: toolbar)
      }
      result(presentation.id)
    case "discardSupersededVideoTextures":
      if let textureId = args["textureId"] as? Int64, video?.textureId == textureId,
         let generation = args["generation"] as? Int64 {
        video?.discardSupersededTextures(before: generation)
      }
      result(nil)
    case "rebindSurface": result(video?.surfaceId ?? 0)
    case "destroySurface":
      video?.close()
      video = nil
      if let fit = mainWindowFit, let window = windowRegistrar?.view?.window,
         window.frame == fit.fitted, !window.styleMask.contains(.fullScreen) {
        window.setFrame(fit.before, display: true)
      }
      mainWindowFit = nil
      result(nil)
    case "setPointerCapture": result(setPointerCapture(enabled))
    case "setSystemKeyCapture": result(setSystemKeyCapture(enabled))
    case "isAccessibilityTrusted":
      if args["prompt"] as? Bool == true {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        result(AXIsProcessTrustedWithOptions(options as CFDictionary))
      } else { result(AXIsProcessTrusted()) }
    case "openFileTransferWindow":
      guard let port = args["port"] as? String, !port.isEmpty,
            let title = args["title"] as? String,
            let delegate = NSApp.delegate as? AppDelegate else {
        result(false)
        return
      }
      delegate.openFileTransferWindow(port: port, title: title, result: result)
    case "chooseStandaloneFileDirectory":
      guard let window = (NSApp.delegate as? AppDelegate)?.mainFlutterWindow ?? NSApp.keyWindow,
            window.attachedSheet == nil else {
        result(FlutterError(code: "WINDOW_UNAVAILABLE", message: nil, details: nil))
        return
      }
      let panel = NSOpenPanel()
      panel.title = AppDelegate.english ? "Allow devices on this account to access this folder" : "允许同账号设备访问此目录"
      panel.prompt = AppDelegate.english ? "Allow" : "授权"
      panel.canChooseDirectories = true
      panel.canChooseFiles = false
      panel.allowsMultipleSelection = false
      if let directory = args["initialDirectory"] as? String {
        panel.directoryURL = URL(fileURLWithPath: directory, isDirectory: true)
      }
      panel.beginSheetModal(for: window) { response in
        result(response == .OK ? panel.url?.path : nil)
      }
    case "mountedFileVolumes":
      result(FileTransferWindow.mountedVolumes())
    case "openSessionWindow":
      guard window is MainFlutterWindow, let delegate = NSApp.delegate as? AppDelegate,
            let name = args["port"] as? String, let title = args["title"] as? String else {
        result(false)
        return
      }
      delegate.openSessionWindow(port: name, title: title, result: result)
    case "beginSessionWindow":
      // Dedicated windows already recorded their size before being shown.
      if window is MainFlutterWindow { prepareSessionWindow() }
      result(window?.styleMask.contains(.fullScreen) ?? false)
    case "setFullScreen":
      if let window, window.styleMask.contains(.fullScreen) != enabled {
        window.toggleFullScreen(nil)
      }
      result(nil)
    case "setPreventSleep": setPreventSleep(enabled); result(nil)
    case "getComputerName": result(Host.current().localizedName ?? ProcessInfo.processInfo.hostName)
    case "showMainWindow":
      (NSApp.delegate as? AppDelegate)?.showWindow()
      result(nil)
    case "dismissMessageNotification":
      if let id = args["id"] as? NSNumber {
        let center = UNUserNotificationCenter.current()
        let identifiers = ["osmium.message.\(id)"]
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
      }
      result(nil)
    case "postMessageNotification":
      if let id = args["id"] as? NSNumber, let title = args["title"] as? String,
          let preview = args["preview"] as? String {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { granted, _ in
          guard granted else { return }
          let content = UNMutableNotificationContent()
          content.title = title
          content.body = preview
          center.add(UNNotificationRequest(identifier: "osmium.message.\(id)", content: content, trigger: nil))
        }
      }
      result(nil)
    case "hostSessionStarted":
      (NSApp.delegate as? AppDelegate)?.setHostWindowLocked(args["lockWindow"] as? Bool == true)
      if args["dockAttention"] as? Bool == true && !NSApp.isActive {
        hostAttention = NSApp.requestUserAttention(.criticalRequest)
      }
      if args["notify"] as? Bool == true {
        postHostNotification(args["controllerName"] as? String ?? "")
      }
      result(nil)
    case "hostSessionEnded":
      clearHostAttention()
      hostNotification = nil
      (NSApp.delegate as? AppDelegate)?.setHostWindowLocked(false)
      result(nil)
    case "choosePrivacyWallpaper":
      let panel = NSOpenPanel()
      panel.allowedContentTypes = [.jpeg, .png, .bmp]
      panel.canChooseDirectories = false
      panel.begin { response in
        guard response == .OK, let url = panel.url else { result(nil); return }
        DispatchQueue.global(qos: .userInitiated).async {
          let imported = Self.importPrivacyWallpaper(url)
          DispatchQueue.main.async { result(imported) }
        }
      }
    case "privacyWallpaperPath":
      let url = Self.privacyWallpaperURL()
      result(url.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0.path : nil })
    case "desktopWallpaperPath":
      result(NSScreen.main.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }?.path)
    case "desktopWallpaperPreview":
      let urls = NSScreen.screens.compactMap { NSWorkspace.shared.desktopImageURL(for: $0) }
      DispatchQueue.global(qos: .utility).async {
        let preview = urls.lazy.compactMap(Self.desktopWallpaperPreview).first
        DispatchQueue.main.async { result(preview.map { FlutterStandardTypedData(bytes: $0) }) }
      }
    case "systemProxyForUrl":
      guard let raw = args["url"] as? String, let url = URL(string: raw),
            let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue(),
            let choices = CFNetworkCopyProxiesForURL(url as CFURL, settings).takeRetainedValue() as? [[String: Any]]
      else { result(nil); return }
      for choice in choices {
        let type = choice[kCFProxyTypeKey as String] as? String
        if type == kCFProxyTypeNone as String { break }
        guard type == kCFProxyTypeHTTP as String || type == kCFProxyTypeHTTPS as String,
              let host = choice[kCFProxyHostNameKey as String] as? String,
              let port = choice[kCFProxyPortNumberKey as String] as? Int,
              !host.isEmpty, (1...65535).contains(port) else { continue }
        result("PROXY \(host):\(port)")
        return
      }
      result(nil)
    case "hostGamepadReports":
      if #available(macOS 15.0, *), let reports = args["reports"] as? [FlutterStandardTypedData] {
        Task { @MainActor in
          let gamepads = self.hostGamepads as? HostGamepads ?? HostGamepads()
          self.hostGamepads = gamepads
          if reports.isEmpty { gamepads.reset() }
          for report in reports { gamepads.update(report.data) }
          result(nil)
        }
      } else { result(nil) }
    case "supportsHostAudio":
      if #available(macOS 13.0, *) { result(true) } else { result(false) }
    case "clipboardFilePasteAvailable":
      Task { @MainActor in result(await clipboardFiles.isAvailable()) }
    case "openClipboardFileProviderSettings":
      if #available(macOS 13.0, *), let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
        NSWorkspace.shared.open(url)
      }
      result(nil)
    case "publishClipboardFileOffer":
      Task { @MainActor in clipboardFiles.publish(args, result: result) }
    case "withdrawClipboardFileOffer":
      Task { @MainActor in
        clipboardFiles.withdraw(args)
        result(nil)
      }
    case "claimClipboardFilePaste":
      result(clipboardFiles.claim(args))
    case "appendClipboardFilePaste":
      Task { @MainActor in clipboardFiles.append(args, result: result) }
    case "completeClipboardFilePaste":
      Task { @MainActor in clipboardFiles.complete(args, result: result) }
    case "readSessionClipboard":
      let board = NSPasteboard.general
      let revision = board.changeCount
      var snapshot: [String: Any] = ["revision": revision]
      let manual = args["manual"] as? Bool == true
      guard board.availableType(from: [Self.remoteClipboardType]) == nil,
            (args["expectedRevision"] as? Int).map({ $0 == revision }) ?? true,
            manual || ((args["previousRevision"] as? Int).map { $0 != revision } ?? false)
      else { result(snapshot); return }
      let includeFiles = args["includeFiles"] as? Bool == true
      let includeFormats = args["includeTextAndImage"] as? Bool == true
      if board.availableType(from: [.fileURL]) != nil {
        if includeFiles,
           let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
          snapshot["paths"] = urls.map(\.path)
        }
      } else if includeFormats, let item = board.pasteboardItems?.first {
        let limit = min(args["maxBytes"] as? Int ?? NativeClipboardFormat.maxBytes, NativeClipboardFormat.maxBytes)
        let copy = NativeClipboardFormat.Snapshot(item.types.map(\.rawValue), limit: limit)
        Task { @MainActor in
          let retry = ["revision": revision, "retry": true] as [String: Any]
          for type in copy.types where copy.shouldRead(type) {
            guard board.changeCount == revision, let data = item.data(forType: .init(type.identifier)) else {
              result(retry); return
            }
            let accepted = type.isTIFF
                ? await Task.detached { copy.append(type, data) }.value
                : copy.append(type, data)
            guard board.changeCount == revision else { result(retry); return }
            guard accepted else { result(["revision": revision, "tooLarge": true]); return }
          }
          result(board.changeCount == revision ? copy.result(revision: revision) ?? snapshot : retry)
        }
        return
      }
      if snapshot.count == 1 && includeFiles && board.availableType(from: [.fileURL]) != nil {
        snapshot["retry"] = true
      }
      result(board.changeCount == revision ? snapshot : ["revision": revision, "retry": true])
    case "clearSessionClipboard":
      let board = NSPasteboard.general
      let revision = board.changeCount
      if let id = (args["sourceUuid"] as? FlutterStandardTypedData)?.data, id.count == 16,
         let marker = board.data(forType: Self.remoteClipboardType), marker.count == 32,
         marker.subdata(in: 8..<24) == id, board.changeCount == revision {
        board.clearContents()
      }
      result(nil)
    case "writeSessionClipboard":
      let items: [NSPasteboardItem]
      switch args["value"] {
      case let value as [String: Any]:
        guard let formats = NativeClipboardFormat.writableRepresentations(value["formats"]),
              let stamp = (args["stamp"] as? FlutterStandardTypedData)?.data, stamp.count == 32
        else { result(0); return }
        let item = NSPasteboardItem()
        guard item.setData(stamp, forType: Self.remoteClipboardType),
              formats.allSatisfy({ item.setData($0.value, forType: .init($0.key)) })
        else { result(0); return }
        items = [item]
      case let paths as [String] where !paths.isEmpty:
        items = paths.compactMap { path in
          let item = NSPasteboardItem()
          guard item.setString(URL(fileURLWithPath: path).absoluteString, forType: .fileURL),
                item.setData(Data([1]), forType: Self.remoteClipboardType) else { return nil }
          return item
        }
        guard items.count == paths.count else { result(0); return }
      default:
        result(0)
        return
      }
      let board = NSPasteboard.general
      if let expected = args["expectedRevision"] as? Int {
        guard board.changeCount == expected else { result(2); return }
      } else if !(args["value"] is [String]) {
        result(0)
        return
      }
      board.clearContents()
      let written = board.writeObjects(items)
      result(written ? 1 : 0)
    case "launchApplication":
      guard let path = args["path"] as? String, path.hasPrefix("/"),
            path.lowercased().hasSuffix(".app") else { result(nil); return }
      let url = URL(fileURLWithPath: path, isDirectory: true)
      if let key = args["launchKey"] as? String {
        guard quickLaunch == nil, !key.isEmpty else { result(nil); return }
        let launch = QuickLaunchApplication(key)
        quickLaunch = launch
        launch.open(url, result: result)
      } else {
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { app, _ in
          DispatchQueue.main.async { result(app?.processIdentifier) }
        }
      }
    case "endQuickLaunch":
      if let key = args["launchKey"] as? String, quickLaunch?.key == key { stopQuickLaunch() }
      result(nil)
    case "ethernetWakeAddresses":
      guard let store = SCDynamicStoreCreate(nil, "Osmium" as CFString, nil, nil) else {
        result(nil)
        return
      }
      var macs: [String] = []
      var broadcasts: [String] = []
      for interface in SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? [] {
        guard SCNetworkInterfaceGetInterfaceType(interface) as String? == kSCNetworkInterfaceTypeEthernet as String,
              let name = SCNetworkInterfaceGetBSDName(interface) as String?,
              let mac = SCNetworkInterfaceGetHardwareAddressString(interface) as String?,
              let ipv4 = SCDynamicStoreCopyValue(store, "State:/Network/Interface/\(name)/IPv4" as CFString)
                as? [String: Any],
              let addresses = ipv4["Addresses"] as? [String], !addresses.isEmpty else { continue }
        macs.append(mac)
        for (address, mask) in zip(addresses, ipv4["SubnetMasks"] as? [String] ?? []) {
          var ip = in_addr(), subnet = in_addr()
          guard inet_pton(AF_INET, address, &ip) == 1, inet_pton(AF_INET, mask, &subnet) == 1,
                subnet.s_addr != 0, (~UInt32(bigEndian: subnet.s_addr)) > 1 else { continue }
          var broadcast = in_addr(s_addr: ip.s_addr | ~subnet.s_addr)
          var bytes = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
          if inet_ntop(AF_INET, &broadcast, &bytes, socklen_t(INET_ADDRSTRLEN)) != nil {
            broadcasts.append(String(cString: bytes))
          }
        }
      }
      result(["macs": macs, "broadcasts": broadcasts])
    case "setEnglish":
      (NSApp.delegate as? AppDelegate)?.setEnglish(enabled)
      result(nil)
    case "desktopOptions":
      var options = ["menuBar": (NSApp.delegate as? AppDelegate)?.keepsMenuBarItem == true]
      if #available(macOS 13.0, *) {
        let status = SMAppService.mainApp.status
        options["login"] = status == .enabled || status == .requiresApproval
        options["loginRequiresApproval"] = status == .requiresApproval
      }
      result(options)
    case "setMenuBarEnabled":
      guard let delegate = NSApp.delegate as? AppDelegate else { result(false); return }
      delegate.setMenuBarEnabled(enabled)
      result(true)
    case "setLaunchAtLogin":
      guard #available(macOS 13.0, *) else { result(false); return }
      do {
        let service = SMAppService.mainApp
        if enabled {
          try service.register()
        } else {
          try service.unregister()
        }
        result(true)
      } catch { result(false) }
    case "openLoginItemsSettings":
      if #available(macOS 13.0, *) { SMAppService.openSystemSettingsLoginItems() }
      result(nil)
    case "systemServiceStatus":
      result(Self.systemServiceStatusPayload())
    case "installSystemService":
      guard let loginPlist = args["loginWindowPlist"] as? String, !loginPlist.isEmpty,
            let aquaPlist = args["aquaAgentPlist"] as? String, !aquaPlist.isEmpty else {
        result(["ok": false, "code": "invalid_args", "message": "Missing LaunchAgent plist payload."])
        return
      }
      let snapshotJson = args["snapshotJson"] as? String
      Self.installSystemService(
        loginWindowPlist: loginPlist,
        aquaAgentPlist: aquaPlist,
        snapshotJson: snapshotJson
      ) { payload in
        DispatchQueue.main.async { result(payload) }
      }
    case "uninstallSystemService":
      Self.uninstallSystemService { payload in
        DispatchQueue.main.async { result(payload) }
      }
    case "requestPowerAuthorization":
      result(runSystemEvents("get name"))
    case "requestSystemSignOut":
      result(runSystemEvents("log out"))
    case "performPowerAction":
      switch args["action"] as? String {
      case "restart": _ = runSystemEvents("restart")
      case "shutdown": _ = runSystemEvents("shut down")
      default: break
      }
      result(nil)
    case "hostDisplays":
      let displayKey = NSDeviceDescriptionKey("NSScreenNumber")
      let primary = CGMainDisplayID()
      let displays = NSScreen.screens.compactMap { screen -> (CGDirectDisplayID, String)? in
        guard let id = screen.deviceDescription[displayKey] as? NSNumber else { return nil }
        return (id.uint32Value, screen.localizedName)
      }.sorted { lhs, rhs in
        if lhs.0 == rhs.0 { return false }
        if lhs.0 == primary || rhs.0 == primary { return lhs.0 == primary }
        let a = CGDisplayBounds(lhs.0).origin, b = CGDisplayBounds(rhs.0).origin
        if a.x != b.x { return a.x < b.x }
        if a.y != b.y { return a.y < b.y }
        return lhs.0 < rhs.0
      }
      let keys = OsmiumDisplayKeys(displays.map { NSNumber(value: $0.0) })
      result(displays.indices.map { i -> [String: Any] in
        let (id, label) = displays[i]
        let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue()
        let legacy = uuid.map { CFUUIDCreateString(nil, $0) as String } ?? ""
        return ["label": label, "displayKey": keys[i], "displayUUID": legacy, "displayID": Int(id)]
      })
    case "hostPermissionStatus":
      result([
        "supported": supportsRemoteHost,
        "screen": hasHostScreenAccess(request: false),
        "input": hasHostInputAccess(request: false),
        "microphone": AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
      ])
    case "openHostPermissionSettings":
      let panes = [
        "screen": "Privacy_ScreenCapture",
        "input": "Privacy_Accessibility",
        "microphone": "Privacy_Microphone",
      ]
      guard let key = args["permission"] as? String, let pane = panes[key],
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else {
        result(false); return
      }
      // Register the app with TCC before opening the pane. Without an actual
      // request macOS never lists the app, so the user cannot grant it there.
      switch key {
      case "screen", "input":
        let hasAccess = key == "screen" ? hasHostScreenAccess(request:) : hasHostInputAccess(request:)
        let newlyGranted = !hasAccess(false) && hasAccess(true)
        result(newlyGranted || NSWorkspace.shared.open(url))
      case "microphone":
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
          AVCaptureDevice.requestAccess(for: .audio) { granted in
            DispatchQueue.main.async { result(granted ? true : NSWorkspace.shared.open(url)) }
          }
        } else {
          result(NSWorkspace.shared.open(url))
        }
      default: result(false)
      }
    case "hostPermissions":
      guard supportsRemoteHost else { result("unsupported"); return }
      let request = args["request"] as? Bool ?? false
      let input = args["input"] as? Bool ?? true
      if !hasHostScreenAccess(request: request) {
        result("screen")
      } else if input && !hasHostInputAccess(request: request) {
        result("input")
      } else { result("ready") }
    case "requestMicrophonePermission":
      AVCaptureDevice.requestAccess(for: .audio) { granted in DispatchQueue.main.async { result(granted) } }
    case "getAppVersion":
      let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
      if let version, let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
         let build = Int(raw), build > 0 {
        result("\(version)+\(build)")
      } else {
        result(version)
      }
    case "openExternalUrl":
      guard let text = args["url"] as? String, let url = URL(string: text),
            url.scheme == "https", url.host != nil, url.user == nil else { result(false); return }
      result(NSWorkspace.shared.open(url))
    case "revealInFinder":
      if let path = args["path"] as? String { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
      result(nil)
    case "compressAvatar":
      guard let data = (args["bytes"] as? FlutterStandardTypedData)?.data else { result(nil); return }
      DispatchQueue.global(qos: .userInitiated).async {
        let avatar = Self.compressAvatar(data)
        DispatchQueue.main.async { result(avatar) }
      }
    case "listGamepads":
      syncControllers()
      result(pads.enumerated().map { ["index": $0.offset, "name": $0.element.vendorName ?? $0.element.productCategory,
                                      "vendor": $0.element.productCategory, "profile": gamepadProfile($0.element)] })
    case "openDisplaySettings":
      let modern = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")
      let legacy = URL(string: "x-apple.systempreferences:com.apple.preference.displays")
      let opened = (modern.map { NSWorkspace.shared.open($0) } ?? false) ||
        (legacy.map { NSWorkspace.shared.open($0) } ?? false)
      result(opened)
    case "configureGamepad":
      Self.swapFaceButtons = args["swapFaceButtons"] as? Bool ?? false
      Self.backgroundGamepad = args["background"] as? Bool ?? false
      GCController.shouldMonitorBackgroundEvents = Self.backgroundGamepad
      result(nil)
    case "setBossKey":
      guard let modifiers = args["modifiers"] as? Int,
            let keyCode = args["keyCode"] as? Int,
            let delegate = NSApp.delegate as? AppDelegate else {
        result(false)
        return
      }
      result(delegate.setBossKey(modifiers: modifiers, keyCode: keyCode))
    case "toggleBossKey":
      (NSApp.delegate as? AppDelegate)?.toggleBossKey()
      result(nil)
    default: result(FlutterMethodNotImplemented)
    }
  }

  func prepareSessionWindow() {
    initialSessionSize = window?.frame.size
  }

  private func fitSessionWindow(videoPixels: CGSize, toolbar: CGFloat) {
    // Only auto-fit once. A resize during connection takes precedence, including on retry.
    let initialSize = initialSessionSize
    initialSessionSize = nil
    guard (0...100).contains(toolbar),
          let window = windowRegistrar?.view?.window, let screen = window.screen,
          window.frame.size == initialSize, !window.inLiveResize,
          !window.styleMask.contains(.fullScreen), !window.isZoomed
    else { return }
    let visible = screen.visibleFrame
    let frame = window.frame
    let available = window.contentRect(forFrameRect: visible).size
    let content = sessionWindowContentSize(
      videoPixels: videoPixels, backingScale: window.backingScaleFactor,
      available: available, minimum: window.contentMinSize, toolbar: toolbar)

    var fitted = window.frameRect(forContentRect: CGRect(origin: .zero, size: content))
    fitted.origin.x = min(max(visible.minX, frame.midX - fitted.width / 2), visible.maxX - fitted.width)
    fitted.origin.y = min(max(visible.minY, frame.midY - fitted.height / 2), visible.maxY - fitted.height)
    window.setFrame(fitted, display: true)
    if window is MainFlutterWindow {
      mainWindowFit = (frame, window.frame)
    }
  }

  private static func privacyWallpaperURL() -> URL? {
    guard let identifier = Bundle.main.bundleIdentifier,
          let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    else { return nil }
    return support.appendingPathComponent(identifier, isDirectory: true)
      .appendingPathComponent("privacy-wallpaper.jpg")
  }

  private static func importPrivacyWallpaper(_ url: URL) -> Bool {
    guard let file = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
          file.isRegularFile == true, let size = file.fileSize, size > 0, size <= 64 * 1024 * 1024,
          let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
          ] as CFDictionary), let target = privacyWallpaperURL() else { return false }
    let data = NSMutableData()
    guard let output = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil)
    else { return false }
    CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
    guard CGImageDestinationFinalize(output) else { return false }
    do {
      try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      try (data as Data).write(to: target, options: .atomic)
      return true
    } catch {
      return false
    }
  }

  private static func desktopWallpaperPreview(_ wallpaperURL: URL) -> Data? {
    let url = wallpaperURL.resolvingSymlinksInPath()
    guard let file = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
          file.isRegularFile == true, let size = file.fileSize, size > 0, size <= 64 * 1024 * 1024,
          let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1440,
          ] as CFDictionary)
    else { return nil }
    for quality in [0.80, 0.62, 0.44] {
      let data = NSMutableData()
      guard let writer = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
      else { return nil }
      CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
      if CGImageDestinationFinalize(writer), data.length <= 512 * 1024 {
        return data as Data
      }
    }
    return nil
  }

  private static func compressAvatar(_ data: Data) -> String? {
    guard data.count <= 20 * 1024 * 1024,
          let source = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
          ] as CFDictionary),
          let context = CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    let size = CGFloat(128)
    let scale = size / CGFloat(min(image.width, image.height))
    let width = CGFloat(image.width) * scale
    let height = CGFloat(image.height) * scale
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: (size - width) / 2, y: (size - height) / 2, width: width, height: height))
    guard let square = context.makeImage() else { return nil }
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, square, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
    guard CGImageDestinationFinalize(dest), out.length <= 48 * 1024 else { return nil }
    return "data:image/jpeg;base64," + out.base64EncodedString()
  }

  // Some macOS versions still reveal the Dock under sustained edge pressure
  // with .hideDock. Keep only the local cursor off that edge. Flutter receives
  // the original event, including button state and relative motion.
  func setFullscreenEdgeGuard(_ enabled: Bool) {
    if let monitor = bottomEdgeMonitor {
      NSEvent.removeMonitor(monitor)
      bottomEdgeMonitor = nil
    }
    guard enabled else { return }
    bottomEdgeMonitor = NSEvent.addLocalMonitorForEvents(matching: [
      .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged
    ]) { [weak self] event in
      guard let self, self.mouseMonitor == nil, NSApp.isActive,
            let window = self.window, window.isKeyWindow, event.window === window,
            window.styleMask.contains(.fullScreen), let screen = window.screen else { return event }
      let frame = screen.frame
      // Use the live location so queued motion cannot pull the cursor back
      // after it has moved away or crossed to another display.
      let point = NSEvent.mouseLocation
      let limit = frame.minY + 4  // logical points, see remotePointerY in Dart
      guard point.y < limit, frame.contains(point),
            let primary = NSScreen.screens.first else { return event }
      // AppKit uses a bottom-left origin; Quartz uses the primary display's top left.
      CGWarpMouseCursorPosition(CGPoint(x: point.x, y: primary.frame.maxY - limit))
      return event
    }
  }

  private func setPointerCapture(_ enabled: Bool) -> Bool {
    if !enabled {
      guard let monitor = mouseMonitor else { return false }
      NSEvent.removeMonitor(monitor)
      mouseMonitor = nil
      CGAssociateMouseAndMouseCursorPosition(1)
      NSCursor.unhide()
      return false
    }
    if mouseMonitor != nil { return true }
    guard let window, window.isKeyWindow,
          CGAssociateMouseAndMouseCursorPosition(0) == .success else { return false }
    NSCursor.hide()
    mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [
      .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .keyDown
    ]) { [weak self] event in
      guard let self, self.window?.isKeyWindow == true else { return event }
      if event.type == .keyDown {
        if event.keyCode == 53 { self.lostFocus(); return nil }  // Escape
        return event
      }
      self.events.sink?(["kind": "pointer_delta", "dx": event.deltaX, "dy": event.deltaY])
      return event  // Flutter still receives mouse buttons and wheel separately.
    }
    if mouseMonitor == nil {
      CGAssociateMouseAndMouseCursorPosition(1)
      NSCursor.unhide()
    }
    return mouseMonitor != nil
  }

  private func releaseSystemKeys() {
    for usage in interceptedKeys.values {
      events.sink?(["kind": "system_key", "usage": usage, "isDown": false])
    }
    interceptedKeys.removeAll()
  }

  private var supportsRemoteHost: Bool {
    if #available(macOS 12.3, *) { return true }
    return false
  }

  private func hasHostScreenAccess(request: Bool) -> Bool {
    if request { _ = CGRequestScreenCaptureAccess() }
    return CGPreflightScreenCaptureAccess()
  }

  private func hasHostInputAccess(request: Bool) -> Bool {
    if request {
      let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
      _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
    return AXIsProcessTrusted() || CGPreflightPostEventAccess()
  }

  private func setSystemKeyCapture(_ enabled: Bool) -> Bool {
    if !enabled {
      releaseSystemKeys()
      if let source = systemKeySource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
      if let tap = systemKeyTap { CFMachPortInvalidate(tap) }
      systemKeySource = nil
      systemKeyTap = nil
      return false
    }
    if systemKeyTap != nil { return true }
    guard AXIsProcessTrusted() else { return false }
    let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue) | (CGEventMask(1) << CGEventType.keyUp.rawValue)
    guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
      options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
        guard let context else { return Unmanaged.passUnretained(event) }
        let plugin = Unmanaged<OsmiumNativePlugin>.fromOpaque(context).takeUnretainedValue()
        return plugin.interceptSystemKey(type, event) ? nil : Unmanaged.passUnretained(event)
      }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
      let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return false }
    systemKeyTap = tap
    systemKeySource = source
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    return true
  }

  private func interceptSystemKey(_ type: CGEventType, _ event: CGEvent) -> Bool {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      releaseSystemKeys()
      if let tap = systemKeyTap, AXIsProcessTrusted() { CGEvent.tapEnable(tap: tap, enable: true) }
      return false
    }
    guard NSApp.isActive, window?.isKeyWindow == true, let sink = events.sink else { return false }
    let key = event.getIntegerValueField(.keyboardEventKeycode)
    if type == .keyUp {
      guard let usage = interceptedKeys.removeValue(forKey: key) else { return false }
      sink(["kind": "system_key", "usage": usage, "isDown": false])
      return true
    }
    guard type == .keyDown else { return false }
    if interceptedKeys[key] != nil { return true }
    let usage: Int
    switch key {
    case 48 where event.flags.contains(.maskCommand): usage = 0x2B // Tab
    case 49 where event.flags.contains(.maskCommand): usage = 0x2C // Space
    case 126 where event.flags.contains(.maskControl): usage = 0x52 // Up
    case 125 where event.flags.contains(.maskControl): usage = 0x51 // Down
    case 123 where event.flags.contains(.maskControl): usage = 0x50 // Left
    case 124 where event.flags.contains(.maskControl): usage = 0x4F // Right
    default: return false
    }
    interceptedKeys[key] = usage
    sink(["kind": "system_key", "usage": usage, "isDown": true])
    return true
  }

  @objc private func clearHostAttention() {
    guard hostAttention != 0 else { return }
    NSApp.cancelUserAttentionRequest(hostAttention)
    hostAttention = 0
  }

  private func postHostNotification(_ peer: String) {
    let id = UUID()
    hostNotification = id
    let center = UNUserNotificationCenter.current()
    center.requestAuthorization(options: [.alert]) { [weak self] granted, _ in
      guard granted else { return }
      DispatchQueue.main.async {
        guard self?.hostNotification == id else { return }
        let content = UNMutableNotificationContent()
        content.title = AppDelegate.english ? "Incoming remote connection" : "收到远程控制连接"
        content.body = AppDelegate.english ? "\(peer) connected to this Mac." : "\(peer) 已连接到此 Mac。"
        center.add(UNNotificationRequest(identifier: id.uuidString, content: content, trigger: nil),
          withCompletionHandler: nil)
      }
    }
  }

  @objc private func becameKey() {
    Self.lastKeyWindow = window
  }

  @objc private func bossKeyHiddenChanged(_ note: Notification) {
    let hidden = note.userInfo?["hidden"] as? Bool ?? false
    if hidden {
      lostFocus()
    }
    events.sink?(["kind": "boss_key", "hidden": hidden])
  }

  @objc private func lostFocus() {
    releaseSystemKeys()
    if mouseMonitor != nil {
      _ = setPointerCapture(false)
      events.sink?(["kind": "pointer_capture_lost"])
    }
  }

  func closeSessionResources() {
    setFullscreenEdgeGuard(false)
    lostFocus()
    _ = setSystemKeyCapture(false)
    setPreventSleep(false)
    gamepadTimer?.invalidate()
    gamepadTimer = nil
    video?.close()
    video = nil
  }

  private func runSystemEvents(_ command: String) -> Bool {
    var error: NSDictionary?
    let script = NSAppleScript(source: "tell application \"System Events\" to \(command)")
    return script?.executeAndReturnError(&error) != nil && error == nil
  }

  private static let systemServiceLoginWindowLabel = "com.osmium.osmiumMac.loginwindow"
  private static let systemServiceAquaAgentLabel = "com.osmium.osmiumMac.agent"
  private static let systemServiceLaunchAgentsDir = "/Library/LaunchAgents"
  private static let systemServiceLoginWindowPlistPath =
    "/Library/LaunchAgents/com.osmium.osmiumMac.loginwindow.plist"
  private static let systemServiceAquaAgentPlistPath =
    "/Library/LaunchAgents/com.osmium.osmiumMac.agent.plist"
  private static let systemServiceSupportDir = "/Library/Application Support/Osmium"
  private static let systemServiceSnapshotPath =
    "/Library/Application Support/Osmium/unattended-host.json"

  private static func isPermanentAppBundlePath(_ path: String) -> Bool {
    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    if trimmed.contains("AppTranslocation") ||
       trimmed.hasPrefix("/Volumes/") ||
       trimmed.hasPrefix("/private/var/folders/") ||
       trimmed.hasPrefix("/var/folders/") {
      return false
    }
    return trimmed.hasPrefix("/Applications/") && trimmed.hasSuffix(".app")
  }

  private static func executablePathFromPlist(at path: String) -> String? {
    guard let dict = NSDictionary(contentsOfFile: path) as? [String: Any],
          let args = dict["ProgramArguments"] as? [String],
          let first = args.first, !first.isEmpty else {
      return nil
    }
    return first
  }

  private static func systemServiceStatusPayload() -> [String: Any] {
    let fm = FileManager.default
    let bundlePath = Bundle.main.bundlePath
    let executablePath = Bundle.main.executablePath ?? (bundlePath + "/Contents/MacOS/Osmium")
    let loginInstalled = fm.fileExists(atPath: systemServiceLoginWindowPlistPath)
    let aquaInstalled = fm.fileExists(atPath: systemServiceAquaAgentPlistPath)
    let anyInstalled = loginInstalled || aquaInstalled
    let installed = loginInstalled && aquaInstalled
    let snapshotPresent = fm.fileExists(atPath: systemServiceSnapshotPath)
    let loginExe = executablePathFromPlist(at: systemServiceLoginWindowPlistPath)
    let aquaExe = executablePathFromPlist(at: systemServiceAquaAgentPlistPath)
    let installedExe = loginExe ?? aquaExe ?? ""
    let bundleInApplications = isPermanentAppBundlePath(bundlePath)
    let pathMismatch = anyInstalled &&
      ((loginInstalled && loginExe != executablePath) || (aquaInstalled && aquaExe != executablePath))
    let needsRepair = anyInstalled && (!installed || pathMismatch || !snapshotPresent)
    return [
      "supported": true,
      "installed": installed,
      "loginWindowInstalled": loginInstalled,
      "aquaAgentInstalled": aquaInstalled,
      "snapshotPresent": snapshotPresent,
      "bundlePath": bundlePath,
      "executablePath": executablePath,
      "bundleInApplications": bundleInApplications,
      "installedExecutablePath": installedExe,
      "needsRepair": needsRepair,
      "isLoginWindowAgent": AppDelegate.isLoginWindowAgent,
      "isBackgroundAgent": AppDelegate.isBackgroundAgent,
    ]
  }

  private static func shellQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }

  private static func escapeAppleScriptString(_ value: String) -> String {
    value
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
  }

  private static func runPrivilegedShellScript(_ shellCommand: String) -> (ok: Bool, cancelled: Bool, message: String) {
    let appleScript = "do shell script \"\(escapeAppleScriptString(shellCommand))\" with administrator privileges\n"
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = ["-"]
    let stdinPipe = Pipe()
    let stdoutPipe = Pipe()
    let stderrPipe = Pipe()
    process.standardInput = stdinPipe
    process.standardOutput = stdoutPipe
    process.standardError = stderrPipe
    do {
      try process.run()
    } catch {
      return (false, false, error.localizedDescription)
    }
    if let data = appleScript.data(using: .utf8) {
      stdinPipe.fileHandleForWriting.write(data)
    }
    try? stdinPipe.fileHandleForWriting.close()
    process.waitUntilExit()
    let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
    let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if process.terminationStatus == 0 {
      return (true, false, "")
    }
    let lowered = errText.lowercased()
    let cancelled = errText.contains("-128") || lowered.contains("user canceled") || lowered.contains("user cancelled")
    return (false, cancelled, errText)
  }

  private static func installSystemService(
    loginWindowPlist: String,
    aquaAgentPlist: String,
    snapshotJson: String?,
    completion: @escaping ([String: Any]) -> Void
  ) {
    let bundlePath = Bundle.main.bundlePath
    guard isPermanentAppBundlePath(bundlePath) else {
      completion([
        "ok": false,
        "code": "not_in_applications",
        "message": "Osmium must be installed in /Applications before enabling the system service.",
        "status": systemServiceStatusPayload(),
      ])
      return
    }

    DispatchQueue.global(qos: .userInitiated).async {
      let fm = FileManager.default
      let stagingDir = fm.temporaryDirectory.appendingPathComponent("osmium-svc-\(UUID().uuidString)", isDirectory: true)
      defer { try? fm.removeItem(at: stagingDir) }

      do {
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let stagedLogin = stagingDir.appendingPathComponent("\(systemServiceLoginWindowLabel).plist")
        let stagedAqua = stagingDir.appendingPathComponent("\(systemServiceAquaAgentLabel).plist")
        try loginWindowPlist.write(to: stagedLogin, atomically: true, encoding: .utf8)
        try aquaAgentPlist.write(to: stagedAqua, atomically: true, encoding: .utf8)

        let uid = getuid()
        var commands: [String] = [
          "set -e",
          "mkdir -p \(shellQuote(systemServiceLaunchAgentsDir)) \(shellQuote(systemServiceSupportDir))",
          "chown \(uid):0 \(shellQuote(systemServiceSupportDir))",
          "chmod 700 \(shellQuote(systemServiceSupportDir))",
        ]

        if let snapshotJson, !snapshotJson.isEmpty {
          let stagedSnapshot = stagingDir.appendingPathComponent("unattended-host.json")
          try snapshotJson.write(to: stagedSnapshot, atomically: true, encoding: .utf8)
          commands.append("cp \(shellQuote(stagedSnapshot.path)) \(shellQuote(systemServiceSnapshotPath))")
          commands.append("chown \(uid):0 \(shellQuote(systemServiceSnapshotPath))")
          commands.append("chmod 600 \(shellQuote(systemServiceSnapshotPath))")
        }

        commands.append("cp \(shellQuote(stagedLogin.path)) \(shellQuote(systemServiceLoginWindowPlistPath))")
        commands.append("chown 0:0 \(shellQuote(systemServiceLoginWindowPlistPath))")
        commands.append("chmod 644 \(shellQuote(systemServiceLoginWindowPlistPath))")

        commands.append("cp \(shellQuote(stagedAqua.path)) \(shellQuote(systemServiceAquaAgentPlistPath))")
        commands.append("chown 0:0 \(shellQuote(systemServiceAquaAgentPlistPath))")
        commands.append("chmod 644 \(shellQuote(systemServiceAquaAgentPlistPath))")

        commands.append(
          "/bin/launchctl bootout gui/\(uid)/\(systemServiceAquaAgentLabel) >/dev/null 2>&1 || true"
        )
        commands.append(
          "/bin/launchctl bootstrap gui/\(uid) \(shellQuote(systemServiceAquaAgentPlistPath)) >/dev/null 2>&1 || true"
        )

        let outcome = runPrivilegedShellScript(commands.joined(separator: "; "))
        let status = systemServiceStatusPayload()
        if outcome.ok {
          completion(["ok": true, "code": "ok", "message": "", "status": status])
        } else {
          completion([
            "ok": false,
            "code": outcome.cancelled ? "cancelled" : "failed",
            "message": outcome.message,
            "status": status,
          ])
        }
      } catch {
        completion([
          "ok": false,
          "code": "staging_failed",
          "message": error.localizedDescription,
          "status": systemServiceStatusPayload(),
        ])
      }
    }
  }

  private static func uninstallSystemService(completion: @escaping ([String: Any]) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
      let uid = getuid()
      let commands: [String] = [
        "set -e",
        "/bin/launchctl bootout gui/\(uid)/\(systemServiceAquaAgentLabel) >/dev/null 2>&1 || true",
        "/bin/launchctl bootout loginwindow/\(systemServiceLoginWindowLabel) >/dev/null 2>&1 || true",
        "rm -f \(shellQuote(systemServiceLoginWindowPlistPath)) \(shellQuote(systemServiceAquaAgentPlistPath))",
        "rm -rf \(shellQuote(systemServiceSupportDir))",
      ]
      let outcome = runPrivilegedShellScript(commands.joined(separator: "; "))
      let status = systemServiceStatusPayload()
      if outcome.ok {
        completion(["ok": true, "code": "ok", "message": "", "status": status])
      } else {
        completion([
          "ok": false,
          "code": outcome.cancelled ? "cancelled" : "failed",
          "message": outcome.message,
          "status": status,
        ])
      }
    }
  }

  private func setPreventSleep(_ enabled: Bool) {
    if enabled && sleepAssertion == 0 {
      IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
        IOPMAssertionLevel(kIOPMAssertionLevelOn), "Osmium remote session" as CFString, &sleepAssertion)
    } else if !enabled && sleepAssertion != 0 {
      IOPMAssertionRelease(sleepAssertion)
      sleepAssertion = 0
    }
  }

  private func updateGamepadTimer() {
    gamepadTimer?.invalidate()
    gamepadTimer = nil
    lastStates.removeAll()
    if events.sink != nil {
      let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.pollGamepads() }
      RunLoop.main.add(timer, forMode: .common)
      gamepadTimer = timer
    }
  }

  private func syncControllers() {
    let connected = Array(GCController.controllers().filter { $0.extendedGamepad != nil }.prefix(4))
    if pads != connected {
      for i in lastStates.keys { sendPadDisconnect(i) }
      lastStates.removeAll()
      pads = connected
    }
  }

  private func gamepadProfile(_ controller: GCController) -> String {
    "\(controller.productCategory):\(controller.vendorName ?? "")"
  }

  private func sendPadDisconnect(_ index: Int) {
    events.sink?(["kind": "gamepad", "controllerIndex": index, "connected": 0])
  }

  private func pollGamepads() {
    syncControllers()
    let swapFaceButtons = Self.swapFaceButtons
    // Also preserve the background-gamepad option for the most recent key window.
    let acceptsGamepad = NSApp.isActive
      ? window?.isKeyWindow == true
      : Self.backgroundGamepad && Self.lastKeyWindow === window
    let count = acceptsGamepad ? pads.count : 0
    for i in Array(lastStates.keys) where i >= count {
      lastStates.removeValue(forKey: i)
      sendPadDisconnect(i)
    }
    for index in 0..<count {
      guard let p = pads[index].extendedGamepad else { continue }
      let buttons: [(GCControllerButtonInput?, Int)] = [
        (p.dpad.up, 1), (p.dpad.down, 2), (p.dpad.left, 4), (p.dpad.right, 8),
        (p.buttonMenu, 0x10), (p.buttonOptions, 0x20), (p.leftThumbstickButton, 0x40),
        (p.rightThumbstickButton, 0x80), (p.leftShoulder, 0x100), (p.rightShoulder, 0x200),
        (p.buttonHome, 0x400), (p.buttonA, swapFaceButtons ? 0x2000 : 0x1000),
        (p.buttonB, swapFaceButtons ? 0x1000 : 0x2000), (p.buttonX, swapFaceButtons ? 0x8000 : 0x4000),
        (p.buttonY, swapFaceButtons ? 0x4000 : 0x8000),
      ]
      let mask = buttons.reduce(0) { $0 | ($1.0?.isPressed == true ? $1.1 : 0) }
      let state = ["controllerIndex": index, "connected": 1, "buttonsMask": mask,
                   "leftTrigger": Int(p.leftTrigger.value * 255), "rightTrigger": Int(p.rightTrigger.value * 255),
                   "leftThumbX": Int(p.leftThumbstick.xAxis.value * 32767),
                   "leftThumbY": Int(p.leftThumbstick.yAxis.value * 32767),
                   "rightThumbX": Int(p.rightThumbstick.xAxis.value * 32767),
                   "rightThumbY": Int(p.rightThumbstick.yAxis.value * 32767)]
      if lastStates[index] != state {
        lastStates[index] = state
        var payload: [String: Any] = state
        payload["kind"] = "gamepad"
        payload["profile"] = gamepadProfile(pads[index])
        events.sink?(payload)
      }
    }
  }

  deinit {
    NotificationCenter.default.removeObserver(self)
    setFullscreenEdgeGuard(false)
    gamepadTimer?.invalidate()
    _ = setSystemKeyCapture(false)
    video?.close()
    _ = setPointerCapture(false)
    setPreventSleep(false)
  }
}


private final class FinderClipboardFiles: NSObject, FlutterStreamHandler {
  private let ownerID = UUID()
  private let proxy = FinderClipboardProxy()
  private var sink: FlutterEventSink?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    return proxy.onListen(withArguments: arguments, eventSink: events)
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    if #available(macOS 13.0, *) {
      Task { @MainActor [weak self, ownerID] in
        guard self?.sink == nil else { return }
        ClipboardProviderBridge.shared.withdraw(ownerID: ownerID)
      }
    }
    return proxy.onCancel(withArguments: arguments)
  }

  @MainActor func isAvailable() async -> Bool {
    if #available(macOS 13.0, *), await ClipboardProviderBridge.domainIsEnabled() { return true }
    return proxy.isAvailable()
  }

  @MainActor func publish(_ args: [String: Any], result: @escaping FlutterResult) {
    guard sink != nil else { result(0); return }
    guard #available(macOS 13.0, *), ClipboardProviderBridge.isEmbedded else {
      result(proxy.publish(args)); return
    }
    guard let revision = args["offerRevision"] as? Int,
          let expected = args["expectedRevision"] as? Int,
          let raw = args["files"] as? [[String: Any]],
          let stamp = (args["stamp"] as? FlutterStandardTypedData)?.data
    else { result(0); return }
    let entries = raw.compactMap { entry -> ClipboardProvider.Entry? in
      guard let path = entry["relativePath"] as? String,
            let size = entry["size"] as? Int64, let isDirectory = entry["isDirectory"] as? Bool
      else { return nil }
      return .init(relativePath: path, size: size, isDirectory: isDirectory)
    }
    guard entries.count == raw.count else { result(0); return }
    let owner = ClipboardProviderBridge.Owner(id: ownerID, revision: revision,
      fetch: { [weak self] index, request in
        guard let sink = self?.sink else { return false }
        sink(["type": "clipboardFilePaste", "offerRevision": revision, "index": index, "requestID": request])
        return true
      }, cancel: { [weak self] request in
        self?.sink?(["type": "clipboardFileCancel", "offerRevision": revision, "requestID": request])
      }, isActive: { [weak self] in self?.sink != nil })
    Task {
      let status = await ClipboardProviderBridge.shared.publish(owner: owner,
        entries: entries, expected: expected, stamp: stamp)
      result(status == 0 ? proxy.publish(args) : status)
    }
  }

  @MainActor func withdraw(_ args: [String: Any]) {
    if #available(macOS 13.0, *), let revision = args["offerRevision"] as? Int {
      ClipboardProviderBridge.shared.withdraw(ownerID: ownerID, revision: revision)
    }
    _ = proxy.withdraw(args)
  }

  func claim(_ args: [String: Any]) -> Bool { proxy.claim(args) }

  @MainActor func append(_ args: [String: Any], result: @escaping FlutterResult) {
    guard #available(macOS 13.0, *), let request = args["requestID"] as? String,
          ClipboardProviderBridge.shared.owns(request, ownerID: ownerID),
          let bytes = (args["bytes"] as? FlutterStandardTypedData)?.data
    else { result(false); return }
    Task { result(await ClipboardProviderBridge.shared.append(request, bytes: bytes)) }
  }

  @MainActor func complete(_ args: [String: Any], result: @escaping FlutterResult) {
    guard #available(macOS 13.0, *), let request = args["requestID"] as? String,
          ClipboardProviderBridge.shared.owns(request, ownerID: ownerID),
          let success = args["success"] as? Bool
    else { proxy.complete(args, result: result); return }
    Task { result(await ClipboardProviderBridge.shared.finish(request, success: success)) }
  }
}

private final class FinderClipboardProxy: NSObject, FlutterStreamHandler {
  private static let proxyExtension = "osmium-receive"
  private static let workPrefix = ".osmium-receive-"
  private static let remoteType = NSPasteboard.PasteboardType("com.osmium.clipboard.remote")
  private static let markerType = NSPasteboard.PasteboardType("com.osmium.clipboard.file-offer")

  private struct Entry {
    let size: Int64
    let directory: Bool
  }

  private struct Offer {
    let revision: Int
    let boardRevision: Int
    let url: URL
    let marker: Data
    let entries: [String: Entry]
  }

  private struct Identity: Hashable {
    let device: Int32
    let inode: UInt64
    let birth: Int
    let nanoseconds: Int

    init(_ info: stat) {
      device = info.st_dev
      inode = info.st_ino
      birth = info.st_birthtimespec.tv_sec
      nanoseconds = info.st_birthtimespec.tv_nsec
    }
  }

  private final class Directory: @unchecked Sendable {
    let fd: Int32

    init?(_ path: String, relativeTo parent: Directory? = nil) {
      fd = openat(parent?.fd ?? AT_FDCWD, path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
      if fd < 0 { return nil }
    }

    deinit { close(fd) }

    func info(_ name: String) -> stat? {
      var value = stat()
      return fstatat(fd, name, &value, AT_SYMLINK_NOFOLLOW) == 0 ? value : nil
    }

    func move(_ name: String, to destination: Directory, as target: String) -> Bool {
      renameatx_np(fd, name, destination.fd, target, UInt32(RENAME_EXCL)) == 0
    }
  }

  private final class Paste {
    var claimed = false
    let destination: Directory
    let stage: Directory
    let payload: Directory
    let stageURL: URL
    let markerName: String
    let entries: [String: Entry]

    init?(destination: Directory, url: URL, name: String, identity: Identity, id: String, entries: [String: Entry]) {
      let nameOnDisk = FinderClipboardProxy.workPrefix + id
      guard mkdirat(destination.fd, nameOnDisk, 0o700) == 0 else { return nil }
      let work = url.appendingPathComponent(nameOnDisk, isDirectory: true)
      guard let stage = Directory(nameOnDisk, relativeTo: destination),
            mkdirat(stage.fd, "files", 0o700) == 0,
            let payload = Directory("files", relativeTo: stage) else {
        try? FileManager.default.removeItem(at: work)
        return nil
      }
      guard destination.move(name, to: stage, as: "proxy") else {
        try? FileManager.default.removeItem(at: work)
        return nil
      }
      guard stage.info("proxy").map(Identity.init) == identity else {
        if stage.move("proxy", to: destination, as: name) {
          try? FileManager.default.removeItem(at: work)
        }
        return nil
      }
      self.destination = destination
      self.stage = stage
      self.payload = payload
      self.stageURL = work
      self.markerName = name
      self.entries = entries
    }

    var stagingRoot: URL { stageURL.appendingPathComponent("files", isDirectory: true) }

    func finish(success: Bool) -> Bool {
      guard success, validate() else {
        restoreProxy()
        return false
      }
      let roots = entries.keys.filter { !$0.contains("/") }.sorted()
      let publication = FinderClipboardProxy.moveRoots(roots, from: payload, to: destination)
      if !publication.success {
        if publication.rolledBack { restoreProxy() }
        return false
      }
      unlinkat(stage.fd, "proxy", 0)
      cleanStage()
      return true
    }

    private func validate() -> Bool {
      guard let resolved = realpath(stagingRoot.path, nil) else { return false }
      defer { free(resolved) }
      let root = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
      var expected = stat()
      var actual = stat()
      guard fstat(payload.fd, &expected) == 0, lstat(root.path, &actual) == 0,
            Identity(expected) == Identity(actual) else { return false }
      var failed = false
      guard let items = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
        options: [], errorHandler: { _, _ in failed = true; return false }) else { return false }
      var checked = 0
      for case let item as URL in items {
        guard item.path.hasPrefix(root.path + "/") else { return false }
        let path = String(item.path.dropFirst(root.path.count + 1))
        guard let entry = entries[path] else { return false }
        var info = stat()
        guard lstat(item.path, &info) == 0 else { return false }
        let kind = info.st_mode & S_IFMT
        if entry.directory {
          guard kind == S_IFDIR else { return false }
        } else {
          guard kind == S_IFREG, info.st_nlink == 1, info.st_size == entry.size else { return false }
        }
        checked += 1
      }
      return !failed && checked == entries.count
    }

    private func restoreProxy() {
      if stage.move("proxy", to: destination, as: markerName) {
        cleanStage()
      }
    }

    private func cleanStage() {
      var info = stat()
      guard fstat(stage.fd, &info) == 0,
            destination.info(stageURL.lastPathComponent).map(Identity.init) == Identity(info) else { return }
      try? FileManager.default.removeItem(at: stageURL)
    }
  }

  private let board: NSPasteboard
  private let root: URL
  private var stream: FSEventStreamRef?
  private var sink: FlutterEventSink?
  private var offer: Offer?
  private var handled = Set<Identity>()
  private var pastes: [String: Paste] = [:]

  init(board: NSPasteboard = .general, root: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)) {
    self.board = board
    self.root = root.resolvingSymlinksInPath().standardizedFileURL
  }

  deinit {
    if let stream {
      FSEventStreamStop(stream)
      FSEventStreamInvalidate(stream)
      FSEventStreamRelease(stream)
    }
    for paste in pastes.values { _ = paste.finish(success: false) }
    discardSource(offer)
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    return nil
  }

  func isAvailable() -> Bool {
    if stream != nil { return true }
    var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
      retain: nil, release: nil, copyDescription: nil)
    let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes |
      kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
    guard let stream = FSEventStreamCreate(nil, { _, context, _, paths, _, _ in
      guard let context else { return }
      let receiver = Unmanaged<FinderClipboardProxy>.fromOpaque(context).takeUnretainedValue()
      guard receiver.offer != nil else { return }
      let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as NSArray
      for case let path as String in paths where path.hasSuffix("." + FinderClipboardProxy.proxyExtension) {
        receiver.consider(path)
      }
    }, &context, [root.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
      0.05, flags) else { return false }
    FSEventStreamSetDispatchQueue(stream, .main)
    guard FSEventStreamStart(stream) else {
      FSEventStreamInvalidate(stream)
      FSEventStreamRelease(stream)
      return false
    }
    self.stream = stream
    return true
  }

  func publish(_ args: [String: Any]) -> Int {
    guard let stamp = (args["stamp"] as? FlutterStandardTypedData)?.data, stamp.count == 32,
          let revision = args["offerRevision"] as? Int,
          let expected = args["expectedRevision"] as? Int,
          let raw = args["files"] as? [[String: Any]], let entries = Self.manifest(raw),
          sink != nil, isAvailable() else { return 0 }
    guard board.changeCount == expected else { return 2 }
    let marker = Data("Osmium 待接收文件 / Pending file transfer\n\nProxy \(UUID().uuidString)\n".utf8)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "Osmium-Clipboard-\(UUID().uuidString)", isDirectory: true)
    let url = directory.appendingPathComponent("Osmium 待接收文件." + Self.proxyExtension)
    var retain = false
    defer { if !retain { try? FileManager.default.removeItem(at: directory) } }
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700])
      try marker.write(to: url, options: .withoutOverwriting)
    } catch {
      return 0
    }
    let item = NSPasteboardItem()
    guard item.setString(url.absoluteString, forType: .fileURL),
          item.setData(marker, forType: Self.markerType),
          item.setData(stamp, forType: Self.remoteType) else { return 0 }
    guard board.changeCount == expected else { return 2 }
    board.clearContents()
    guard board.writeObjects([item]) else { return 0 }
    discardSource(offer)
    offer = Offer(revision: revision, boardRevision: board.changeCount, url: url, marker: marker, entries: entries)
    handled.removeAll(keepingCapacity: true)
    retain = true
    return 1
  }

  func withdraw(_ args: [String: Any]) -> Bool {
    guard let revision = args["offerRevision"] as? Int, let offer, revision == offer.revision else { return false }
    if board.changeCount == offer.boardRevision, board.data(forType: Self.markerType) == offer.marker {
      board.clearContents()
    }
    discardSource(offer)
    self.offer = nil
    handled.removeAll(keepingCapacity: true)
    return true
  }

  func complete(_ args: [String: Any], result: @escaping FlutterResult) {
    guard let id = args["requestID"] as? String, let success = args["success"] as? Bool,
          let paste = pastes.removeValue(forKey: id) else {
      result(false)
      return
    }
    DispatchQueue.global(qos: .userInitiated).async {
      let published = paste.finish(success: success)
      DispatchQueue.main.async { result(published) }
    }
  }

  func claim(_ args: [String: Any]) -> Bool {
    guard let id = args["requestID"] as? String, let paste = pastes[id], !paste.claimed else { return false }
    paste.claimed = true
    return true
  }

  private static func moveRoots(_ roots: [String], from payload: Directory, to destination: Directory)
    -> (success: Bool, rolledBack: Bool) {
    guard roots.allSatisfy({ destination.info($0) == nil }) else { return (false, true) }
    var moved: [(String, Identity)] = []
    for root in roots {
      guard let entry = payload.info(root),
            entry.st_mode & S_IFMT == S_IFREG || entry.st_mode & S_IFMT == S_IFDIR,
            payload.move(root, to: destination, as: root) else {
        var rolledBack = true
        for (name, identity) in moved.reversed() {
          if destination.info(name).map(Identity.init) != identity ||
             !destination.move(name, to: payload, as: name) {
            rolledBack = false
          }
        }
        return (false, rolledBack)
      }
      moved.append((root, Identity(entry)))
    }
    return (true, true)
  }

  private func consider(_ path: String) {
    guard let offer, let sink, board.changeCount == offer.boardRevision else { return }
    let url = URL(fileURLWithPath: path).standardizedFileURL
    let parent = url.deletingLastPathComponent().resolvingSymlinksInPath()
    let name = url.lastPathComponent
    guard parent.path == root.path || parent.path.hasPrefix(root.path + "/"),
          !parent.pathComponents.contains(where: { $0.hasPrefix(Self.workPrefix) }),
          !url.path.hasPrefix(offer.url.deletingLastPathComponent().path + "/"),
          let destination = Directory(parent.path) else { return }
    let fd = openat(destination.fd, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { return }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
          info.st_size == offer.marker.count, (try? handle.read(upToCount: offer.marker.count + 1)) == offer.marker
    else { return }
    let identity = Identity(info)
    guard handled.insert(identity).inserted else { return }
    let id = UUID().uuidString
    guard let paste = Paste(destination: destination, url: parent, name: name, identity: identity, id: id,
      entries: offer.entries) else { return }
    pastes[id] = paste
    sink(["type": "clipboardFilePaste", "offerRevision": offer.revision, "requestID": id,
      "stagingRoot": paste.stagingRoot.path])
    DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
      guard let self, self.pastes[id]?.claimed == false else { return }
      self.complete(["requestID": id, "success": false]) { _ in }
    }
  }

  private func discardSource(_ state: Offer?) {
    if let state { try? FileManager.default.removeItem(at: state.url.deletingLastPathComponent()) }
  }

  private static func manifest(_ items: [[String: Any]]) -> [String: Entry]? {
    guard !items.isEmpty, items.count <= 10_000 else { return nil }
    var entries: [String: Entry] = [:]
    for item in items {
      guard let path = item["relativePath"] as? String, let size = item["size"] as? Int64,
            let isDirectory = item["isDirectory"] as? Bool, size >= 0, !isDirectory || size == 0,
            !path.contains("\\"), !path.utf8.contains(0) else { return nil }
      let components = path.split(separator: "/", omittingEmptySubsequences: false)
      guard components.count <= 64, components.allSatisfy({
        !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 255
      }), entries.updateValue(Entry(size: size, directory: isDirectory), forKey: path) == nil else { return nil }
    }
    for path in entries.keys {
      if let slash = path.lastIndex(of: "/"), entries[String(path[..<slash])]?.directory != true {
        return nil
      }
    }
    return entries
  }
}
