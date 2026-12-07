import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {readFileSync, writeFileSync, existsSync} from 'node:fs';
import path from 'node:path';
import {execFile} from 'node:child_process';
import {acceptanceFixture} from '../acceptance-fixture.mjs';

const digest = bytes => createHash('sha256').update(bytes).digest('hex');
const evidence = process.env.LORVEX_RELEASED_EVIDENCE;
const command = JSON.parse(process.env.LORVEX_RELEASED_SWIFT_COMMAND ?? 'null');
const source = process.env.LORVEX_RELEASED_SOURCE;
const current = process.env.LORVEX_CANONICAL_CORE_EXECUTABLE;
const expectedCurrent = process.env.LORVEX_RELEASED_CURRENT_SHA256;
const probeArtifacts = JSON.parse(process.env.LORVEX_RELEASED_PROBE_ARTIFACTS ?? 'null');

test('released174 visibly reads, edits, retries and reopens while a current native client preserves006 history and rich bytes',
  {timeout: 120000}, async t => {
    assert.ok(evidence && source && current && expectedCurrent && command?.length && probeArtifacts,
      'Run the qualified released-client acceptance runner; all original artifacts are required');
    assert.equal(digest(readFileSync(current)), expectedCurrent);
    for (const [file, sha256] of Object.entries(probeArtifacts))
      assert.equal(digest(readFileSync(file)), sha256);
    const f = await acceptanceFixture(t);
    f.advance(Date.now() - f.clock());
    const user = await f.register('released174-durable@example.invalid');
    const token = user.access_token;
    const account = f.app.store.authenticate(token).account_id;
    const output = (name, value) => {
      const file = path.join(evidence, name + '.json');
      writeFileSync(file, JSON.stringify(value, null, 2) + '\n');
      return file;
    };
    const captured = {};
    const runs = [];
    const raw = async (route, body = null, capability) => {
      const response = await f.request(route, body, {token,
        ...(capability === undefined ? {} : {headers: {'X-Lorvex-Payload-Schema-Version': String(capability)}})});
      assert.equal(response.status, 200, JSON.stringify(response.value));
      return response.value;
    };
    const tool = async (name, args) => {
      const response = await raw('/v1/tools/call', {name, arguments: args});
      assert.equal(response.isError, false, JSON.stringify(response));
      return JSON.parse(response.content[0].text);
    };
    const created = await tool('create_task', {
      title: 'משימה מקורית — العربية 😀',
      rich_source: 'Original rich document / stable bytes',
      rich_plain_text: 'שמור محفوظ 😀',
      request_id: 'released174-durable-create',
    });
    const id = created.task.id;
    const initial = await raw('/v1/sync/changes?cursor=0');
    const initialTask = initial.envelopes.find(e => e.entity_type === 'task' && e.entity_id === id);
    assert.ok(initialTask);
    assert.equal(initialTask.payload_schema_version, 5);
    const rich = JSON.parse(initialTask.payload).rich_content;
    assert.ok(rich);
    captured.initial = output('initial-http', initial);
    const hlc = delta => String(f.clock() + delta).padStart(13, '0') + '_0000_abcdefabcdefabcd';
    const releases = [{authorized_through: hlc(10),
      successor_id: '019ad4b2-0000-7000-8000-000000000112'}];
    const version = hlc(20);
    const history = {...initialTask, version, payload_schema_version: 6,
      device_id: 'current-history-peer', payload: JSON.stringify({...JSON.parse(initialTask.payload),
        version, recurrence_release_versions: releases})};
    assert.equal((await raw('/v1/sync/push', {envelopes: [history],
      request_id: 'released174-current-history',
      expected_versions: {['task:' + id]: initialTask.version}}, 6)).results[0].status, 'accepted');
    const beforeStart = await raw('/v1/sync/changes?cursor=0', null, 6);
    f.advance(1000);
    await tool('start_task', {id, request_id: 'released174-current-start'});
    const route = '/v1/sync/changes?cursor=' + beforeStart.cursor;
    const canonicalUpdate = await raw(route, null, 6);
    const legacyUpdate = await raw(route);
    assert.equal(canonicalUpdate.envelopes.length, 1);
    assert.equal(canonicalUpdate.envelopes[0].payload_schema_version, 6);
    assert.equal(legacyUpdate.envelopes[0].payload_schema_version, 5);
    assert.equal(JSON.parse(legacyUpdate.envelopes[0].payload).status, 'in_progress');
    captured.canonical = output('canonical-update-http', canonicalUpdate);
    captured.legacy = output('legacy-update-http', legacyUpdate);
    const database = path.join(evidence, 'released174.sqlite');
    assert.equal(existsSync(database), false, 'A new acceptance directory is required');
    const oldOutbox = path.join(evidence, 'old-outbox.json');
    const replayOutbox = path.join(evidence, 'old-replayed-outbox.json');
    const probe = async (label, method, updatePath, expectedExit = 0, extra = {}) => {
      const env = {...process.env, LORVEX_LEGACY_SOURCE: source,
        LORVEX_LEGACY_INITIAL_PAGE: captured.initial,
        LORVEX_LEGACY_UPDATED_PAGE: updatePath,
        LORVEX_LEGACY_DATABASE: database,
        LORVEX_LEGACY_OUTBOX: oldOutbox,
        LORVEX_LEGACY_REPLAY_OUTBOX: replayOutbox, ...extra};
      // Keep the real HTTP server event loop active while the old client runs.
      const run = await new Promise(resolve => execFile(command[0],
        [...command.slice(1), '--filter', method],
        {env, encoding: 'utf8', timeout: 60000, maxBuffer: 4 * 1024 * 1024},
        (error, stdout, stderr) => resolve({stdout, stderr,
          status: error ? (Number.isInteger(error.code) ? error.code : null) : 0,
          error: error && !Number.isInteger(error.code) ? error : undefined})));
      const text = (run.stdout ?? '') + (run.stderr ?? '');
      writeFileSync(path.join(evidence, label + '.log'), text);
      assert.equal(run.error, undefined, run.error?.message);
      assert.equal(run.status, expectedExit, text);
      if (expectedExit === 0)
        assert.match(text, /Executed 1 test, with 0 failures/);
      else {
        assert.match(text, /schemaTooNew\(remoteVersion: 6, localVersion: 5\)/);
        assert.match(text, /Executed 1 test, with 3 failures/);
      }
      runs.push({label, method, exit: run.status, logSHA256: digest(text)});
    };
    const visible = 'Released174HTTPCompatibilityTests/testExistingTaskAppliesHTTPUpdateVisibly';
    await probe('red-original006', visible, captured.canonical, 1);
    await probe('green-projected005', visible, captured.legacy);
    await probe('old-read-edit-reopen', 'Released174DurableSyncTests/testProjectedReadEditAndDurableOutbox', captured.legacy);
    const submitted = JSON.parse(readFileSync(oldOutbox));
    assert.equal(submitted.envelopes.length, 1);
    const oldEnvelope = submitted.envelopes[0];
    assert.equal(oldEnvelope.payload_schema_version, 5);
    assert.equal(Object.hasOwn(JSON.parse(oldEnvelope.payload), 'recurrence_release_versions'), false);
    const body = {envelopes: submitted.envelopes, request_id: 'released174-durable-old-edit',
      expected_versions: {['task:' + id]: legacyUpdate.envelopes[0].version}};
    output('old-push-intent', body);
    const accepted = await raw('/v1/sync/push', body);
    assert.equal(accepted.results[0].status, 'accepted');
    const beforeReplay = {
      changes: f.app.store.all('SELECT * FROM changes WHERE account_id=? ORDER BY seq', account),
      receipts: f.app.store.all('SELECT * FROM receipts WHERE account_id=? ORDER BY request_id', account),
      entities: f.app.store.all('SELECT * FROM entities WHERE account_id=? ORDER BY entity_type,entity_id', account),
    };
    // Discard the first network reply. A separate original-client process opens
    // its real SQLite database and recovers precisely the unacknowledged outbox.
    await probe('old-process-restart', 'Released174DurableSyncTests/testPendingOutboxSurvivesProcessRestart', captured.legacy);
    assert.deepEqual(JSON.parse(readFileSync(replayOutbox)), submitted);
    const retried = await raw('/v1/sync/push', {...body,
      envelopes: JSON.parse(readFileSync(replayOutbox)).envelopes});
    assert.deepEqual(retried, accepted);
    const receiptPath = output('old-confirmed-receipt', retried);
    for (const [table, order] of [['changes', 'seq'], ['receipts', 'request_id'], ['entities', 'entity_type,entity_id']])
      assert.deepEqual(f.app.store.all('SELECT * FROM ' + table + ' WHERE account_id=? ORDER BY ' + order, account),
        beforeReplay[table], 'An identical retry may not mutate ' + table);
    const legacyHistory = await raw('/v1/sync/changes?cursor=0');
    const historicalEcho = legacyHistory.envelopes.find(e => e.entity_type === oldEnvelope.entity_type &&
      e.entity_id === oldEnvelope.entity_id && e.version === oldEnvelope.version);
    assert.deepEqual(historicalEcho, oldEnvelope,
      'Released174 reconciliation must find its exact historical envelope, including payload bytes');
    const modern = await raw('/v1/sync/changes?cursor=0', null, 6);
    const currentTask = modern.envelopes.filter(e => e.entity_type === 'task' && e.entity_id === id).at(-1);
    const currentPayload = JSON.parse(currentTask.payload);
    assert.equal(currentTask.payload_schema_version, 6);
    assert.equal(currentPayload.title, 'עריכת Build174 לאחר קבלת העדכון');
    assert.equal(currentPayload.rich_content, rich);
    assert.deepEqual(currentPayload.recurrence_release_versions, releases);
    assert.equal(currentTask.version, oldEnvelope.version);
    f.advance(3000);
    const paused = await tool('pause_task', {id, request_id: 'released174-current-after-restart'});
    assert.equal(paused.task.status, 'open');
    assert.equal(paused.task.title, currentPayload.title);
    assert.equal(paused.task.rich_content, rich);
    assert.deepEqual(paused.task.recurrence_release_versions, releases);
    const afterCurrent = await raw('/v1/sync/changes?cursor=' + modern.cursor);
    const afterCurrentPath = output('legacy-after-current-http', afterCurrent);
    await probe('old-confirm-receipt-read-reopen',
      'Released174DurableSyncTests/testConfirmedReceiptAndNextUpdateSurviveAnotherRestart',
      afterCurrentPath, 0, {LORVEX_LEGACY_CONFIRMED_RECEIPT: receiptPath});
    for (const [file, sha256] of Object.entries(probeArtifacts))
      assert.equal(digest(readFileSync(file)), sha256, 'Original compiled probes stay immutable throughout RED/GREEN/restart');
    assert.equal(digest(readFileSync(current)), expectedCurrent);
    output('acceptance-result', {
      releasedClientSource: '3d87d0a59c7666ed87c8b47d233fd918e961726e',
      currentHelperSHA256: expectedCurrent, runs,
      originalCoreReadAndEdit: true, actualHTTPProjection: true,
      originalSQLiteProcessRestart: true, exactDurableOutboxReplay: true,
      exactLegacyHistoricalEnvelope: true, canonical006HistoryPreserved: true,
      richBytesPreserved: true, releasedPayload005Unchanged: true,
      originalHelperRefusalNotModified: true,
      oldOutboxSHA256: digest(readFileSync(oldOutbox)),
      replayOutboxSHA256: digest(readFileSync(replayOutbox)),
      databaseSHA256: digest(readFileSync(database)),
      originalProbeArtifacts: probeArtifacts,
    });
  });
