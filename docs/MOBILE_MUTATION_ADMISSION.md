# Mobile task mutation admission

A visual action can lose its captured account, window, or read scope while a
read inside the original task mutation lease is suspended. Its caller must
recheck that scope after the read and before dispatching a mutating Core API.

The internal `MobileStore.TaskMutationAdmissionError.revokedBeforeDispatch`
marks only that pre-write decision. The canonical `mutateTaskReturningTask`
wrapper returns false for that marker without replacing the current global
error, writing a diagnostic, changing caches, or entering the post-write fan-out.
The original deferred `endMutation` releases the lease and retains its existing
settlement-waiter behavior.

A caller must never throw this marker after dispatching a write. Ordinary
errors, including `CancellationError`, retain the original user-facing
classification and diagnostics. A write that committed retains its normal
success receipt even if its subsequent Today read fails. The original write
receipt, refresh ordering, publication and mutation exclusion remain unchanged.

The visual consumer belongs to the existing VIZ owner and is not edited here.
That owner must use its original admission scope, recheck it immediately before
Core dispatch, and qualify the real account/window race separately. This change
adds a narrow contract to the original wrapper; it does not make arbitrary
operations or cancellation errors safe to suppress.

## Source and native scope

Base: `5213e0465544557e73f1a9ef27f94c93ac61cc7b`, tree
`fc1f05e6b02378f7ede4931133d0ad0a886365d7`.

The baseline added the enum declaration and frozen fixture while leaving the
original wrapper/catch byte-identical. It is a contract baseline, not an
unchanged historical commit. Its runtime source SHA-256 is
`3b50d943f69abd46d69d4bf48296e8e54ed056cab1f786bbc5fef3e5abc23087`.
Removing only the candidate typed catch exactly reproduces that baseline.
Candidate runtime SHA-256:
`285a48106d40ccd272ed533126398cb3ec1a710810b31cb7d01194c73a17303c`.

The same fixture ran on both versions:
`9f05f160ecbfdb03a23c90d30cf20c32625ce09f4317afc5a788961b2fa9ae35`.
It uses the original SwiftLorvexCoreService with a synthetic in-memory database
and the existing StubCoreService seams. The original stub file is unchanged.
The initial prepared fixture was corrected before either native execution so
its existing suspended-read hook was actually reachable.

| Contract | Cases | Baseline | Candidate |
| --- | ---: | --- | --- |
| Task-specific and unscoped explicit revocation preserves presentation and diagnostics | 2 | Fail | Pass |
| Revocation after a real suspended read prevents dispatch, excludes a duplicate and releases the lease | 1 | Fail | Pass |
| Ordinary error and ordinary cancellation retain existing reporting | 2 | Pass | Pass |
| Committed write remains successful despite subsequent Today-read failure | 1 | Pass | Pass |

The suspended-read case proves eventual settlement. Its separate waiter task is
not guaranteed to register before the read gate is released; this packet does
not claim deterministic coverage of an already-registered suspended waiter.

Both executions compiled the original Apple package with Swift 6.4 on arm64
macOS 27.0. Each bound 3,571 application inputs and 3,682 target inputs before
and after execution. Only the runtime catch changed between phases; the six
cases and their assertions remained frozen. The baseline compiled in 1,428.03
seconds and its four functions/six cases ran in 0.500 seconds. The candidate
executed once, exited zero, and its four functions/six cases passed in 0.522
seconds. These runtimes are observations, not a performance qualification.

## Preserved counter and preparation failures

The candidate native controller incorrectly counted the final
`Test run ... passed` summary as a fifth function. Its receipt therefore remains
`FAIL_SETUP_OR_GATE_NEEDS_CLASSIFICATION`, despite the native process exiting
zero and all six cases passing. That original result is immutable.

A separate read-only classifier requires the opening quote after `Test`, all
four exact function names, both Boolean argument pairs, zero failure events,
the original successful native exit, identical source bindings and an empty
owned POSIX session. It accepted the existing run without another compiler or
test invocation. The initial counter failure is not rewritten as success.

The first baseline Products preservation attempt stopped before copying because
this Mac Python lacks `os.listxattr`. That failure is retained. The corrected
preserver reused the already-qualified project helper for Darwin
`listxattr/getxattr` with `XATTR_NOFOLLOW=1`, bound to the original SDK header.
No service restart, permission change or foreign process signal was used.

## Evidence

Evidence packet: `lorvex-predispatch-revocation-ffe07f-20261204`.
The operational handoff records its original native and retained evidence
locations. Machine-specific paths are kept outside the published repository.

| Evidence | SHA-256 |
| --- | --- |
| Native baseline result | `34a20eb648b730f33b5ecaad0b12005b0f3702cfdb2ae0c742cd3aed6e63c0ef` |
| Native baseline raw log | `54237577bd6bc2241af22ef3722b27de93b65039886f07eb236ea75a7e8616f3` |
| Baseline classification | `6829d86424e4b5ba083398ac4c5ead8ae1d1acb0f1b6cdeee284e8403e8e4e66` |
| Original candidate counter-failure result | `096fd3cbd0ae525795c2cee90dd20cedcd5e89949be3dcab96fe2caab3d95657` |
| Candidate raw log | `494b71e1f16a4d58a69709e2f14b756114985896424635fff01a227a994243c0` |
| Separate candidate classification | `e9019d95fbdec0382f8e30ba5bed7d20f8936b3743f412ba7777f3f8e3825e10` |
| Baseline Products preservation | `dde100dec7f0b89c5847c5bb26d9d8d30d89b7891d2dc630b4724fb1964bb929` |
| Candidate Products preservation | `35bd44ea8af1f5f0528e2dd374753bfed5e9868165c754ee71b8ab03529d8528` |
| Narrow candidate source peer | `5776a81b953b7dcccb2e6b5bc24d0448ead650acfe13860a7d40fd2c4ed91c26` |

Both original native sessions closed. Baseline and candidate Products are
preserved independently at `baseline-products` and `candidate-products`.
Each has 2,723 entries and 1,809 regular files. Source/copy/source manifests
match for bytes, modes, ownership, modification times, BSD flags, raw extended
attributes, symlink targets and internal hardlink groups; regular-file inodes
are independent. The baseline and candidate manifests are respectively
`cfb72d37461e51eda3be57f7251a1e64bb4d9b9ab818827dc2fe3286c2e95899`
and
`82004710aced7feb55b50f05e1e23bba59b87f0c53b8a02417ba2ba6baf67058`.

This packet qualifies this wrapper change on the stated source and SDK inputs.
It does not accept a later combined source automatically. Full-28, UI/device,
consumer account/window races, production and TestFlight remain separate gates.
