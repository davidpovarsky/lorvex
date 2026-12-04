# Live Hanlin task overview

The task overview in the mobile Hanlin conversation reads the original
MobileStore's Core service, even before a chat tool has run. It is a view of
current tasks. Historical get_summary payloads remain unchanged in the original
Hanlin activity history.

## Data contract

The read uses the same all-status, no-list, no-priority, no-text query and
200-task limit as get_summary. It retains the Core's task order and IDs.
The caption reports the number loaded and total matching tasks. When the page
is truncated, a separate caption makes clear that charts and groups describe
the loaded sample. The overview does not infer whole-database bucket counts.

Status and priority buckets carry the original typed domain values. Selecting
a bar or its accessible bucket button filters that loaded page and exposes real
task rows. In particular, the exact Open bucket is distinct from In Progress;
it does not substitute the Core's broader actionable "open" query.

## Live behavior and original actions

The view reloads when MobileStore.taskWorkspaceRevision or the original
account-generation scope changes. Refresh reads the Core again directly, so a
person can inspect current data without making an AI request. A request token
rejects late page and error results, including an account-generation ABA and
a replaced refresh. Cancelled reads do not enter the diagnostic mapper.

Create reuses MobileVisualTaskCreateSheet with the existing per-presentation
editor admission. Opening a row uses MobileStoreRouteView for the original
task detail and rich editor. Closing retains the original rich-content save
coordinator. Completion and reopening use performVisualTaskAction; status
buttons acquire their per-task, per-scope pending slot synchronously before
scheduling the asynchronous operation. No task engine, schema, SDK, Host tool,
or persistence implementation is added or replaced.

A real read failure uses the original user-facing error classifier and
diagnostic sink, retaining the last valid same-scope page. A successful retry
clears the transient read failure. An already-dispatched diagnostic is not
rolled back by a later account change, but its old copy cannot replace the
new account's view.

## Focused acceptance

MobileTaskOverviewTests contains six new contracts using the original
SwiftLorvexCoreService and isolated temporary SQLite databases:

- Five distinct status buckets and three typed priorities; an actual 205-task
  database proves the 200-task sample, total, truncation and canonical order.
- Original Store creation/completion/reopening and a second Core connection's
  edit reach the live projection and remain present after reopening SQLite.
  The existing revision key and an explicit same-key refresh are both checked.
- A held real page cannot publish after account-generation ABA.
- A newer real read wins over an older held page; explicit cancellation retains
  the last accepted page without logging a false error.
- An explicitly injected GRDB read error uses safe copy and the actual
  diagnostic database; cancellation stays quiet and retry clears the failure.
- A diagnostic already dispatched under a valid account cannot publish its
  late message into a replacement account.

These tests do not claim native chart gestures, sheet presentation, VoiceOver,
or iPhone/iPad acceptance. The original App target must also compile because
the integration changes the executable's Hanlin wrapper and callsite.
Existing workspace, editor, error, Host and Calendar suites retain their own
exact source and evidence attribution.
