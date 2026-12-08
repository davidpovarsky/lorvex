#if DEBUG && os(iOS)
import Darwin
import Dispatch
import Foundation

/// Opt-in diagnostic phases only. Never records documents, writer keys or accounts.
@MainActor
public enum LorvexRichSaveNavigationTrace {
  public enum Phase: String {
    case coordinatorInitialized, writerRegistered, writerDetached
    case commitJoined, commitJoinCompleted, commitStarted
    case sdkCommitBegin, sdkCommitEnd, writerDrainBegin, writerDrainEnd
    case commitPendingRejected, commitAccepted, commitFailed, commitFinished
    case navigationCompound, navigationRequested, navigationSynchronous
    case navigationTaskEntered, navigationCommitAccepted, navigationSuperseded
    case navigationFailureObserved, navigationErrorReported
    case navigationActionBegin, navigationActionEnd
    case doneEntered, doneGuardAccepted, doneGuardRejected
    case presentationGroupDisappear, presentationGroupInvalidated
    case presentationAdmissionCreation, presentationAssigned
    case sheetBindingRejected, sheetBindingNil
    case dismissEntered, dismissInvalidationReturned, sheetCleared
  }

  private static let maximumPhases = 512
  private static let maximumBytes = 1_048_576
  private static var attemptedInstallation = false
  private static var state: State?

  private final class State {
    let handle: FileHandle
    let runID: String
    let processID: Int
    var context: UInt64 = 0
    var sequence = 0
    var phases = 0
    var bytes = 0
    var previousWriteNanoseconds: UInt64 = 0
    var stopped = false

    init(handle: FileHandle, runID: String, processID: Int) {
      self.handle = handle
      self.runID = runID
      self.processID = processID
    }
  }

  public static func makeContext() -> UInt64 {
    guard let state = installedState(), !state.stopped else { return 0 }
    state.context += 1
    return state.context
  }

  public static func record(
    _ phase: Phase, context: UInt64, request: UInt64? = nil,
    generation: UInt64, writerCount: Int, pendingWriterCount: Int,
    isCommitting: Bool, writerOrdinal: Int? = nil
  ) {
    guard context != 0, let state, !state.stopped else { return }
    guard state.phases < maximumPhases else {
      append(["kind": "limitReached", "reason": "phaseLimit"], to: state, reserved: true)
      state.stopped = true
      return
    }
    state.phases += 1
    var fields: [String: Any] = [
      "kind": "phase", "phase": phase.rawValue, "context": context,
      "generation": generation, "writerCount": writerCount,
      "pendingWriterCount": pendingWriterCount, "isCommitting": isCommitting
    ]
    if let request { fields["request"] = request }
    if let writerOrdinal { fields["writerOrdinal"] = writerOrdinal }
    append(fields, to: state)
  }

  private static func installedState() -> State? {
    if attemptedInstallation { return state }
    attemptedInstallation = true
    let environment = ProcessInfo.processInfo.environment
    guard environment["LORVEX_RICH_SAVE_NAVIGATION_TRACE"] == "1",
      let rawID = environment["LORVEX_RICH_SAVE_TRACE_ID"],
      let uuid = UUID(uuidString: rawID),
      let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
    else { return nil }
    do {
      try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
    } catch { return nil }
    let runID = uuid.uuidString
    let processID = Int(ProcessInfo.processInfo.processIdentifier)
    let file = caches.appendingPathComponent("lorvex-rich-save-\(runID)-\(processID).jsonl")
    let descriptor = Darwin.open(file.path, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o600))
    guard descriptor >= 0 else { return nil }
    let installed = State(
      handle: FileHandle(fileDescriptor: descriptor, closeOnDealloc: true),
      runID: runID, processID: processID)
    state = installed
    append([
      "kind": "installed", "maximumPhases": maximumPhases,
      "maximumBytes": maximumBytes, "contentRecorded": false
    ], to: installed)
    return installed
  }

  private static func append(
    _ fields: [String: Any], to state: State, reserved: Bool = false
  ) {
    guard !state.stopped else { return }
    let began = DispatchTime.now().uptimeNanoseconds
    var row = fields
    row["schema"] = "lorvex-rich-save-navigation-trace-v1"
    row["runID"] = state.runID
    row["pid"] = state.processID
    row["sequence"] = state.sequence
    row["utcUnixSeconds"] = Date().timeIntervalSince1970
    row["monotonicNanoseconds"] = began
    row["previousWriteNanoseconds"] = state.previousWriteNanoseconds
    do {
      var data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
      data.append(0x0A)
      let limit = maximumBytes - (reserved ? 0 : 1_024)
      guard state.bytes + data.count <= limit else {
        if !reserved {
          append(["kind": "limitReached", "reason": "byteLimit"], to: state, reserved: true)
        }
        state.stopped = true
        return
      }
      try state.handle.write(contentsOf: data)
      state.bytes += data.count
      state.sequence += 1
      state.previousWriteNanoseconds = DispatchTime.now().uptimeNanoseconds - began
    } catch {
      // A diagnostic write failure never changes product control flow.
      // Missing/partial records must remain incomplete in the external collector.
      state.stopped = true
    }
  }
}
#endif
