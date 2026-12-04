# Calendar native persistence acceptance

This is one new, independent XCTest method for the Calendar entry points added to the shared task workspace. It is separate from the original workspace, Hanlin, Matrix, rich-content, SDK and release matrices.

## Exact scope

The test is TaskWorkspaceCalendarPersistenceTests/testCalendarPlannedDueAndCompletionPersistAcrossColdRelaunch in the LorvexMobileUITests target. Its controller selects only this method for four configurations: iPhone portrait and iPad landscape, each in English and Hebrew. The source begins from the qualified visualization composition at commit 017ec30e4877524f3c06a8a8cff4bb927ab59b36. A later source composition must preserve this fixture and bind the exact consumed product source before execution.

The fixture uses the real application, normal welcome Skip action, Tasks destination, visual workspace and original task create editor. It creates three independent ordinary tasks through actual native UI interaction. It obtains their canonical task IDs from the existing task-open accessibility identifiers. It supplies no demo or in-memory task engine, direct database edits, account credentials, fake task values or replacement Core service. Cloud synchronization is explicitly off in the fresh test device.

The Create/Save readiness helper is copied from the original TaskWorkspaceIntegrationTests native geometry and stable-readiness contract. Its final failure is returned to the new case so the outer failure handler can capture PNG and accessibility evidence before throwing. The original method and all old assertions are unchanged. The date switch uses the actual nested native switch and verifies its value before Save or Cancel; it does not inject the control value.

## Real actions and persistence

The three tasks initially receive a due date through the original shared date editor. The test then:

1. Opens Calendar Month and verifies the live agenda contains the same three task IDs.
2. Cancels a planned-date edit, then saves the planned date while preserving the independent due date.
3. Cancels a due-date clear, then saves it and verifies the task leaves that day's live agenda.
4. Completes a different task through the Calendar inspector and verifies its accessible completed state.
5. Changes Week/Month, moves to the next and previous period, selects a different empty day, and navigates away and back.
6. Terminates the actual application process, launches it again, verifies Calendar/Week/exact-day restoration, and opens the original task detail/table to verify the same IDs, planned date, due date and completion.

Dates in this new case cover nil and the current local Gregorian day. It does not claim arbitrary date-picker selection, timed appointments, recurrence, cloud convergence or release acceptance. Native cases must actually execute before any device, gesture, layout, RTL or persistence PASS is reported.

## Independent observation

A private, source-bound controller observes eight nonce-bound checkpoints: seeded, planned-cancelled, planned-saved, date-cancelled, date-cleared, completed, presentation and reopened.

The observer resolves only the fresh simulator UUID created by that controller. It opens the real group.com.itorah.lorvex container and Lorvex/db.sqlite with SQLite URI mode=ro, PRAGMA query_only=ON and one consistent read transaction. It reads actual schema and type-preserving rows, verifies zero SQL changes and rolls back/closes. It performs no SQLite writes, backup, migration, raw WAL copying or product mutation.

The existing read-only helper supplies only generic value typing, canonical hashing and row decoding. Its GSD-specific path and schema functions are not used. The Lorvex wrapper is explicitly qualified against the original DbLocator, schema, task update/lifecycle operations, task register/payload contracts and local sequence counter.

The proof checks all three task rows and IDs, the canonical task upsert payloads and their row versions, human audit records, local change sequence and independent relation rows. It compares Cancel and presentation/reopen hashes across complete task, outbox, relation, audit and local-counter rows. A mutation must change the actual task and its coalesced outbox payload, preserve unrelated tasks and queues, append the original human audit record, and increment the canonical local sequence. Queue count growth is not used as evidence because the original outbox coalesces pending upserts.

Calendar preferences are separately read from the actual application's standard UserDefaults plist. Only the original nil-account/nil-root/nil-list hashed scope key is interpreted. Its stored JSON Data must preserve Calendar, Week and the exact selected/visible dates before and after cold reopen. The observer does not write preferences or call synchronization. A short bounded read observes the real persisted value, retaining its raw bytes and hash.

All raw snapshots remain private. Observer errors retain the actual snapshot and explicitly fail the native checkpoint. They cannot be converted into PASS by a rendered screenshot or a successful compiler exit.

## Build, execution and custody

Before native execution, the independent source/controller review must bind the new fixture, observer, original generic reader, original runtime closure helper, notification readiness helper and final controller manifest. Source, package pins, original Hanlin SDK and generated project inputs are checked against the exact committed composition. The original app and UI-test target are built once for the joined source under the assigned cache lease.

The controller freezes and hashes the complete app, test runner and xctestrun product set. The four new method executions use that same immutable build, fresh owned simulators and actual native PNG/accessibility/xcresult evidence. Every owned simulator is shut down and retained for review; no unrelated simulator is touched. Test failures, setup failures and cleanup failures remain separately recorded. Previous native test results remain attributed to their original source commits.

At initial commit this file is a source contract, not a native PASS. Exact runtime results, original logs, source manifests, artifact hashes, screenshots and private read-only snapshots are recorded in the project's private evidence lane and closed custody receipts.
