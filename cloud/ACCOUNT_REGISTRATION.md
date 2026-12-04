# Concurrent ordinary account registration

## Product behavior

Concurrent registrations for the same normalized email now return the existing
409 account_exists response to callers that did not create the account, instead
of a generic 500 internal_error.

CloudStore.createAccount retains its original normalization, input validation,
early existing-account check, random account ID, 24-byte salt, scrypt parameters,
and successful account lookup. Only its INSERT now uses the existing SQLite
UNIQUE(email) constraint with targeted ON CONFLICT(email) DO NOTHING. A zero
insertion count becomes the existing account_exists error.

The conflict handling does not replace or update an existing account. Other
SQLite insertion failures propagate through the original error path. The
ordinary HTTP route still issues a session after createAccount returns.
Transaction behavior, the original five-second SQLite busy timeout, OAuth
grant/token policy, sync push and native code are unchanged.

## Actual original-source reproduction

The focused test starts independent operating-system processes, each running the
original createCloudServer HTTP handler and its own CloudStore SQLite connection
against one disposable synthetic database.

A test-only scheduler observes each real account lookup returning absent, then
pauses that caller before it returns to createAccount. Once all participants
have reported their actual absent read, the test releases them. No SQL result,
password hash, uniqueness constraint, HTTP response or token is mocked.

The six race cases use two, three and four processes, both with identical email
strings and with ordinary case/whitespace variants that normalize to one
identity. On the unmodified source every case produced one 201 response and one
or more 500 responses. Each losing server recorded:

    UNIQUE constraint failed: accounts.email

The original database already preserved one account and one session. The defect
was the public error mapping for the concurrent duplicate.

## Verification

Run:

    node --test --test-reporter=tap cloud/account-registration-process.test.mjs

Optionally set LORVEX_REGISTRATION_EVIDENCE_DIR to retain each private SQLite
fixture and the complete child process output/exit records.

| Source | Focused tests | Result |
| --- | --- | --- |
| Original store before product edit | 10 | 6 failed, 4 passed |
| Candidate, identical test bytes | 10 | 10 passed, zero skips |

Each run used 25 distinct child process IDs; every child exited normally and
reported closure. In each duplicate race the candidate produced exactly one
201 and the remaining 409 account_exists responses. Each losing connection
reported zero database changes; the winner inserted its account and one session.

The tests bind the returned winning access/refresh credentials to the stored
session hashes and the winning account, verify the original password through
the original login implementation, and make an actual authenticated account/me
request. They preserve the original scope and native-account session shape.

Additional controls cover four distinct concurrent accounts, an existing
account/verifier/session and rich task that must remain byte-for-byte unchanged,
six invalid ordinary signup inputs, and a real SQLite ABORT failure that must
remain an internal storage error rather than being classified as a duplicate.

Every fixture is reopened after all owned processes close and passes the
original SQLite integrity and foreign-key checks. Non-registration tables and
HLC state remain unchanged in the ordinary races. No performance comparison is
inferred from these correctness runs.

## Source and evidence binding

Base source:
d8d49695bc3bcdc1c23ecec35ce405e216a64402.

Original store SHA-256:
9c056ae88959c51e75ca18559d67ba378bbfc8f815140487c34109bf9487a19a.

Candidate store SHA-256:
110b5e53cce363227ed937c302d29b00784942e0920fd9487480c6961e51bbc5.

Executed test SHA-256 (identical during RED and GREEN):
7fa643c889ef45258076bce0be2332f03fc00ba685c2d99ab43729e4d3709d1a.

Final repository test SHA-256:
c351d430ab370cbf228e28a0f0e3d6f8d4e0788be12722a7976701414fab26ba.

After the functional runs, the public source checker flagged mixed-case reserved
email literals. The final test derives those same case variants from explicit
lowercase example.invalid constants. Mechanical inverse substitution restores
the executed test source, and Node verifies exact UTF-8 equality of all affected
runtime values. Assertions and product code are unchanged. The original failed
source gate and executed test are preserved; affected syntax/public source gates
are rerun. The 10/10 functional run remains bound to the executed SHA above.
The equality proof is fixture-representation-proof.json in the evidence directory.

Original RED TAP SHA-256:
f538a6da8f3594ca21636f4a7ef1ad3e061767d621ea6fbe3ffc872050d979e0.

Candidate GREEN TAP SHA-256:
05f37e9e00cbe979d464892e40b1a4a5852b5fed70684c64b3129d5763005770.

Evidence directory:

    /mnt/development/projects/evidence/lorvex-account-registration-ffe07f-20261204

It preserves both complete TAP logs, exact source/command/result receipts,
original source and test bytes, all process markers/outputs/exits, synthetic
database files, source gates and peer review.

The tests demonstrate separate local process behavior on disposable accounts.
They do not establish that a production race occurred or that account creation
and the later session insertion are one transaction. No production account,
personal login, live service, native build or held Unicode operation was used.
