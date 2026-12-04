# Honor the declared MCP argument fields

## Problem and behavior

Every existing cloud tool declares an object input schema with
additionalProperties set to false. The argument validator nevertheless used
the JavaScript in operator to look up fields on the schema properties object.
That operator also finds inherited Object.prototype names. Ordinary JSON
fields such as constructor, __proto__, toString, hasOwnProperty, valueOf and
toLocaleString therefore bypassed the existing unknown_argument check.

Real authenticated HTTP calls on the original source demonstrated five
unexpected writes: task creation through MCP and REST, task update, list
creation and event creation. Each wrote a change, audit entry and request
receipt. A read accepted an undeclared field, and a previously accepted valid
request plus an undeclared field reached receipt reconciliation instead of
argument rejection. The tests do not modify any object prototype.

The product change is one predicate in validateTool:

    Object.hasOwn(props, key)

Only properties declared directly in the existing schema are recognized.
Unknown fields receive the original unknown_argument_<field> error:
MCP returns its existing HTTP 200 tool-error envelope, and the REST tool
endpoint returns HTTP 422. No schema field or tool is removed.

## Preserved contracts and explicit limits

Required-field checks still run first. Declared fields retain their existing
type/range validation and evaluation order. Authentication and scope checks
remain in the original HTTP server before tool invocation. Valid calls,
ordinary unknown-field errors and valid request replay retain their behavior.

The keyword strings remain valid values for declared title, notes and tag
fields. Task rich-content bytes remain unchanged by an ordinary allowed update.
No parser, Unicode rule, payload projection, fingerprint, receipt, queue,
native helper, SDK, account store or permission implementation changed.

An invalid request carrying an undeclared prototype-named field is now rejected
before receipt lookup, like every other undeclared field. Any historical receipt
from such an invalid request is retained; this change does not rewrite or delete
it. This intentionally tightens the previously inconsistent behavior for inputs
outside the already published schema.

The demonstrated issue is schema enforcement. These tests do not claim a
prototype-pollution exploit, authentication bypass or arbitrary code execution.
They exercise real JSON requests; broader behavior for caller-constructed
in-process objects with custom prototypes is outside this correction.

## Actual source-bound evidence

Base: 53072090ea946ed44dd56116fe8a4c1b1b54db6b.
The original server and store are used unchanged with fresh in-memory SQLite,
loopback HTTP and synthetic accounts. Each fixture also retains another
account's task. State comparisons hash all ten existing tables, sqlite_sequence,
the total_changes counter and in-memory HLC state; credential rows are never
printed into the logs.

| Phase | Actual result |
| --- | --- |
| Original source | 11 functions: 7 failed, 4 passed, zero skipped |
| Corrected source, identical test bytes | 11/11 passed, zero skipped |

The seven original failures comprise five writes that the declared schema
should have rejected, one read that accepted an undeclared field, and one
request-reconciliation error-order mismatch. The four controls cover ordinary
unknown fields on both HTTP surfaces, valid fields and literal keyword values,
required/type error order, and authentication precedence.

The unchanged tests also verify exact valid replay after a rejected request,
no row/sequence/HLC/receipt/audit effects on rejection, current rich-content
preservation, and account isolation. No original broad suite, accepted soak,
native helper build or production load was repeated.

| Artifact | SHA256 |
| --- | --- |
| Original cloud/tools.mjs | 842ca566de2d9388427ed838b4d285abbc6e8c5ee6da6a8eeddc79a64e84f62c |
| Corrected cloud/tools.mjs | 85e3117b8d88c5285781ce04e5c6ae3e093ecdb3e1b6faefc8e4ce1ffa2ff0f8 |
| Identical RED/GREEN test | 6a2b8688bafb91455ad2415b731318cef6495160bb399d734d1f85b65e69fc5a |
| Original RED log | c925980c271aa748ef319f52ea135f35c456ff1ea1ae92f3a8083b5edeecdda6 |
| Corrected GREEN log | e6beb6521bea33da16bea9a127ab32fb494f3bc5f9547eb41c01a87393418381 |

Command:

    node --test cloud/tool-schema-properties.test.mjs

Original RED completed 2026-12-04 11:51:28 UTC; corrected GREEN completed
11:52:14 UTC, each with its actual terminal exit code and source hashes.
Detailed receipts, source-gate results and independent review are retained at:

    /mnt/development/projects/evidence/lorvex-tool-schema-own-properties-ffe07f-20261204

This delivery is a focused cloud validation correction. Application acceptance,
personal ChatGPT authorization, live deployment and TestFlight remain tracked
separately.
