#if DEBUG && os(iOS)
import Foundation
import QuartzCore
import UIKit

/// Opt-in, finite observations of keyboard and first text-input animation state.
/// Records no text, accessibility labels, URLs, account data or animation values.
@MainActor
enum DebugAnimationIdleObservation {
  private static var recorder: Recorder?

  static func installIfRequested() {
    let environment = ProcessInfo.processInfo.environment
    guard recorder == nil, environment["LORVEX_UI_ANIMATION_IDLE_PROBE"] == "1",
      let rawID = environment["LORVEX_UI_PROBE_ID"], let probeID = UUID(uuidString: rawID)
    else { return }
    do {
      let observer = try Recorder(probeID: probeID)
      recorder = observer
      observer.start()
    } catch {
      print("LORVEX_ANIMATION_IDLE_PROBE setup failed; no observation installed")
    }
  }

  private struct KeyboardEvent: Sendable {
    let index: Int
    let name: String
    let wallTime: Double
    let uptime: Double
    let beginFrame: [Double]?
    let endFrame: [Double]?
    let duration: Double?
    let curve: Int?
    let isLocal: Bool?
  }

  private struct Budget {
    var views = 2_048
    var layers = 4_096
    var controllers = 128
    var animatedLayers = 64
    var animations = 128
  }

  @MainActor
  private final class Recorder: NSObject {
    private static let maximumKeyboardEvents = 16
    private static let maximumEvents = maximumKeyboardEvents + 1
    private static let maximumWindows = 8
    private static let maximumRecordBytes = 512 * 1_024
    private static let maximumProcessBytes = 8 * 1_024 * 1_024
    private let file: FileHandle
    private var eventCount = 0
    private var keyboardEventCount = 0
    private var observedFirstTextChange = false
    private var sampleCount = 0
    private var bytesWritten = 0
    private var stopped = false

    init(probeID: UUID) throws {
      guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
      else { throw CocoaError(.fileNoSuchFile) }
      let url = caches.appendingPathComponent("lorvex-animation-idle-\(probeID.uuidString).jsonl")
      if !FileManager.default.fileExists(atPath: url.path) {
        guard FileManager.default.createFile(
          atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]
        ) else { throw CocoaError(.fileWriteUnknown) }
      }
      let output = try FileHandle(forWritingTo: url)
      try output.seekToEnd()
      file = output
      super.init()
    }

    func start() {
      // UIKit documents keyboard notifications as main-actor notifications.
      // Selectors preserve the notification-time sample without an async hop.
      let center = NotificationCenter.default
      center.addObserver(self, selector: #selector(willHide(_:)),
        name: UIResponder.keyboardWillHideNotification, object: nil)
      center.addObserver(self, selector: #selector(didHide(_:)),
        name: UIResponder.keyboardDidHideNotification, object: nil)
      center.addObserver(self, selector: #selector(didShow(_:)),
        name: UIResponder.keyboardDidShowNotification, object: nil)
      center.addObserver(self, selector: #selector(textViewDidChange(_:)),
        name: UITextView.textDidChangeNotification, object: nil)
      write(kind: "installed", [
        "probeSchemaVersion": 2,
        "maximumEvents": Self.maximumEvents,
        "maximumKeyboardEvents": Self.maximumKeyboardEvents,
        "keyboardSamplesPerEvent": 3, "maximumFirstTextChangeEvents": 1,
        "firstTextChangeSamples": 5,
        "firstTextChangeAdditionalObservationSeconds": [5, 10],
        "maximumWindows": Self.maximumWindows, "maximumViewsPerSample": 2_048,
        "maximumLayersPerSample": 4_096, "maximumControllersPerSample": 128,
        "maximumAnimatedLayersPerSample": 64, "maximumAnimationsPerSample": 128,
        "maximumViewAndLayerDepth": 64, "maximumKeysPerLayer": 16,
        "maximumAnimationGroupDepth": 3, "maximumAnimationGroupChildren": 8,
        "maximumRecordBytes": Self.maximumRecordBytes,
        "maximumProcessBytes": Self.maximumProcessBytes
      ])
    }

    @objc private func willHide(_ notification: Notification) {
      observeKeyboard(notification, name: "keyboardWillHide")
    }

    @objc private func didHide(_ notification: Notification) {
      observeKeyboard(notification, name: "keyboardDidHide")
    }

    @objc private func didShow(_ notification: Notification) {
      observeKeyboard(notification, name: "keyboardDidShow")
    }

    @objc private func textViewDidChange(_ notification: Notification) {
      guard !stopped, !observedFirstTextChange, notification.object is UITextView else { return }
      observedFirstTextChange = true
      observe(notification, name: "textViewDidChange", includesLongWaitObservations: true)
    }

    private func observeKeyboard(_ notification: Notification, name: String) {
      guard !stopped, keyboardEventCount < Self.maximumKeyboardEvents else { return }
      keyboardEventCount += 1
      observe(notification, name: name, includesLongWaitObservations: false)
    }

    private func observe(
      _ notification: Notification, name: String, includesLongWaitObservations: Bool
    ) {
      guard !stopped, eventCount < Self.maximumEvents else { return }
      eventCount += 1
      let info = notification.userInfo ?? [:]
      let event = KeyboardEvent(
        index: eventCount, name: name, wallTime: Date().timeIntervalSince1970,
        uptime: ProcessInfo.processInfo.systemUptime,
        beginFrame: (info[UIResponder.keyboardFrameBeginUserInfoKey] as? NSValue).map {
          coordinates($0.cgRectValue)
        },
        endFrame: (info[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue).map {
          coordinates($0.cgRectValue)
        },
        duration: (info[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue,
        curve: (info[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.intValue,
        isLocal: (info[UIResponder.keyboardIsLocalUserInfoKey] as? NSNumber)?.boolValue
      )
      let observationStart = DispatchTime.now()
      let laterObservation = observationStart + 1
      capture(event, phase: "notification")
      DispatchQueue.main.async { [weak self] in
        self?.capture(event, phase: "nextMainTurn")
      }
      // One observation deadline, not a timer or a delay of any app/test action.
      DispatchQueue.main.asyncAfter(deadline: laterObservation) { [weak self] in
        self?.capture(event, phase: "afterOneSecond")
      }
      if includesLongWaitObservations {
        // These finite samples occur during the observed 60-second idle wait.
        // They never defer, repeat or alter an app or XCTest action.
        DispatchQueue.main.asyncAfter(deadline: observationStart + 5) { [weak self] in
          self?.capture(event, phase: "afterFiveSeconds")
        }
        DispatchQueue.main.asyncAfter(deadline: observationStart + 10) { [weak self] in
          self?.capture(event, phase: "afterTenSeconds")
        }
      }
      if keyboardEventCount == Self.maximumKeyboardEvents && observedFirstTextChange {
        NotificationCenter.default.removeObserver(self)
      }
    }

    private func capture(_ event: KeyboardEvent, phase: String) {
      guard !stopped else { return }
      let began = ProcessInfo.processInfo.systemUptime
      sampleCount += 1
      var budget = Budget()
      let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        .sorted { identity($0) < identity($1) }
      let allWindows = scenes.flatMap(\.windows)
      var windows: [[String: Any]] = []
      for (index, window) in allWindows.prefix(Self.maximumWindows).enumerated() {
        let path = "window[\(index)]"
        let views = scanViews(window, path: path, budget: &budget)
        let layers = scanLayers(window.layer, owners: views.owners, path: path, budget: &budget)
        let controllers = scanControllers(window.rootViewController, budget: &budget)
        windows.append([
          "id": identity(window), "class": className(window), "path": path,
          "frame": rectangle(window.frame), "bounds": rectangle(window.bounds),
          "key": window.isKeyWindow, "hidden": window.isHidden,
          "alpha": number(Double(window.alpha)), "level": number(Double(window.windowLevel.rawValue)),
          "firstResponders": views.responders, "viewScanTruncated": views.truncated,
          "animatedLayers": layers.records, "layerScanTruncated": layers.truncated,
          "controllers": controllers.records, "controllerScanTruncated": controllers.truncated
        ])
      }
      var context: [String: Any] = [
        "index": event.index, "name": event.name,
        "wallTime": event.wallTime, "uptime": event.uptime
      ]
      if let value = event.beginFrame { context["beginFrame"] = value.map(number) }
      if let value = event.endFrame { context["endFrame"] = value.map(number) }
      if let value = event.duration { context["duration"] = number(value) }
      if let value = event.curve { context["curve"] = value }
      if let value = event.isLocal { context["isLocal"] = value }
      write(kind: "sample", [
        "sample": sampleCount, "event": context, "phase": phase, "windows": windows,
        "windowCount": allWindows.count, "windowScanTruncated": allWindows.count > windows.count,
        "viewsVisited": 2_048 - budget.views, "layersVisited": 4_096 - budget.layers,
        "controllersVisited": 128 - budget.controllers,
        "animationsRecorded": 128 - budget.animations,
        "scanMilliseconds": (ProcessInfo.processInfo.systemUptime - began) * 1_000
      ])
    }

    private func scanViews(_ window: UIWindow, path: String, budget: inout Budget)
      -> (owners: [ObjectIdentifier: [String: String]], responders: [[String: Any]], truncated: Bool)
    {
      var stack: [(UIView, String, Int)] = [(window, path, 0)]
      var owners: [ObjectIdentifier: [String: String]] = [:]
      var responders: [[String: Any]] = []
      var truncated = false
      while let (view, viewPath, depth) = stack.popLast(), budget.views > 0 {
        budget.views -= 1
        let owner = ["id": identity(view), "class": className(view), "path": viewPath]
        owners[ObjectIdentifier(view.layer)] = owner
        if view.isFirstResponder {
          responders.append([
            "view": owner, "bounds": rectangle(view.bounds),
            "windowFrame": rectangle(view.convert(view.bounds, to: window)),
            "hidden": view.isHidden, "alpha": number(Double(view.alpha))
          ])
        }
        let children = view.subviews
        let count = depth < 64 ? min(children.count, max(0, budget.views - stack.count)) : 0
        if count < children.count { truncated = true }
        for (index, child) in children.prefix(count).enumerated().reversed() {
          stack.append((child, "\(viewPath)/view[\(index)]", depth + 1))
        }
      }
      return (owners, responders, truncated || !stack.isEmpty || budget.views == 0)
    }

    private func scanLayers(
      _ root: CALayer, owners: [ObjectIdentifier: [String: String]],
      path: String, budget: inout Budget
    ) -> (records: [[String: Any]], truncated: Bool) {
      var stack: [(CALayer, String, Int, [String: String]?)] = [(root, path, 0, nil)]
      var records: [[String: Any]] = []
      var truncated = false
      while let (layer, layerPath, depth, inheritedOwner) = stack.popLast(), budget.layers > 0 {
        budget.layers -= 1
        let owner = owners[ObjectIdentifier(layer)] ?? inheritedOwner
        let keys = layer.animationKeys() ?? []
        if !keys.isEmpty {
          if budget.animatedLayers > 0 && budget.animations > 0 {
            budget.animatedLayers -= 1
            var animations: [[String: Any]] = []
            for key in keys.prefix(16) where budget.animations > 0 {
              if let animation = layer.animation(forKey: key) {
                var entry = animationMetadata(animation, depth: 0, budget: &budget)
                entry["key"] = key
                animations.append(entry)
              }
            }
            var entry: [String: Any] = [
              "id": identity(layer), "class": className(layer), "path": layerPath,
              "modelBounds": rectangle(layer.bounds),
              "modelPosition": [number(Double(layer.position.x)), number(Double(layer.position.y))],
              "speed": number(Double(layer.speed)), "timeOffset": number(layer.timeOffset),
              "beginTime": number(layer.beginTime), "hidden": layer.isHidden,
              "opacity": number(Double(layer.opacity)), "animations": animations,
              "animationKeys": Array(keys.prefix(16)), "animationKeyCount": keys.count,
              "animationKeysTruncated": animations.count < keys.count
            ]
            if let owner { entry["nearestView"] = owner }
            if let presentation = layer.presentation() {
              entry["presentationBounds"] = rectangle(presentation.bounds)
              entry["presentationPosition"] = [
                number(Double(presentation.position.x)), number(Double(presentation.position.y))
              ]
              entry["presentationOpacity"] = number(Double(presentation.opacity))
            }
            records.append(entry)
          } else { truncated = true }
        }
        let children = layer.sublayers ?? []
        let count = depth < 64 ? min(children.count, max(0, budget.layers - stack.count)) : 0
        if count < children.count { truncated = true }
        for (index, child) in children.prefix(count).enumerated().reversed() {
          stack.append((child, "\(layerPath)/layer[\(index)]", depth + 1, owner))
        }
      }
      return (records, truncated || !stack.isEmpty || budget.layers == 0)
    }

    private func animationMetadata(_ animation: CAAnimation, depth: Int, budget: inout Budget)
      -> [String: Any]
    {
      guard budget.animations > 0 else { return ["truncated": true] }
      budget.animations -= 1
      var result: [String: Any] = [
        "class": className(animation), "duration": number(animation.duration),
        "beginTime": number(animation.beginTime), "speed": number(Double(animation.speed)),
        "timeOffset": number(animation.timeOffset), "repeatCount": number(Double(animation.repeatCount)),
        "repeatDuration": number(animation.repeatDuration), "autoreverses": animation.autoreverses,
        "removedOnCompletion": animation.isRemovedOnCompletion, "fillMode": animation.fillMode.rawValue
      ]
      if let property = animation as? CAPropertyAnimation { result["keyPath"] = property.keyPath }
      if let group = animation as? CAAnimationGroup, let children = group.animations {
        var entries: [[String: Any]] = []
        if depth < 3 {
          for child in children.prefix(8) where budget.animations > 0 {
            entries.append(animationMetadata(child, depth: depth + 1, budget: &budget))
          }
        }
        result["children"] = entries
        result["childrenTruncated"] = entries.count < children.count
      }
      return result
    }

    private func scanControllers(_ root: UIViewController?, budget: inout Budget)
      -> (records: [[String: Any]], truncated: Bool)
    {
      var stack = root.map { [$0] } ?? []
      var seen: Set<ObjectIdentifier> = []
      var records: [[String: Any]] = []
      var truncated = false
      while let controller = stack.popLast(), budget.controllers > 0 {
        guard seen.insert(ObjectIdentifier(controller)).inserted else { continue }
        budget.controllers -= 1
        var record: [String: Any] = [
          "id": identity(controller), "class": className(controller),
          "attached": controller.viewIfLoaded?.window != nil,
          "presenting": controller.isBeingPresented, "dismissing": controller.isBeingDismissed
        ]
        if let coordinator = controller.transitionCoordinator {
          record["transition"] = [
            "animated": coordinator.isAnimated, "interactive": coordinator.isInteractive,
            "initiallyInteractive": coordinator.initiallyInteractive,
            "cancelled": coordinator.isCancelled, "percentComplete": number(Double(coordinator.percentComplete)),
            "duration": number(coordinator.transitionDuration)
          ] as [String: Any]
        }
        records.append(record)
        var children = controller.children
        if let presented = controller.presentedViewController { children.append(presented) }
        let count = min(children.count, max(0, budget.controllers - stack.count))
        if count < children.count { truncated = true }
        stack.append(contentsOf: children.prefix(count).reversed())
      }
      return (records, truncated || !stack.isEmpty || budget.controllers == 0)
    }

    private func write(kind: String, _ fields: [String: Any]) {
      guard !stopped else { return }
      var record = fields
      record["kind"] = kind
      record["pid"] = ProcessInfo.processInfo.processIdentifier
      record["wallTime"] = Date().timeIntervalSince1970
      record["uptime"] = ProcessInfo.processInfo.systemUptime
      do {
        var data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        data.append(0x0a)
        guard data.count <= Self.maximumRecordBytes,
          bytesWritten + data.count <= Self.maximumProcessBytes
        else { stop(reason: "byte limit reached"); return }
        try file.write(contentsOf: data)
        bytesWritten += data.count
      } catch { stop(reason: "diagnostic write failed") }
    }

    private func stop(reason: String) {
      stopped = true
      NotificationCenter.default.removeObserver(self)
      try? file.close()
      print("LORVEX_ANIMATION_IDLE_PROBE stopped: \(reason)")
    }

    private func identity(_ object: AnyObject) -> String { String(describing: ObjectIdentifier(object)) }
    private func className(_ object: AnyObject) -> String { NSStringFromClass(type(of: object)) }
    private func coordinates(_ rect: CGRect) -> [Double] {
      [Double(rect.origin.x), Double(rect.origin.y), Double(rect.width), Double(rect.height)]
    }
    private func rectangle(_ rect: CGRect) -> [String: Any] {
      ["coordinates": coordinates(rect).map(number), "null": rect.isNull, "infinite": rect.isInfinite]
    }
    private func number(_ value: Double) -> Any {
      if value.isFinite { return value }
      return value.isNaN ? "nan" : (value.sign == .minus ? "-infinity" : "infinity")
    }
  }
}
#endif
