# Local Hanlin invocation admission

The local Lorvex Host can suspend while loading a task before changing its dependencies. The original SDK's dispatcher invalidation calls the Host's cancellation method; that operation does not itself cancel the Swift task performing the lookup. A context can also change and return to the same value while the lookup is suspended.

The Host now captures a local epoch, context and invocation ID once at entry. Each context replacement rotates the epoch. Local native mutation cases recheck that captured admission immediately before entering the original Core mutator, including after the dependency lookup. A revoked invocation stopped at that boundary returns a correlated `notDispatched` receipt.

The scope covers the fourteen non-rich local write aliases: task creation and update, five task lifecycle actions, planning, dependency add/remove, event/list creation, and habit complete/uncomplete. The original Core transactions, validation, audit trail, outbox and task IDs remain in use.

## Receipts and refresh

- Cached receipts require the current request context and the receipt context to agree. A truthful same-context cached result is returned before cancellation checks, so a later cancellation cannot relabel a committed write.
- Success and failure results from an older epoch cannot refill the cleared local cache.
- Once the original Core mutator has been entered, its existing failure/uncertainty behavior is retained. A later context reset does not roll back or relabel a committed operation.
- A successful write still invokes the original `didWrite` refresh once. Cached replay does not invoke it again.
- Remote tool invocation keeps its existing path. Its private perform call omits the optional local admission, so local cancellation and epoch checks do not alter remote behavior.

## Focused regression coverage

`LorvexHanlinLocalAdmissionTests` uses the original Host, SDK dispatcher, Core service and SQLite storage. Its fixture installs a statement trace on the original writer and uses deterministic rendezvous points; deadlines only bound fixture failures.

The four methods cover:

1. Dispatcher invalidation after approval while a dependency lookup is held, with the operation's Swift task still uncancelled. The row, dependency rows, sync outbox, audit trail and local sequence must stay unchanged.
2. Context A → B → A during that lookup, followed by a valid current operation, direct Host replay, wrong-context replay and replay after later cancellation.
3. Late successful and failed reads after context replacement, including a valid current-context probe using the same synthetic invocation ID.
4. Context replacement after a task lifecycle commit while the original final task read is held. A second original Core connection, opened before the rendezvous is armed, proves the actual persisted task, outbox, audit and sequence before the reset. The SDK must retain the original committed receipt and the Host must perform exactly one refresh.

The affected existing gate is `LorvexHanlinAgentTests.approvedCreateAndIdempotentReplay`. A focused acceptance run selects these five methods; it does not rerun the unrelated native product matrices.

## Retained boundary

`set_rich_content` calls the original rich document adapter, which has its own awaited lookup before saving. This change does not fence that adapter's internal suspension and does not claim to close that separately owned rich-content boundary. The SDK, rich adapter, Core/Store engine, editor, dependency pins and project configuration are unchanged.
