import Foundation
import LorvexCore
import TaskVisualizationKit
import Testing
@testable import LorvexMobile

@MainActor
struct MobileTaskWorkspaceCalendarPreferencesTests {
  private func fixture() throws -> (suite: String, defaults: UserDefaults, store: MobileStore) {
    let suite = "workspace-calendar-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    return (suite, defaults, MobileStore(core: try SwiftLorvexCoreService.inMemory(), defaults: defaults))
  }

  @Test func legacyPresentationAcceptsCalendarAndRestoresItInARecreatedStore() throws {
    let fixture = try fixture()
    defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
    let owner = fixture.store.taskWorkspacePreferences
    owner.selectAccount("account-a")
    let empty = owner.snapshot(accountID: "account-a", rootTaskID: "task-a")
    let legacy = Data(
      #"{"formatVersion":1,"collapsedLaneIDs":["open"],"timelineViewport":{"zoom":4,"centerDate":800000000}}"#.utf8)
    fixture.defaults.set(legacy, forKey: empty.storageKey)
    let original = owner.snapshot(accountID: "account-a", rootTaskID: "task-a")
    #expect(original.isWritable)
    #expect(original.presentationState.calendarPresentation == TaskCalendarPresentationState())
    #expect(fixture.defaults.data(forKey: empty.storageKey) == legacy)

    let calendar = TaskCalendarPresentationState(
      displayMode: .calendar, span: .week,
      visibleDate: Date(timeIntervalSinceReferenceDate: 810_000_000),
      selectedDate: Date(timeIntervalSinceReferenceDate: 810_086_400))
    var proposed = original.presentationState
    proposed.calendarPresentation = calendar
    #expect(owner.setPresentationState(proposed, from: original, visibleLaneIDs: ["open"]))
    let reopenedDefaults = try #require(UserDefaults(suiteName: fixture.suite))
    let reopened = MobileStore(
      core: try SwiftLorvexCoreService.inMemory(), defaults: reopenedDefaults
    ).taskWorkspacePreferences
    reopened.selectAccount("account-a")
    let restored = reopened.snapshot(accountID: "account-a", rootTaskID: "task-a")
    #expect(restored.isWritable)
    #expect(restored.presentationState.calendarPresentation == calendar)
    #expect(restored.presentationState.collapsedLaneIDs == ["open"])
    #expect(restored.presentationState.timelineViewport == original.presentationState.timelineViewport)
    #expect(
      reopened.snapshot(accountID: "account-a", listID: "task-a").presentationState.calendarPresentation
        == TaskCalendarPresentationState())
    #expect(
      reopened.snapshot(accountID: "account-a").presentationState.calendarPresentation
        == TaskCalendarPresentationState())
  }

  @Test func embeddedAndExpandedCalendarChangesMergeWithoutErasingBoardOrTimeline() throws {
    let fixture = try fixture()
    defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
    let owner = fixture.store.taskWorkspacePreferences
    let embedded = owner.binding(accountID: nil, visibleLaneIDs: ["open"])
    let expanded = owner.binding(accountID: nil, visibleLaneIDs: ["open"])
    embedded.wrappedValue = .init(
      collapsedLaneIDs: ["open"], timelineViewport: .init(zoom: 3),
      calendarPresentation: .init(displayMode: .calendar))
    let day = Date(timeIntervalSinceReferenceDate: 810_000_000)
    // This stale binding still shows its initial Timeline/month state. Changing
    // the calendar range and day must preserve the peer's display choice.
    expanded.wrappedValue = .init(
      calendarPresentation: .init(span: .week, visibleDate: day, selectedDate: day))
    let merged = owner.snapshot(accountID: nil).presentationState
    #expect(merged.collapsedLaneIDs == ["open"])
    #expect(merged.timelineViewport.zoom == 3)
    #expect(
      merged.calendarPresentation
        == .init(
          displayMode: .calendar, span: .week, visibleDate: day, selectedDate: day))

    // The first binding has not read the second one's new week/date. A board
    // change must carry them forward; a fresh explicit reset can still clear them.
    embedded.wrappedValue = .init(
      timelineViewport: .init(zoom: 3), calendarPresentation: .init(displayMode: .calendar))
    let afterBoardChange = owner.snapshot(accountID: nil)
    #expect(afterBoardChange.presentationState.collapsedLaneIDs.isEmpty)
    #expect(afterBoardChange.presentationState.calendarPresentation == merged.calendarPresentation)
    var reset = afterBoardChange.presentationState
    reset.calendarPresentation = .init()
    #expect(owner.setPresentationState(reset, from: afterBoardChange, visibleLaneIDs: ["open"]))
    #expect(owner.snapshot(accountID: nil).presentationState.calendarPresentation == TaskCalendarPresentationState())
    #expect(owner.snapshot(accountID: nil).presentationState.timelineViewport.zoom == 3)
  }

  @Test func malformedOrFutureCalendarRecordsRemainUntouched() throws {
    let fixture = try fixture()
    defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
    let owner = fixture.store.taskWorkspacePreferences
    let original = owner.snapshot(accountID: nil)
    let calendars = [
      #"null"#,
      #"{"displayMode":"future","span":"month"}"#,
      #"{"displayMode":"calendar","span":"year"}"#,
      #"{"displayMode":"calendar","span":"week","future":true}"#,
      #"{"displayMode":"calendar"}"#,
      #"{"displayMode":"calendar","span":"month","visibleDate":1e100}"#,
      #"{"displayMode":"calendar","span":"month","selectedDate":"invalid"}"#,
    ]
    for calendar in calendars {
      let data = Data(
        ("{\"formatVersion\":1,\"collapsedLaneIDs\":[\"keep\"],"
          + "\"timelineViewport\":{\"zoom\":2},\"calendarPresentation\":" + calendar + "}").utf8)
      fixture.defaults.set(data, forKey: original.storageKey)
      #expect(!owner.snapshot(accountID: nil).isWritable)
      #expect(
        !owner.setPresentationState(
          .init(calendarPresentation: .init(displayMode: .calendar)),
          from: original, visibleLaneIDs: ["keep"]))
      #expect(fixture.defaults.data(forKey: original.storageKey) == data)
    }
  }

  @Test func invalidMutableCalendarDatesCannotReplaceTheLastValidRecord() throws {
    let fixture = try fixture()
    defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
    let owner = fixture.store.taskWorkspacePreferences
    let initial = owner.snapshot(accountID: nil)
    #expect(
      owner.setPresentationState(
        .init(calendarPresentation: .init(displayMode: .calendar, span: .week)),
        from: initial, visibleLaneIDs: []))
    let saved = owner.snapshot(accountID: nil)
    let bytes = try #require(fixture.defaults.data(forKey: saved.storageKey))
    let invalidDates = [
      Date(timeIntervalSinceReferenceDate: .nan),
      Date(timeIntervalSinceReferenceDate: .infinity),
      Date.distantPast.addingTimeInterval(-1),
      Date.distantFuture.addingTimeInterval(1),
    ]
    for date in invalidDates {
      for changeSelectedDate in [false, true] {
        var proposed = saved.presentationState
        if changeSelectedDate {
          proposed.calendarPresentation.selectedDate = date
        } else {
          proposed.calendarPresentation.visibleDate = date
        }
        #expect(!owner.setPresentationState(proposed, from: saved, visibleLaneIDs: []))
        #expect(fixture.defaults.data(forKey: saved.storageKey) == bytes)
      }
    }
    #expect(owner.snapshot(accountID: nil).presentationState == saved.presentationState)
  }
}
