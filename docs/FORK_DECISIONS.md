# Fork decisions

Deliberate differences from upstream and the reasons for them. Read this before
changing or reverting existing behavior. Started with the upstream merge of
2026-12-22 (`6c5159b6`); earlier decisions are not collected here. Upstream's own
design decisions are in `docs/decisions/`.

## `rich_content` is fenced in MCP responses
- **What:** `rich_content` is listed in `SecurityFencing.userContentKeys`.
- **Why:** it holds text the user wrote, and it was returned to AI clients unfenced.
- **If undone:** user text can be read as instructions; the MCP fencing sweep test fails.

## Separator-only text clears a prose field
- **What:** `UnicodeHygiene.sanitizeMultilineText` returns an empty string for text made only of line separators and invisible characters.
- **Why:** upstream turns U+2028 and U+2029 into a line feed. The account server and inbound apply refuse a lone line feed as blank.
- **If undone:** such an edit is refused instead of clearing the field; `cloud/native` tests fail.

## Open, for the owner: habit tally above a lowered goal
- **What:** the branch follows upstream: lowering a goal leaves an existing higher tally alone. Our earlier rule trimmed it to the goal.
- **Why:** upstream's `MobileHabitDayTests` requires it, and it keeps recorded check-ins.
- **Mixed versions:** the account server still trims when its own `complete_habit` tool runs for that day. It writes one newer row and does not flip back.
- **To restore our rule:** revert `c935d7b1` alone. The reverted state has not been tested.
