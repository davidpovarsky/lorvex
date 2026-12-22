import Foundation

/// Storage/transport guard for the original Hanlin SDK document. The app uses
/// the SDK's renderer, editor and identity validator; the pure core keeps its
/// JSON opaque so future documents survive sync, backups and older clients.
public enum RichContentDocument {
  public static let maximumEscapedBytes = 120_000
  public static let maximumCombinedTaskTextBytes = 200_000

  /// Validate locally authored document shape and preserve every SDK field.
  /// No text sanitizer may rewrite source code, component IDs, or form state.
  public static func canonicalJSON(_ raw: String) throws -> String {
    guard case .object(let object) = JSONValue.parse(raw),
      object["schemaVersion"] == .int(1),
      case .string = object["source"],
      case .string = object["plainText"],
      case .object = object["snapshot"]
    else {
      throw ValidationError.message(
        "rich_content must be an original Hanlin document with schemaVersion 1, source, plainText and snapshot.")
    }
    let canonical = try canonicalizeJSON(.object(object))
    let bytes = PayloadByteBudget.canonicalEscapedUTF8Count(canonical)
    guard bytes <= maximumEscapedBytes else {
      throw ValidationError.message(
        "The rich document is too large to sync (\(bytes) escaped bytes; maximum \(maximumEscapedBytes)). Your changes have not been discarded."
      )
    }
    return canonical
  }

  public static func validateTaskBudget(
    body: String?, aiNotes: String?, richContent: String?
  ) throws {
    let bytes = [body, aiNotes, richContent].compactMap { $0 }.reduce(0) {
      $0 + PayloadByteBudget.canonicalEscapedUTF8Count($1)
    }
    guard bytes <= maximumCombinedTaskTextBytes else {
      throw ValidationError.message(
        "The task's notes, AI notes and rich document together are too large to sync (\(bytes) escaped bytes; maximum \(maximumCombinedTaskTextBytes)). Your changes have not been discarded."
      )
    }
  }

  /// A future document remains readable as its human fallback without losing
  /// its opaque state. This helper never creates or modifies a document.
  public static func plainText(_ raw: String?) -> String? {
    guard let raw, case .object(let object) = JSONValue.parse(raw),
      case .string(let text) = object["plainText"]
    else { return nil }
    return text
  }
}
