import XCTest

/// Original native-modal readiness shared by Create Save and SDK insertion.
/// One 5-second budget observes a full second of unchanged qualifying geometry;
/// no input is synthesized here and post-action deadlines remain with callers.
struct NativeModalReadinessInput {
  private enum ExpectedContent {
    case value(String)
    case pickerSelection(label: String, selection: String)
  }

  let identifier: String
  let type: XCUIElement.ElementType
  private let expectedContent: ExpectedContent

  init(identifier: String, type: XCUIElement.ElementType, value: String) {
    self.identifier = identifier
    self.type = type
    expectedContent = .value(value)
  }

  init(pickerIdentifier: String, label: String, selection: String) {
    identifier = pickerIdentifier
    type = .button
    expectedContent = .pickerSelection(label: label, selection: selection)
  }

  func matchesContent(of snapshot: any XCUIElementSnapshot) -> Bool {
    switch expectedContent {
    case .value(let expected):
      return snapshot.value as? String == expected
    case .pickerSelection(let label, let selection):
      // The original native menu Picker exposes its selected title in its
      // combined Button label and sole StaticText child, with a nil AX value.
      // This explicit control case never loosens typed text-value assertions.
      let selections = snapshot.children.filter { $0.elementType == .staticText }
      return snapshot.elementType == .button && snapshot.isEnabled
        && snapshot.label == label + ", " + selection
        && (snapshot.value == nil || snapshot.value as? String == selection)
        && selections.count == 1 && selections[0].label == selection
    }
  }
}

extension XCTestCase {
  private struct NativeModalActionGeometry: Equatable {
    let scopePath: [Int]
    let scopeType: XCUIElement.ElementType
    let scope: CGRect
    let save: CGRect
    let title: CGRect
    let relatedControls: [CGRect]
    let windowPath: [Int]
    let window: CGRect
    let keyboards: [CGRect]
  }

  // Diagnostic values only: no live element reads or formatting while recording.
  private struct NativeModalActionTrace {
    let round: Int
    let previous: NativeModalActionGeometry?
    let stableSinceBefore: TimeInterval?
    var stage = "appSnapshot"
    var appSnapshotStartedAt: TimeInterval?
    var appSnapshotFinishedAt: TimeInterval?
    var hittabilityStartedAt: TimeInterval?
    var freshSaveStartedAt: TimeInterval?
    var freshSaveFinishedAt: TimeInterval?
    var expectedSaveFrame: CGRect?
    var freshSave: (any XCUIElementSnapshot)?
    var inputSnapshot: (any XCUIElementSnapshot)?
    var returned: NativeModalActionGeometry?
    var observedAt: TimeInterval?
    var stableSinceAfter: TimeInterval?
    var error: (any Error)?
  }

  @MainActor
  private func nativeModalActionGeometry(
    _ app: XCUIApplication, actionIdentifier: String, input: NativeModalReadinessInput,
    additionalInputs: [NativeModalReadinessInput], cancelLabel: String?,
    trace: inout NativeModalActionTrace
  ) throws -> NativeModalActionGeometry? {
    let titleID = input.identifier
    let saveID = actionIdentifier
    // Like the existing workspace checks, use one coherent, fresh AX tree.
    // Native SwiftUI modal ancestors can be Other; derive the controls' actual
    // lowest common ancestor instead of requiring a modal role or Cancel ID.
    typealias Entry = (
      node: any XCUIElementSnapshot, path: [Int],
      windowPath: [Int]?, windowFrame: CGRect?
    )
    trace.appSnapshotStartedAt = ProcessInfo.processInfo.systemUptime
    let snapshot = try app.snapshot()
    trace.appSnapshotFinishedAt = ProcessInfo.processInfo.systemUptime
    var pending: [Entry] = [(snapshot, [], nil, nil)]
    var nodes: [Entry] = []
    var titles: [Entry] = []
    var saves: [Entry] = []
    var keyboardFrames: [CGRect] = []
    while var entry = pending.popLast() {
      let node = entry.node
      if node.elementType == .window {
        entry.windowPath = entry.path
        entry.windowFrame = node.frame
      }
      nodes.append(entry)
      if (input.type == .any || node.elementType == input.type) && node.identifier == titleID { titles.append(entry) }
      if node.elementType == .button && node.identifier == saveID { saves.append(entry) }
      if node.elementType == .keyboard { keyboardFrames.append(node.frame) }
      for (index, child) in node.children.enumerated() {
        pending.append((child, entry.path + [index], entry.windowPath, entry.windowFrame))
      }
    }
    trace.stage = "uniqueControls"
    guard titles.count == 1, saves.count == 1 else { return nil }
    let field = titles[0]
    trace.inputSnapshot = field.node
    let save = saves[0]
    trace.stage = "titleAndWindow"
    guard let windowPath = save.windowPath, let window = save.windowFrame,
      field.windowPath == windowPath, field.windowFrame == window,
      input.matchesContent(of: field.node), save.node.isEnabled
    else { return nil }
    var scopePath: [Int] = []
    for (left, right) in zip(field.path, save.path) {
      if left != right { break }
      scopePath.append(left)
    }
    trace.stage = "scope"
    guard scopePath.starts(with: windowPath), scopePath.count > windowPath.count,
      scopePath.count < field.path.count, scopePath.count < save.path.count,
      let scopeNode = nodes.first(where: { $0.path == scopePath }),
      scopeNode.node.elementType != .application, scopeNode.node.elementType != .window
    else { return nil }
    let scope = scopeNode.node.frame
    var relatedControls: [CGRect] = []
    for expected in additionalInputs {
      let matches = nodes.filter {
        $0.node.identifier == expected.identifier
          && (expected.type == .any || $0.node.elementType == expected.type)
      }
      guard matches.count == 1, let control = matches.first,
        control.windowPath == windowPath, control.path.starts(with: scopePath),
        expected.matchesContent(of: control.node)
      else { return nil }
      relatedControls.append(control.node.frame)
    }
    if let cancelLabel {
      // The original SDK Cancel has a localized label, without a custom ID.
      // Scope it to this actual modal; never match an underlying editor Cancel.
      let cancels = nodes.filter {
        $0.node.elementType == .button && $0.node.label == cancelLabel
          && $0.path.starts(with: scopePath)
      }
      guard cancels.count == 1, let cancel = cancels.first,
        cancel.windowPath == windowPath, cancel.node.isEnabled,
        scope.contains(cancel.node.frame)
      else { return nil }
      relatedControls.append(cancel.node.frame)
    }
    let frames = [scope, window, field.node.frame, save.node.frame]
    trace.expectedSaveFrame = frames[3]
    trace.stage = "containedFrames"
    guard (frames + keyboardFrames + relatedControls).allSatisfy({ frame in
      frame.minX.isFinite && frame.minY.isFinite && frame.maxX.isFinite
        && frame.maxY.isFinite && frame.width.isFinite && frame.height.isFinite
    }), frames.allSatisfy({ !$0.isNull && !$0.isEmpty }),
      window.contains(scope), scope.contains(field.node.frame), scope.contains(save.node.frame)
    else { return nil }
    let visibleKeyboards = keyboardFrames.filter {
      let visible = $0.intersection(window)
      return !visible.isNull && !visible.isEmpty
    }.sorted {
      [$0.minY, $0.minX, $0.width, $0.height].lexicographicallyPrecedes(
        [$1.minY, $1.minX, $1.width, $1.height])
    }
    trace.stage = "keyboardDoesNotCoverSave"
    guard !visibleKeyboards.contains(where: { $0.intersects(save.node.frame) }) else { return nil }
    let liveSave = app.buttons[saveID]
    trace.stage = "hittability"
    trace.hittabilityStartedAt = ProcessInfo.processInfo.systemUptime
    guard liveSave.isHittable else { return nil }
    trace.stage = "freshSaveSnapshot"
    trace.freshSaveStartedAt = ProcessInfo.processInfo.systemUptime
    let freshSave = try liveSave.snapshot()
    trace.freshSaveFinishedAt = ProcessInfo.processInfo.systemUptime
    trace.freshSave = freshSave
    trace.stage = "freshSaveGuard"
    guard freshSave.elementType == .button, freshSave.identifier == saveID,
      freshSave.isEnabled, freshSave.frame == save.node.frame
    else { return nil }
    trace.stage = "returnedGeometry"
    return NativeModalActionGeometry(
      scopePath: scopePath, scopeType: scopeNode.node.elementType, scope: scope,
      save: save.node.frame, title: field.node.frame, relatedControls: relatedControls, windowPath: windowPath,
      window: window, keyboards: visibleKeyboards)
  }

  @MainActor
  func waitForNativeModalActionReadiness(
    _ app: XCUIApplication, actionIdentifier: String, input: NativeModalReadinessInput,
    additionalInputs: [NativeModalReadinessInput] = [], cancelLabel: String? = nil
  ) -> Bool {
    // One explicitly new pre-action budget. A changing frame resets only the
    // prior observation, never this deadline or any original 5/10-second wait.
    var traceRecords: [NativeModalActionTrace] = []
    traceRecords.reserveCapacity(16)
    var traceTotal = 0
    let deadline = ProcessInfo.processInfo.systemUptime + 5
    var previous: NativeModalActionGeometry?
    var stableSince: TimeInterval?
    var lastState = "No unique, visible, enabled and hittable front modal yet."
    while ProcessInfo.processInfo.systemUptime < deadline {
      traceTotal += 1
      var trace = NativeModalActionTrace(
        round: traceTotal, previous: previous, stableSinceBefore: stableSince)
      defer {
        trace.stableSinceAfter = stableSince
        if traceRecords.count == 16 { traceRecords.removeFirst() }
        traceRecords.append(trace)
      }
      do {
        let current = try nativeModalActionGeometry(
          app, actionIdentifier: actionIdentifier, input: input,
          additionalInputs: additionalInputs, cancelLabel: cancelLabel, trace: &trace)
        let observedAt = ProcessInfo.processInfo.systemUptime
        trace.returned = current
        trace.observedAt = observedAt
        guard observedAt < deadline else { break }
        if let current {
          // Observe a full second of unchanged qualifying state, not a fixed
          // sleep or just two reads of a transient keyboard-collapsed layout.
          if previous != current { stableSince = observedAt }
          previous = current
          if let stableSince, observedAt - stableSince >= 1 {
            print("NATIVE_MODAL_ACTION_READY action=\(actionIdentifier) stableSeconds=\(observedAt - stableSince)")
            return true
          }
          lastState = "Native modal geometry has not stayed ready for one second: \(current)"
        } else {
          previous = nil
          stableSince = nil
          lastState = "The front modal, exact input, action state or contained geometry is not ready."
        }
      } catch {
        trace.error = error
        previous = nil
        stableSince = nil
        lastState = "Native create snapshot unavailable: \(error)"
      }
      let remaining = deadline - ProcessInfo.processInfo.systemUptime
      if remaining <= 0 { break }
      // Keep this synchronous @MainActor path; no predicate callback or actor
      // assumption, no input action, and no separately resetting wait.
      RunLoop.current.run(until: Date(timeIntervalSinceNow: min(0.1, remaining)))
    }
    // Serialize only after failure is decided, before XCTFail can stop the method.
    func geometryText(_ geometry: NativeModalActionGeometry?) -> String {
      guard let geometry else { return "nil" }
      return "\(geometry); scopeTypeRaw=\(geometry.scopeType.rawValue)"
    }
    let traceLines = traceRecords.map { record -> String in
      let outcome: String
      if record.error != nil { outcome = "snapshotThrew" }
      else if let observedAt = record.observedAt, observedAt >= deadline { outcome = "lateSampleDiscarded" }
      else if record.returned == nil { outcome = "notReadyReset" }
      else if record.previous != record.returned { outcome = "geometryChangedReset" }
      else { outcome = "qualifyingStateUnchanged" }
      let fresh = record.freshSave.map { snapshot in
        "type=\(snapshot.elementType.rawValue) id=\(snapshot.identifier) enabled=\(snapshot.isEnabled) frame=\(snapshot.frame)"
      } ?? "nil"
      let inputState = record.inputSnapshot.map { snapshot in
        let children = snapshot.children.map {
          "type=\($0.elementType.rawValue) id=\($0.identifier) label=\($0.label) value=\(String(describing: $0.value)) selected=\($0.isSelected)"
        }.joined(separator: " | ")
        return "type=\(snapshot.elementType.rawValue) id=\(snapshot.identifier) label=\(snapshot.label) value=\(String(describing: snapshot.value)) selected=\(snapshot.isSelected) children=[\(children)]"
      } ?? "nil"
      return "round=\(record.round) stage=\(record.stage) outcome=\(outcome)"
        + "\ninputSnapshot={\(inputState)}"
        + "\nappSnapshotStart=\(String(describing: record.appSnapshotStartedAt)) appSnapshotEnd=\(String(describing: record.appSnapshotFinishedAt)) hittabilityStart=\(String(describing: record.hittabilityStartedAt))"
        + "\nfreshSaveStart=\(String(describing: record.freshSaveStartedAt)) freshSaveEnd=\(String(describing: record.freshSaveFinishedAt)) observedAt=\(String(describing: record.observedAt))"
        + "\nexpectedSaveFrame=\(String(describing: record.expectedSaveFrame)) freshSave={\(fresh)}"
        + "\nprevious={\(geometryText(record.previous))} returned={\(geometryText(record.returned))}"
        + "\nstableSinceBefore=\(String(describing: record.stableSinceBefore)) stableSinceAfter=\(String(describing: record.stableSinceAfter)) error=\(String(describing: record.error))"
    }
    let traceHeader = "deadline=\(deadline) totalRounds=\(traceTotal) retained=\(traceRecords.count) discarded=\(traceTotal - traceRecords.count)"
    let attachment = XCTAttachment(string: ([traceHeader] + traceLines).joined(separator: "\n\n"))
    attachment.name = "native-modal-action-readiness-failure-trace"
    attachment.lifetime = .keepAlways
    add(attachment)
    XCTFail("The native modal action must settle within one shared 5-second readiness budget. \(lastState)")
    return false
  }

}
