import GRDB
import LorvexDomain

/// Current restore/export adaptation using backup v1's existing opaque payload
/// carrier. No v1 DTO, validation meaning, or clock is redefined.
enum NativeTaskGraphRichContent {
  static func exportShadows(
    _ db: Database, preserving shadows: [NativeTaskPayloadShadowSnapshot]
  ) throws -> [NativeTaskPayloadShadowSnapshot] {
    var result = Dictionary(
      uniqueKeysWithValues: shadows.map { ("\($0.entityType.asString):\($0.entityID)", $0) })
    for (kind, table, timestamp) in [
      (EntityKind.task, "tasks", "updated_at"),
      (EntityKind.taskReminder, "task_reminders", "created_at"),
    ] {
      for row in try Row.fetchAll(
        db, sql: "SELECT id, rich_content, version, \(timestamp) AS changed_at FROM \(table)")
      {
        let id: String = row["id"]
        let rich: String? = row["rich_content"]
        let key = "\(kind.asString):\(id)"
        let prior = result[key]
        var fields: [String: JSONValue] = [:]
        if let prior, case .object(let value) = JSONValue.parse(prior.rawPayloadJSON) {
          fields = value
        }
        // A known clear must replace an older opaque value, while unrelated
        // shadows retain their exact raw bytes when this feature is absent.
        guard rich != nil || fields["rich_content"] != nil else { continue }
        fields["rich_content"] = rich.map(JSONValue.string) ?? .null
        result[key] = NativeTaskPayloadShadowSnapshot(
          entityType: kind, entityID: id,
          baseVersion: try Hlc.parseCanonical(row["version"] as String),
          payloadSchemaVersion: max(5, prior?.payloadSchemaVersion ?? 5),
          rawPayloadJSON: try canonicalizeJSON(.object(fields)),
          sourceDeviceID: prior?.sourceDeviceID ?? "lorvex-rich-backup-v5",
          updatedAt: row["changed_at"])
      }
    }
    return result.values.sorted {
      ($0.entityType.asString, $0.entityID) < ($1.entityType.asString, $1.entityID)
    }
  }

  static func restoreKnownFields(
    _ snapshot: NativeTaskGraphSnapshot, into db: Database
  ) throws {
    for shadow in snapshot.payloadShadows
    where shadow.entityType == .task || shadow.entityType == .taskReminder {
      guard case .object(let fields) = JSONValue.parse(shadow.rawPayloadJSON),
        let value = fields["rich_content"]
      else { continue }
      let rich: String?
      switch value {
      case .null: rich = nil
      case .string(let raw):
        // Preserve future SDK versions byte-for-byte. Rendering/editing uses
        // the SDK's stricter decoder; a restore is not new document authorship.
        guard case .object = JSONValue.parse(raw) else {
          throw LorvexCoreError.validation(
            field: "rich_content", message: "The backed-up rich content is not a JSON document.")
        }
        rich = raw
      default:
        throw LorvexCoreError.validation(
          field: "rich_content", message: "The backed-up rich content must be a document or null.")
      }
      let table = shadow.entityType == .task ? "tasks" : "task_reminders"
      try db.execute(
        sql: "UPDATE \(table) SET rich_content = ? WHERE id = ?",
        arguments: [rich, shadow.entityID])
    }
  }
}
