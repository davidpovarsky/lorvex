import {CloudError} from './store.mjs';
import {entityKinds, payloadContract} from './payload.mjs';

export const SYNC_SCHEMA_HEADER = 'x-lorvex-payload-schema-version';
const RELEASED_SCHEMA = 5;
const RELEASE_HISTORY_SCHEMA = 6;

// Builds through174 send no capability header. Refuse ambiguous declarations
// before a write can commit; a capability is not part of the write intent.
export function syncPayloadCapability(request) {
  const headers = request.rawHeaders ?? [];
  let count = 0;
  for (let index = 0; index < headers.length; index += 2)
    if (headers[index].toLowerCase() === SYNC_SCHEMA_HEADER) count++;
  const value = request.headers[SYNC_SCHEMA_HEADER];
  if (count > 1 || (value !== undefined &&
      (typeof value !== 'string' || !/^[1-9][0-9]{0,2}$/.test(value))))
    throw new CloudError(400, 'invalid_sync_payload_capability');
  if (value === undefined) return RELEASED_SCHEMA;
  const capability = Number(value);
  // Match the existing validateEnvelope wire ceiling in store.mjs (1…104).
  if (capability < RELEASED_SCHEMA || capability > 104)
    throw new CloudError(400, 'unsupported_sync_payload_capability');
  return capability;
}

// Frozen contracts005/006 differ only by task.recurrence_release_versions.
// Tests compare every entity and operation inventory. Other006 entity shapes
// are byte-preserving005 views. Unknown future generations/fields stay labeled
// as received, allowing the original native future-record fence to hold them.
export function projectSyncEnvelope(envelope, capability) {
  if (capability >= RELEASE_HISTORY_SCHEMA ||
      envelope.payload_schema_version !== RELEASE_HISTORY_SCHEMA ||
      !entityKinds.has(envelope.entity_type) ||
      !['upsert', 'delete'].includes(envelope.operation)) return envelope;
  let payload;
  try { payload = JSON.parse(envelope.payload); } catch { return envelope; }
  const fields = payloadContract.entities[envelope.entity_type]?.fields;
  if (!payload || typeof payload !== 'object' || Array.isArray(payload) ||
      !fields || Object.keys(payload).some(key => !Object.hasOwn(fields, key)))
    return envelope;
  let wirePayload = envelope.payload;
  if (envelope.entity_type === 'task' &&
      Object.hasOwn(payload, 'recurrence_release_versions')) {
    delete payload.recurrence_release_versions;
    wirePayload = JSON.stringify(payload);
  }
  return {...envelope, payload_schema_version: RELEASED_SCHEMA, payload: wirePayload};
}

export function projectSyncChanges(page, capability) {
  return {...page, envelopes: page.envelopes.map(row => projectSyncEnvelope(row, capability))};
}

export function projectSyncPush(response, capability) {
  return {...response, results: response.results.map(result => result.winner
    ? {...result, winner: projectSyncEnvelope(result.winner, capability)} : result)};
}
