#if DEBUG && os(iOS)
  import UIKit

  /// Dev/QA only: when `-lorvexDumpAX` is passed, prints one `AXDUMP` line for
  /// every accessibility element VoiceOver can reach on screen, a dozen seconds
  /// after launch, then `AXDUMP done`. Each line carries the nesting depth, the
  /// frame in screen points, the traits, label, value, identifier, and custom
  /// action names.
  ///
  /// The walk follows the container protocol VoiceOver uses, so it shows what
  /// an XCUITest element tree does not: the views inside an element built with
  /// `.accessibilityElement(children: .ignore)` stay hidden here, as they do to
  /// VoiceOver. It does not model modal presentation, and a UIKit-backed list
  /// appears in subview order rather than reading order.
  ///
  /// SwiftUI builds its accessibility tree only while accessibility is
  /// enabled, which the simulator does not do by default. Turn it on with
  /// `xcrun simctl spawn <udid> defaults write com.apple.Accessibility
  /// ApplicationAccessibilityEnabled -bool true`, and delete the key afterwards.
  /// Redirected output is block-buffered, so the dump flushes before it ends.
  @MainActor
  enum DebugAccessibilityDump {
    private static let settleSeconds = 12.0

    static func dumpIfRequested() async {
      if await sampleNativeOwnershipIfRequested() { return }
      guard CommandLine.arguments.contains("-lorvexDumpAX") else { return }
      try? await Task.sleep(for: .seconds(settleSeconds))
      for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
        for window in scene.windows where !window.isHidden {
          var lines: [String] = []
          visit(window, depth: 0, into: &lines)
          for line in lines { print("AXDUMP \(line)") }
        }
      }
      print("AXDUMP done")
      fflush(stdout)
    }


    /// Opt-in diagnostic: observes UIKit ownership without sending input, changing
    /// responder state, or recording user text, URLs, identifiers or account data.
    private static func sampleNativeOwnershipIfRequested() async -> Bool {
      let env = ProcessInfo.processInfo.environment
      guard let rawPoint = env["LORVEX_UI_HIT_POINT"],
            let token = env["LORVEX_UI_PROBE_ID"], UUID(uuidString: token) != nil else { return false }
      let coordinates = rawPoint.split(separator: ",").compactMap { Double($0) }
      guard coordinates.count == 2, coordinates.allSatisfy({ $0.isFinite && $0 >= 0 && $0 < 4096 }),
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
      else { return false }
      let point = CGPoint(x: coordinates[0], y: coordinates[1])
      let url = caches.appendingPathComponent("lorvex-native-ownership-" + token + ".jsonl")
      if !FileManager.default.fileExists(atPath: url.path) {
        FileManager.default.createFile(atPath: url.path, contents: nil)
      }
      guard let file = try? FileHandle(forWritingTo: url) else { return false }
      defer { try? file.close() }
      try? file.seekToEnd()
      for index in 0..<90 {
        if Task.isCancelled { break }
        try? await Task.sleep(for: .seconds(2))
        if Task.isCancelled { break }
        var windows: [[String: Any]] = []
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
          for window in scene.windows {
            var entry: [String: Any] = [
              "key": window.isKeyWindow, "hidden": window.isHidden, "alpha": window.alpha,
              "level": window.windowLevel.rawValue, "frame": NSCoder.string(for: window.frame),
              "interaction": window.isUserInteractionEnabled
            ]
            var ancestors: [[String: Any]] = []
            var current = window.hitTest(point, with: nil)
            for depth in 0..<24 {
              guard let view = current else { break }
              var node: [String: Any] = [
                "depth": depth, "class": String(describing: type(of: view)),
                "frame": NSCoder.string(for: view.frame),
                "windowFrame": NSCoder.string(for: view.convert(view.bounds, to: window)),
                "interaction": view.isUserInteractionEnabled, "hidden": view.isHidden,
                "alpha": view.alpha, "firstResponder": view.isFirstResponder,
                "gestures": (view.gestureRecognizers ?? []).map {
                  ["class": String(describing: type(of: $0)), "enabled": $0.isEnabled,
                   "state": $0.state.rawValue, "cancelsTouches": $0.cancelsTouchesInView] as [String: Any]
                }
              ]
              if let control = view as? UIControl { node["controlEnabled"] = control.isEnabled }
              ancestors.append(node)
              current = view.superview
            }
            entry["hitAncestors"] = ancestors
            var controllers = window.rootViewController.map { [$0] } ?? []
            var visited: Set<ObjectIdentifier> = []
            var ownership: [[String: Any]] = []
            while !controllers.isEmpty, ownership.count < 120 {
              let controller = controllers.removeFirst()
              guard visited.insert(ObjectIdentifier(controller)).inserted else { continue }
              ownership.append([
                "class": String(describing: type(of: controller)),
                "parent": controller.parent.map { String(describing: type(of: $0)) } ?? "nil",
                "presenter": controller.presentingViewController.map { String(describing: type(of: $0)) } ?? "nil",
                "attached": controller.viewIfLoaded?.window != nil,
                "presenting": controller.isBeingPresented, "dismissing": controller.isBeingDismissed,
                "modalStyle": controller.modalPresentationStyle.rawValue
              ])
              controllers.append(contentsOf: controller.children)
              if let presented = controller.presentedViewController { controllers.append(presented) }
            }
            entry["controllers"] = ownership
            windows.append(entry)
          }
        }
        let record: [String: Any] = [
          "sample": index, "time": Date().timeIntervalSince1970,
          "point": [point.x, point.y], "windows": windows
        ]
        if var bytes = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) {
          bytes.append(0x0a)
          try? file.write(contentsOf: bytes)
        }
      }
      return true
    }

    private static func visit(_ node: NSObject, depth: Int, into lines: inout [String]) {
      if depth > 90 { return }
      if node.isAccessibilityElement {
        lines.append(describe(node, depth: depth))
        return
      }
      if let view = node as? UIView, view.isHidden || view.alpha < 0.01 || view.accessibilityElementsHidden {
        return
      }
      if let elements = node.accessibilityElements, !elements.isEmpty {
        for case let child as NSObject in elements { visit(child, depth: depth + 1, into: &lines) }
        return
      }
      let count = node.accessibilityElementCount()
      if count != NSNotFound, count > 0 {
        for index in 0..<count {
          if let child = node.accessibilityElement(at: index) as? NSObject {
            visit(child, depth: depth + 1, into: &lines)
          }
        }
        return
      }
      if let view = node as? UIView {
        for subview in view.subviews { visit(subview, depth: depth + 1, into: &lines) }
      }
    }

    private static func describe(_ node: NSObject, depth: Int) -> String {
      let traits = node.accessibilityTraits
      let table: [(UIAccessibilityTraits, String)] = [
        (.button, "button"), (.link, "link"), (.image, "image"), (.selected, "selected"),
        (.staticText, "text"), (.header, "header"), (.notEnabled, "disabled"),
        (.adjustable, "adjustable"), (.searchField, "search"), (.summaryElement, "summary"),
      ]
      let names = table.filter { traits.contains($0.0) }.map(\.1)
      let frame = node.accessibilityFrame
      let label = (node.accessibilityLabel ?? "").replacingOccurrences(of: "\n", with: "⏎")
      let value = (node.accessibilityValue ?? "").replacingOccurrences(of: "\n", with: "⏎")
      let identifier = (node as? UIAccessibilityIdentification)?.accessibilityIdentifier ?? ""
      let actions = (node.accessibilityCustomActions ?? []).map(\.name).joined(separator: "|")
      return
        "E \(depth) [\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))] "
        + "traits=\(names.joined(separator: ",")) label='\(label)' value='\(value)' "
        + "id='\(identifier)' actions='\(actions)'"
    }
  }
#endif
