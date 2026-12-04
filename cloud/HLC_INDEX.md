# Account HLC lookup index

Every server-authored entity version queries the maximum stored version for its
account. The existing SQL ordered all account rows by `version DESC` while the
only entities index began with `(account_id, entity_type, entity_id)`. SQLite
therefore scanned the account and built a temporary sorting B-tree on every
write.

The additive, idempotent `idx_cloud_entities_hlc` index covers
`(account_id, version DESC)`. The query, timestamp/counter algorithm, account
filter, tombstone participation, auth/session code, and payloads are unchanged.
Existing databases acquire the index through the normal constructor's
`CREATE INDEX IF NOT EXISTS` initialization.

## Synthetic measurements

Two copies of the same 15,000-entity database were compared. The selected
account contained 10,000 tasks; each measurement made 100 calls.

| Check | Without index | With index |
| --- | --- | --- |
| Maximum-version lookups | 4,256.7 ms | 2.12 ms |
| Actual `writeEntity` updates | 4,158.9 ms | 365.8 ms |
| Index construction | — | 43.15 ms |

The measured write improvement was 11.37 times. This is a bounded synthetic
measurement, not a production service-level promise. SQLite changed from a
primary-key scan plus temporary sorting to a covering-index lookup. The
maximum version and every one of the 100 emitted HLC versions were identical.

The actual updated constructor was also tested against a separate populated
legacy database. Initial open and index creation took 40.93 ms; a second open
took 1.57 ms. Logical hashes of every user table were unchanged, and integrity
checks passed. Two focused tests cover repeated reopen, one-index idempotence,
query-plan use, account isolation, tombstone maxima, and counter carry.

Index creation writes schema/index pages and needs the database's ordinary
SQLite DDL lock. Production rollout must use its existing coordinated
deployment procedure. No production database was changed during development.
