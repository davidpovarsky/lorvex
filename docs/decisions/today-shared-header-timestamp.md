# Today header uses the existing mobile timeline

## Scope and observed problem

This candidate is based on 8a501a762c15c0f22c84c8fb6f9e2c69f6eb99e5.
Its product source matches frozen 6dcb2ec79d0edbc5f6a981503bf665e8f06e569e;
the inherited Hebrew action-picker fixture correction remains intact.

The original Today case failed to obtain a responsive native interface.
A separate normal-app observation also showed repeated initial SwiftUI layout
updates without XCTest. The retained sample includes TimelineView update
frames, which motivates this bounded change but does not establish causality.

## Data flow

MobileStoreTodayView already updates its page, work cue and schedule from a
TimelineView(.everyMinute) context.date. It now passes that same real Date as
MobileTodayPage.environmentDate. The mobile header receives that date through
TodayEnvironmentHeader(now:) and renders the original content without owning a
second nested timeline. This does not substitute the planner's optional
preview-minutes fixture for the provider clock.

The no-argument TodayEnvironmentHeader() initializer remains available to the
macOS TodayColumn and retains the original per-minute TimelineView. The
timestamp mode is fixed by the caller; normal minute ticks update the supplied
Date while keeping that mode stable.

Only the timestamp source and its forwarding change. Header content, SunArc,
city controls, forecast validity and actions are identical after substituting
the supplied date for the old timeline date. The environment scope, background
timeline, weather-popup timeline, original providers, settings, refresh task,
accessibility identifiers and all list/sheet interactions are unchanged.

## Qualification boundary

The source receipt verifies the extracted header content and both mobile
forwarding changes against the base, plus unchanged package/lock inputs.
TodayEnvironmentIntegrationTests.swift remains byte-for-byte SHA-256
41978308f598b889e40b4057804352edc7b5c0800dd972602685419610db0a1b,
including the English selector, launch arguments, assertions and per-step
timeouts. The existing external 1200-second native case budget is not changed.

No Apple build, native success, CPU improvement or resolved cause is claimed by
this source change. The parent owner will qualify the exact candidate through
the original build and bounded normal-app/native protocols. A negative outcome
must retain this observation and leave the original failure open.
