import Foundation
import GRDB
import LorvexDomain
import LorvexStore
import LorvexSync
import LorvexCloudNativeCore
import XCTest

/// Executes the unmodified released174 Apply engine against real HTTP envelopes.
/// The acceptance runner supplies captured pages; it never projects payloads here.
public final class Released174HTTPCompatibilityTests: XCTestCase {
  private struct Page: Decodable { let envelopes: [SyncEnvelope] }

  private func page(_ variable: String) throws -> [SyncEnvelope] {
    let value = try XCTUnwrap(ProcessInfo.processInfo.environment[variable],
      "A captured HTTP page is required")
    return try JSONDecoder().decode(Page.self,
      from: Data(contentsOf: URL(fileURLWithPath: value))).envelopes
  }

  public func testExistingTaskAppliesHTTPUpdateVisibly() throws {
    XCTAssertEqual(LorvexVersion.payloadSchemaVersion, 5,
      "This probe must execute the actual released174 core")
    let initial = try XCTUnwrap(page("LORVEX_LEGACY_INITIAL_PAGE").first {
      $0.entityType == .task
    })
    let updated = try XCTUnwrap(page("LORVEX_LEGACY_UPDATED_PAGE").first {
      $0.entityType == .task && $0.entityId == initial.entityId
    })
    XCTAssertEqual(initial.payloadSchemaVersion, 5)
    XCTAssertGreaterThan(updated.version, initial.version)
    try initial.validate().get()
    try updated.validate().get()
    XCTAssertTrue(try SyncPayloadTransportValidation.violations(for: updated).isEmpty)
    let payload = try XCTUnwrap(
      JSONSerialization.jsonObject(with: Data(updated.payload.utf8)) as? [String: Any])
    let status = try XCTUnwrap(payload["status"] as? String)
    let rich = try XCTUnwrap(payload["rich_content"] as? String)
    let store = try Bootstrap.store()
    let registry = EntityApplierRegistry(
      appliers: EntityApplierRegistry.defaultEntityAppliers())
    try store.writer.write { db in
      XCTAssertEqual(try Apply.applyEnvelope(db, registry: registry, envelope: initial), .applied)
      let result = try Apply.applyEnvelope(db, registry: registry, envelope: updated)
      print("RELEASED174_APPLY_RESULT \(result)")
      XCTAssertEqual(result, .applied,
        "A previously released client must visibly apply the HTTP update")
      XCTAssertEqual(try String.fetchOne(db, sql: "SELECT status FROM tasks WHERE id = ?",
        arguments: [initial.entityId]), status)
      XCTAssertEqual(try String.fetchOne(db, sql: "SELECT version FROM tasks WHERE id = ?",
        arguments: [initial.entityId]), updated.version.description)
      XCTAssertEqual(try String.fetchOne(db, sql: "SELECT rich_content FROM tasks WHERE id = ?",
        arguments: [initial.entityId]), rich)
    }
  }
}
