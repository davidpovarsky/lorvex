import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import {readFileSync} from 'node:fs';
import {acceptanceFixture} from './test-support/acceptance-fixture.mjs';
import {payloadContract, projectServerPayload} from './payload.mjs';
import {projectSyncEnvelope, SYNC_SCHEMA_HEADER} from './sync-wire.mjs';

const headers = capability => ({[SYNC_SCHEMA_HEADER]: String(capability)});
const date = '2026-12-07T00:00:00.000Z';
const taskID = '019ad4b2-0000-7000-8000-000000000111';
const successorID = '019ad4b2-0000-7000-8000-000000000112';
const hlc = n => String(Date.parse(date) + n).padStart(13, '0') + '_0000_abcdefabcdefabcd';
const wire = (n, schema = 6, patch = {}) => ({
  entity_type: 'task', entity_id: taskID, operation: 'upsert',
  version: hlc(n), payload_schema_version: schema, device_id: 'schema-capability-test',
  payload: JSON.stringify({...projectServerPayload('task', {
    title: 'משימה עם היסטוריה', status: 'open', list_id: 'inbox', defer_count: 0,
    created_at: date, rich_content: '{"source":"שמור محفوظ 😀"}',
  }, taskID, hlc(n)), ...patch}),
});
const releases = [{authorized_through: hlc(10), successor_id: successorID}];
const seeded = async t => {
  const f = await acceptanceFixture(t);
  const user = await f.register('version-capability@example.invalid');
  const token = user.access_token;
  const account = f.app.store.authenticate(token).account_id;
  f.app.store.receive(account, wire(20, 6, {recurrence_release_versions: releases}));
  return {...f, account, token};
};
const pull = (f, capability) => f.request('/v1/sync/changes?cursor=0', null,
  {token: f.token, ...(capability === undefined ? {} : {headers: headers(capability)})});
const canonical = f => ({
  entities: f.app.store.all('SELECT * FROM entities ORDER BY account_id,entity_type,entity_id'),
  changes: f.app.store.all('SELECT * FROM changes ORDER BY seq'),
  receipts: f.app.store.all('SELECT * FROM receipts ORDER BY account_id,request_id'),
});
const rawRequest = (f, method, rawHeaders, body) => new Promise((resolve, reject) => {
  const bytes = body === undefined ? undefined : JSON.stringify(body);
  const request = http.request({
    host: '127.0.0.1', port: f.app.server.address().port, method,
    path: '/cloud/v1/sync/' + (method === 'GET' ? 'changes?cursor=0' : 'push'),
    headers: ['Host', '127.0.0.1', 'Authorization', 'Bearer ' + f.token, ...rawHeaders,
      ...(bytes === undefined ? [] : ['Content-Type', 'application/json',
        'Content-Length', String(Buffer.byteLength(bytes))])],
  }, response => {
    let text = '';
    response.setEncoding('utf8');
    response.on('data', chunk => { text += chunk; });
    response.on('end', () => {
      try { resolve({status: response.statusCode, value: JSON.parse(text)}); }
      catch (error) { reject(error); }
    });
  });
  request.on('error', reject);
  request.setTimeout(5000, () => request.destroy(new Error('HTTP fixture timeout')));
  request.end(bytes);
});

test('all frozen006 entity and operation inventories project exactly to005 by removing the one introduced field', () => {
  const old = JSON.parse(readFileSync(new URL('../schema/sync_payload/005.json', import.meta.url)));
  const current = structuredClone(payloadContract);
  assert.equal(old.payload_schema_version, 5);
  assert.equal(current.payload_schema_version, 6);
  assert.equal(current.field_evolution['task.recurrence_release_versions'].introduced_in, 6);
  delete current.entities.task.fields.recurrence_release_versions;
  current.entities.task.operations.upsert.optional_keys =
    current.entities.task.operations.upsert.optional_keys.filter(k => k !== 'recurrence_release_versions');
  assert.deepEqual(current.entities, old.entities, 'Every non-task entity and delete shape stays identical');
  assert.deepEqual(current.shadow_reserved_keys, old.shadow_reserved_keys);
});

test('legacy HTTP pulls receive005 views while capable clients and canonical history retain006', async t => {
  const f = await seeded(t);
  const preference = {entity_type: 'preference', entity_id: 'timezone', operation: 'upsert',
    version: hlc(21), payload_schema_version: 6, device_id: 'schema-capability-test',
    payload: JSON.stringify({key: 'timezone', value: '"UTC"', updated_at: date, version: hlc(21)})};
  f.app.store.receive(f.account, preference);
  const before = canonical(f);
  const modern = await pull(f, 6);
  assert.equal(modern.status, 200);
  assert.deepEqual(modern.value.envelopes, f.app.store.changes(f.account, 0).envelopes);
  for (const capability of [undefined, 5]) {
    const legacy = await pull(f, capability);
    assert.equal(legacy.status, 200);
    assert.equal(legacy.headers.get('vary'), SYNC_SCHEMA_HEADER);
    assert.equal(legacy.value.cursor, modern.value.cursor);
    assert.equal(legacy.value.has_more, modern.value.has_more);
    assert.ok(legacy.value.envelopes.every(row => row.payload_schema_version === 5));
    const task = JSON.parse(legacy.value.envelopes[0].payload);
    assert.equal(Object.hasOwn(task, 'recurrence_release_versions'), false);
    const modernTask = JSON.parse(modern.value.envelopes[0].payload);
    delete modernTask.recurrence_release_versions;
    assert.deepEqual(task, modernTask);
    assert.equal(legacy.value.envelopes[1].payload, preference.payload, 'Non-task payload bytes are unchanged');
    for (let i = 0; i < legacy.value.envelopes.length; i++)
      for (const key of ['entity_type', 'entity_id', 'operation', 'version', 'device_id'])
        assert.equal(legacy.value.envelopes[i][key], modern.value.envelopes[i][key]);
  }
  assert.deepEqual((await pull(f, 7)).value, modern.value);
  const other = await f.register('version-other@example.invalid');
  assert.deepEqual((await f.request('/v1/sync/changes', null, {token: other.access_token})).value.envelopes, []);
  assert.deepEqual(canonical(f), before, 'Serialization never rewrites canonical rows/history/receipts');
});

test('fresh and cached push winners project per caller while the canonical receipt and write fingerprint remain immutable', async t => {
  const f = await seeded(t);
  const stale = wire(5, 5);
  for (const [first, second, id] of [[undefined, 6, 'legacy-first-stale-001'], [6, undefined, 'modern-first-stale-001']]) {
    const body = {envelopes: [stale], request_id: id,
      expected_versions: {['task:' + taskID]: null}};
    const send = capability => f.request('/v1/sync/push', body,
      {token: f.token, ...(capability === undefined ? {} : {headers: headers(capability)})});
    const response = await send(first);
    assert.equal(response.status, 200);
    assert.equal(response.value.results[0].status, 'stale');
    assert.equal(response.value.results[0].winner.payload_schema_version, first ?? 5);
    const saved = f.app.store.get('SELECT response FROM receipts WHERE account_id=? AND request_id=?', f.account, id).response;
    const cached = JSON.parse(saved);
    assert.ok(cached.request_fingerprint);
    assert.equal(cached.sync_response.results[0].winner.payload_schema_version, 6);
    assert.deepEqual(JSON.parse(cached.sync_response.results[0].winner.payload).recurrence_release_versions, releases);
    const before = canonical(f);
    const replay = await send(second);
    assert.equal(replay.status, 200);
    assert.equal(replay.value.results[0].winner.payload_schema_version, second ?? 5);
    assert.deepEqual(canonical(f), before);
    assert.equal(f.app.store.get('SELECT response FROM receipts WHERE account_id=? AND request_id=?', f.account, id).response, saved);
  }
});

test('unknown future generations and unrepresented006 fields are never silently down-labeled', async t => {
  const f = await seeded(t);
  const future = wire(30, 7, {future_semantics: {opaque: true}});
  f.app.store.receive(f.account, future);
  const ambiguous = wire(40, 6, {unknown_field: 'retain unknown meaning', recurrence_release_versions: releases});
  f.app.store.receive(f.account, ambiguous);
  const page = await pull(f);
  assert.equal(page.status, 200);
  assert.deepEqual(page.value.envelopes.slice(-2), [future, ambiguous]);
  const tombstone = {...wire(50, 6), operation: 'delete', payload: JSON.stringify({version: hlc(50)})};
  assert.deepEqual(projectSyncEnvelope(tombstone, 5), {...tombstone, payload_schema_version: 5});
  assert.deepEqual(projectSyncEnvelope({...future, payload_schema_version: 104}, 5),
    {...future, payload_schema_version: 104});
});

test('malformed, unsupported and duplicate capability headers fail before push mutations', async t => {
  const f = await seeded(t);
  const body = {envelopes: [wire(30, 5)], request_id: 'invalid-capability-no-write'};
  const before = canonical(f);
  for (const value of ['', '0', '4', '05', '-5', '5.0', '5, 6', '105', 'garbage'])
    for (const method of ['GET', 'POST']) {
      const response = await rawRequest(f, method, [SYNC_SCHEMA_HEADER, value], method === 'POST' ? body : undefined);
      assert.equal(response.status, 400, method + ' capability ' + value);
      assert.match(response.value.error, /^(invalid|unsupported)_sync_payload_capability$/);
    }
  for (const method of ['GET', 'POST']) {
    const response = await rawRequest(f, method,
      [SYNC_SCHEMA_HEADER, '5', 'X-Lorvex-Payload-Schema-Version', '5'],
      method === 'POST' ? body : undefined);
    assert.equal(response.status, 400, 'Even duplicate equal declarations are ambiguous');
    assert.equal(response.value.error, 'invalid_sync_payload_capability');
  }
  assert.deepEqual(canonical(f), before);
});

test('capability headers grant no account authorization and do not expand browser cross-origin access', async t => {
  const f = await seeded(t);
  const response = await f.request('/v1/sync/changes', null, {headers: headers(6)});
  assert.equal(response.status, 401);
  assert.equal(response.headers.get('access-control-allow-origin'), null);
  const legacy = await pull(f);
  assert.equal(legacy.headers.get('access-control-allow-origin'), null);
  assert.equal(legacy.headers.get('cache-control'), 'no-store');
});
