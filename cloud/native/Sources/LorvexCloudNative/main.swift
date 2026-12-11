import Foundation
import LorvexCloudNativeCore
#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif

do {
  // Bounded stdin and JSON stdout only. Operational diagnostics go to stderr.
  let limit = 32 * 1024 * 1024
  var input = Data()
  while let chunk = try FileHandle.standardInput.read(upToCount: 64 * 1024), !chunk.isEmpty {
    guard input.count + chunk.count <= limit else {
      throw NativeError.invalidRequest("snapshot exceeds 32 MiB")
    }
    input.append(chunk)
  }
  let request = try JSONDecoder().decode(NativeRequest.self, from: input)
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.sortedKeys]
  let output: Data
  if request.action == NativeTaskTagsRead.action {
    output = try encoder.encode(NativeTaskTagsRead.execute(request))
  } else if request.action == NativeCalendarEventRead.action {
    output = try encoder.encode(NativeCalendarEventRead.execute(request))
  } else if request.action == NativeCalendarTimelineRead.action {
    output = try encoder.encode(NativeCalendarTimelineRead.execute(request))
  } else if request.action == NativeHabitOrderRead.action {
    output = try encoder.encode(NativeHabitOrderRead.execute(request))
  } else if request.action == NativeDailyBriefingRead.action {
    output = try encoder.encode(NativeDailyBriefingRead.execute(request))
  } else if ["complete_habit", "uncomplete_habit"].contains(request.action) {
    output = try encoder.encode(NativeExecutor.executeHabit(request))
  } else {
    output = try encoder.encode(NativeExecutor.execute(request))
  }
  guard output.count <= limit else { throw NativeError.invalidRequest("result exceeds 32 MiB") }
  FileHandle.standardOutput.write(output)
  FileHandle.standardOutput.write(Data([0x0a]))
} catch {
  // No user payload, identifiers, or secrets are echoed in process diagnostics.
  FileHandle.standardError.write(Data("canonical lifecycle operation rejected: \(type(of: error))\n".utf8))
  exit(1)
}
