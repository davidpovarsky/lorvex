/// Version constants for the Lorvex system — the single source of truth for
/// sync protocol, schema management, and UI display.
public enum LorvexVersion {
  /// Application version string.
  public static let appVersion = "1.0.0"
  /// Payload schema version for sync envelopes.
  public static let payloadSchemaVersion: UInt32 = 6

  /// Only tasks carrying explicit releases need v6. The two routine
  /// preferences need v4, and other ordinary writes keep their v3 shape.
  public static func compatiblePayloadVersion(
    for kind: EntityKind, id: String, version: UInt32 = payloadSchemaVersion,
    hasTaskRecurrenceReleases: Bool = false
  ) -> UInt32 {
    // v5 is the shipped iTorah rich-content contract. The upstream
    // recurrence release field is additive in v6 on this product's wire.
    let compatibleVersion: UInt32
    if version == 6, !(kind == .task && hasTaskRecurrenceReleases) {
      compatibleVersion = 5
    } else {
      compatibleVersion = version
    }
    if compatibleVersion == 5 {
      if kind == .task || kind == .taskReminder { return 5 }
      return compatiblePayloadVersion(for: kind, id: id, version: 4)
    }
    if compatibleVersion == 4,
      !(kind == .preference
        && (id == PreferenceKeys.prefMorningRoutine || id == PreferenceKeys.prefEveningRoutine))
    {
      return 3
    }
    return compatibleVersion
  }
}
