import Foundation
import HanlinPresentationKit
#if DEBUG
import CryptoKit
#if canImport(UIKit)
import UIKit
#endif
#endif

/// Opt-in metadata only, for the retained synthetic focus regression. No source,
/// field text, catalog, notes or account data is recorded. Release builds do no IO.
@MainActor
enum LorvexRichContentFocusTrace {
  static func record(
    _ event: String, recordID: String, writerID: UUID,
    document: HanlinRichDocument?, storedJSON: String?,
    candidate: HanlinRichDocument? = nil,
    pending: Bool, saving: Bool, editing: Bool,
    runtimePending: Bool, committing: Bool
  ) {
    #if DEBUG
    guard ProcessInfo.processInfo.environment["LORVEX_RICH_FOCUS_DIAGNOSTICS"] == "1" else { return }
    let currentJSON = try? document?.encodedJSON()
    let storedDocument = storedJSON.flatMap { try? HanlinRichDocument.decodeJSON($0) }
    var record: [String: Any] = [
      "event": event, "recordID": recordID, "writerID": writerID.uuidString,
      "at": Date().timeIntervalSince1970,
      "uptime": ProcessInfo.processInfo.systemUptime,
      "pending": pending, "saving": saving, "editing": editing,
      "runtimePending": runtimePending, "committing": committing,
      "currentJSONSHA256": digest(currentJSON),
      "storedJSONSHA256": digest(storedJSON),
      "bytesEqual": currentJSON == storedJSON,
      "storedSemanticEqual": document == storedDocument,
      "candidateSemanticEqual": document == candidate,
      "currentValuesSHA256": valuesDigest(document),
      "storedValuesSHA256": valuesDigest(storedDocument),
      "candidateValuesSHA256": valuesDigest(candidate),
    ]
    #if canImport(UIKit)
    record["responders"] = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap(\.windows)
      .flatMap { responders(in: $0, window: $0) }
    #endif
    guard let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]),
          let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    else { return }
    let path = directory.appendingPathComponent("LorvexRichFocusProbe.jsonl")
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      if !FileManager.default.fileExists(atPath: path.path) {
        FileManager.default.createFile(atPath: path.path, contents: nil)
      }
      let file = try FileHandle(forWritingTo: path)
      defer { try? file.close() }
      try file.seekToEnd()
      try file.write(contentsOf: data + Data([10]))
    } catch { }
    #endif
  }

  #if DEBUG
  private static func digest(_ value: String?) -> String {
    guard let value else { return "<nil>" }
    return SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  private static func valuesDigest(_ document: HanlinRichDocument?) -> String {
    guard let document else { return "<nil>" }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    guard let data = try? encoder.encode(document.snapshot.values) else { return "<invalid>" }
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  #if canImport(UIKit)
  private static func responders(in view: UIView, window: UIWindow) -> [[String: Any]] {
    var result: [[String: Any]] = []
    if view.isFirstResponder {
      result.append([
        "class": NSStringFromClass(type(of: view)),
        "identifier": view.accessibilityIdentifier ?? "",
        "frame": NSCoder.string(for: view.convert(view.bounds, to: window)),
      ])
    }
    for child in view.subviews { result += responders(in: child, window: window) }
    return result
  }
  #endif
  #endif
}
