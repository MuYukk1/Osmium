import Foundation
import MetricKit
#if os(iOS)
import Flutter
#else
import FlutterMacOS
#endif

enum OsmiumCrashDiagnostics {
  private static let queue = DispatchQueue(label: "com.osmium.diagnostics", qos: .utility)

  static func install(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "com.osmium/diagnostics", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "nativeFailures",
            let args = call.arguments as? [String: Any],
            let since = args["since"] as? NSNumber else {
        result(FlutterMethodNotImplemented)
        return
      }
      let floor = max(since.doubleValue, Date().timeIntervalSince1970 - 604800)
      queue.async {
        let rows = collect(since: floor)
        DispatchQueue.main.async { result(rows) }
      }
    }
  }

  private static func collect(since: TimeInterval) -> [[String: Any]] {
    var events: [[String: Any]] = []
    for payload in MXMetricManager.shared.pastDiagnosticPayloads.suffix(32).reversed() {
      guard payload.timeStampBegin.timeIntervalSince1970 >= since,
            let reports = payload.crashDiagnostics else { continue }
      for (index, crash) in reports.enumerated() {
        let code = crash.exceptionCode?.uint32Value ?? crash.signal?.uint32Value ?? 0
        var type = "Apple.NativeFault"
        var message = crash.terminationReason ?? ""
        if #available(iOS 17.0, macOS 14.0, *), let exception = crash.exceptionReason {
          type = exception.exceptionName
          message = exception.composedMessage
        }
        let frames = framesForCrash(crash)
        events.append([
          "at": Int64(payload.timeStampEnd.timeIntervalSince1970),
          "release": crash.applicationVersion,
          "type": String(type.prefix(110)),
          "message": String(message.prefix(4096)),
          "code": String(format: "0x%08X", code),
          "trace": frames.joined(separator: "\n"),
          "index": index
        ])
        if events.count >= 6 { return events }
      }
    }
    return events
  }

  private static func framesForCrash(_ crash: MXCrashDiagnostic) -> [String] {
    let data = crash.callStackTree.jsonRepresentation()
    guard data.count <= 2097152,
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let stacks = root["callStacks"] as? [[String: Any]],
          let thread = stacks.first(where: { ($0["threadAttributed"] as? Bool) == true }) ?? stacks.first,
          let roots = thread["callStackRootFrames"] as? [[String: Any]] else { return [] }
    var frames: [String] = []
    var frame = roots.first
    while let current = frame, frames.count < 24 {
      if let raw = current["binaryName"] as? String {
        let name = (raw as NSString).lastPathComponent.replacingOccurrences(of: " ", with: "_")
        let offset = (current["offsetIntoBinaryTextSegment"] as? NSNumber)?.uint32Value
        let suffix = offset.map { String(format: "+0x%X", $0) } ?? ""
        frames.append("at " + String(name.prefix(100)) + suffix)
      }
      frame = (current["subFrames"] as? [[String: Any]])?.first
    }
    return frames
  }
}
