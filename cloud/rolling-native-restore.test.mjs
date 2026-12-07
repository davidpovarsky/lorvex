import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {copyFileSync, readFileSync, readdirSync, statSync, writeFileSync} from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {spawnSync} from 'node:child_process';
import {createCloudServer} from './server.mjs';
import {acceptanceFixture, issuer} from './test-support/acceptance-fixture.mjs';

const original = process.env.LORVEX_ROLLING_ORIGINAL_EXECUTABLE;
const current = process.env.LORVEX_ROLLING_CURRENT_EXECUTABLE;
const expectedCurrent = process.env.LORVEX_ROLLING_CURRENT_SHA256;
const evidence = process.env.LORVEX_ROLLING_EVIDENCE;
const originalSHA = '348ae15242aed935de43f4a9f5bc8f672bdc7a228984cfadecac17c51d3be0a8';
const digest = bytes => createHash('sha256').update(bytes).digest('hex');
const python = (script, args) => {
  const out = spawnSync('python3', ['-c', script, ...args], {
    encoding: 'utf8', timeout: 15000, maxBuffer: 1024 * 1024,
  });
  assert.equal(out.status, 0, out.stderr || out.error?.message);
  return JSON.parse(out.stdout);
};
const snapshot = file => python([
  'import hashlib,json,sqlite3,sys',
  'db=sqlite3.connect("file:"+sys.argv[1]+"?mode=ro",uri=True)',
  'try:',
  ' integrity=db.execute("PRAGMA integrity_check").fetchone()[0]',
  ' assert integrity=="ok"',
  ' tables=[r[0] for r in db.execute("SELECT name FROM sqlite_master WHERE type=\\\'table\\\' ORDER BY name")]',
  ' counts={n:db.execute("SELECT count(*) FROM "+n).fetchone()[0] for n in tables}',
  ' digest=hashlib.sha256("\\n".join(db.iterdump()).encode()).hexdigest()',
  ' print(json.dumps({"integrity":integrity,"counts":counts,"logicalSHA256":digest}))',
  'finally: db.close()',
].join('\n'), [file]);

test('offline v5 native writes and current v6 writes retain history through HTTP replay and populated WAL restore',
  {skip: !original || !current, timeout: 45000}, async t => {
    const helperHashes = {original: digest(readFileSync(original)), current: digest(readFileSync(current))};
    assert.equal(helperHashes.original, originalSHA, 'Use the immutable original binary');
    assert.ok(expectedCurrent, 'The accepted current helper SHA-256 is required');
    assert.equal(helperHashes.current, expectedCurrent);
    const f = await acceptanceFixture(t);
    f.advance(Date.now() - f.clock());
    const users = [await f.register('rolling-native-owner@example.invalid'),
      await f.register('rolling-native-other@example.invalid')];
    const token = users[0].access_token;
    const account = f.app.store.authenticate(token).account_id;
    const otherAccount = f.app.store.authenticate(users[1].access_token).account_id;
    const create = {name: 'create_task', arguments: {title: 'משימה עם היסטוריה',
      rich_source: 'Original rich document', rich_plain_text: 'שמור محفوظ 😀',
      request_id: 'rolling-create-original'}};
    const created = await f.request('/v1/tools/call', create, {token});
    assert.equal(created.status, 200);
    assert.equal(created.value.isError, false);
    const taskID = JSON.parse(created.value.content[0].text).task.id;
    const read = async (acting = token, request = f.request) => {
      const result = await request('/v1/sync/changes?cursor=0', null,
        {token: acting, headers: {'X-Lorvex-Payload-Schema-Version': '6'}});
      assert.equal(result.status, 200);
      const latest = new Map();
      for (const envelope of result.value.envelopes) latest.set(envelope.entity_type + ':' + envelope.entity_id, envelope);
      return [...latest.values()];
    };
    const taskWire = rows => {
      const row = rows.find(row => row.entity_type === 'task' && row.entity_id === taskID);
      assert.ok(row);
      return row;
    };
    const push = async (body, acting = token, request = f.request) => {
      const response = await request('/v1/sync/push', body,
        {token: acting, headers: {'X-Lorvex-Payload-Schema-Version': '6'}});
      assert.equal(response.status, 200, JSON.stringify(response.value));
      assert.ok(response.value.results.every(row => row.status === 'accepted'), JSON.stringify(response.value));
      return response.value;
    };
    const preUpgradeSnapshot = await read();
    const initial = taskWire(preUpgradeSnapshot);
    assert.equal(initial.payload_schema_version, 5, 'Ordinary writes retain released v5');
    const rich = JSON.parse(initial.payload).rich_content;
    assert.ok(rich, 'Use real rich-document bytes');
    const foreign = {...initial, device_id: 'rolling-other-account',
      payload: JSON.stringify({...JSON.parse(initial.payload), title: 'Other account stays isolated'})};
    await push({envelopes: [foreign], request_id: 'rolling-other-seed'}, users[1].access_token);
    const foreignRows = f.app.store.all('SELECT * FROM entities WHERE account_id=?', otherAccount);

    const hlc = n => String(f.clock() + n).padStart(13, '0') + '_0000_abcdefabcdefabcd';
    const releases = [{authorized_through: hlc(10),
      successor_id: '019ad4b2-0000-7000-8000-000000000112'}];
    const historyVersion = hlc(20);
    const history = {...initial, version: historyVersion, payload_schema_version: 6,
      device_id: 'rolling-v6-client', payload: JSON.stringify({...JSON.parse(initial.payload),
        version: historyVersion, recurrence_release_versions: releases})};
    await push({envelopes: [history], request_id: 'rolling-v6-history',
      expected_versions: {['task:' + taskID]: initial.version}});
    const preserved = async (status, request = f.request) => {
      const row = taskWire(await read(token, request)), payload = JSON.parse(row.payload);
      assert.equal(row.payload_schema_version, 6);
      assert.deepEqual(payload.recurrence_release_versions, releases);
      assert.equal(payload.rich_content, rich, 'Preserve original rich bytes across native versions');
      assert.equal(payload.status, status);
      return row;
    };
    await preserved('open');
    f.advance(1000);
    const nativeRuns = [];
    const native = (label, helper, envelopes, action, expectedExit = 0) => {
      const input = JSON.stringify({envelopes, action, arguments: {id: taskID},
        now: new Date(f.clock()).toISOString(), timezone: 'UTC', device_id: 'rolling-' + label});
      const before = snapshot(f.dbFile);
      const output = spawnSync(helper, [], {input, encoding: 'utf8',
        timeout: 15000, maxBuffer: 2 * 1024 * 1024});
      if (evidence) {
        writeFileSync(path.join(evidence, label + '.input.json'), input + '\n');
        writeFileSync(path.join(evidence, label + '.stdout'), output.stdout ?? '');
        writeFileSync(path.join(evidence, label + '.stderr'), output.stderr ?? '');
      }
      assert.equal(output.error, undefined, output.error?.message);
      assert.equal(output.status, expectedExit, label + ': ' + output.stderr);
      assert.deepEqual(snapshot(f.dbFile), before, 'An offline native client cannot mutate the server');
      if (expectedExit !== 0) {
        assert.equal(output.stdout, '', 'The historical refusal cannot emit a partial mutation');
        assert.match(output.stderr, /canonical lifecycle operation rejected: NativeError/);
        nativeRuns.push({label, helperSHA256: digest(readFileSync(helper)), exit: output.status,
          inputSHA256: digest(input + '\n'), stderrSHA256: digest(output.stderr)});
        return;
      }
      const value = JSON.parse(output.stdout);
      assert.equal(value.changed, true);
      assert.equal(value.result.task.id, taskID);
      assert.ok(value.envelopes.length > 0, 'The original native engine emits real sync writes');
      nativeRuns.push({label, helperSHA256: digest(readFileSync(helper)),
        inputSHA256: digest(input + '\n'), outputSHA256: digest(output.stdout),
        emittedSchemaVersions: value.envelopes.map(row => row.payload_schema_version)});
      return value;
    };

    // This original server adapter deliberately refuses snapshots above v5.
    // An offline v5 client's real outbox can still arrive after the server stores v6.
    native('original-v6-refusal', original, await read(), 'start_task', 1);
    const oldResult = native('original-v5-offline', original, preUpgradeSnapshot, 'start_task');
    assert.ok(oldResult.envelopes.every(row => row.payload_schema_version === 5));
    const oldPush = {envelopes: oldResult.envelopes, request_id: 'rolling-original-start'};
    const oldResponse = await push(oldPush);
    const started = await preserved('in_progress');
    f.advance(1000);
    const newResult = native('current', current, await read(), 'pause_task');
    const newPush = {envelopes: newResult.envelopes, request_id: 'rolling-current-pause',
      expected_versions: {['task:' + taskID]: started.version}};
    const newResponse = await push(newPush);
    await preserved('open');
    assert.deepEqual(f.app.store.all('SELECT * FROM entities WHERE account_id=?', otherAccount), foreignRows);
    assert.equal(f.app.store.all('SELECT * FROM entities WHERE account_id=?', account).length, 1);
    const beforeReplay = snapshot(f.dbFile);
    assert.deepEqual(await push(oldPush), oldResponse, 'An old client retry returns its original receipt');
    assert.deepEqual(await push(newPush), newResponse);
    assert.deepEqual(snapshot(f.dbFile), beforeReplay, 'Neither retry duplicates nor rewinds a newer write');

    assert.ok(statSync(f.dbFile + '-wal').size > 0);
    const backupDir = path.join(f.folder, 'backups');
    const environment = Object.fromEntries(Object.entries(process.env).filter(([key]) => !key.startsWith('LORVEX_')));
    const backup = spawnSync('python3', [fileURLToPath(new URL('./backup.py', import.meta.url))], {
      env: {...environment, LORVEX_CLOUD_DB: f.dbFile, LORVEX_CLOUD_BACKUP_DIR: backupDir,
        LORVEX_CLOUD_HOME: f.folder},
      encoding: 'utf8', timeout: 15000, maxBuffer: 1024 * 1024,
    });
    assert.equal(backup.status, 0, backup.stderr || backup.error?.message);
    const archives = readdirSync(backupDir).filter(name => name.endsWith('.sqlite.gz'));
    assert.equal(archives.length, 1);
    const archive = path.join(backupDir, archives[0]);
    assert.equal(statSync(archive).mode & 0o777, 0o600);
    if (evidence) copyFileSync(archive, path.join(evidence, 'populated-v6.sqlite.gz'));
    const restoredFile = path.join(f.folder, 'restored.sqlite');
    python([
      'import gzip,json,pathlib,sys',
      'with gzip.open(sys.argv[1],"rb") as src: data=src.read(8*1024*1024+1)',
      'assert len(data)<=8*1024*1024',
      'pathlib.Path(sys.argv[2]).write_bytes(data)',
      'print(json.dumps({"sizeBytes":len(data)}))',
    ].join('\n'), [archive, restoredFile]);
    assert.deepEqual(snapshot(restoredFile), beforeReplay, 'All schema, rows, clocks and receipts restore exactly');

    const recovered = createCloudServer({dbFile: restoredFile, publicOrigin: issuer, clock: f.clock});
    await new Promise(resolve => recovered.server.listen(0, '127.0.0.1', resolve));
    const restoredRequest = async (route, body = null, {token: acting} = {}) => {
      const response = await fetch('http://127.0.0.1:' + recovered.server.address().port + '/cloud' + route, {
        method: body === null ? 'GET' : 'POST', signal: AbortSignal.timeout(5000),
        headers: {Origin: new URL(issuer).origin, Authorization: 'Bearer ' + acting,
          'X-Lorvex-Payload-Schema-Version': '6',
          ...(body === null ? {} : {'Content-Type': 'application/json'})},
        body: body === null ? undefined : JSON.stringify(body),
      });
      return {status: response.status, value: await response.json()};
    };
    try {
      await preserved('open', restoredRequest);
      assert.equal((await read(users[1].access_token, restoredRequest)).length, 1);
      assert.equal(JSON.parse(taskWire(await read(users[1].access_token, restoredRequest)).payload).title,
        'Other account stays isolated');
      assert.deepEqual(await push(oldPush, token, restoredRequest), oldResponse);
      assert.deepEqual(await push(newPush, token, restoredRequest), newResponse);
      assert.deepEqual(await restoredRequest('/v1/tools/call', create, {token}),
        {status: created.status, value: created.value}, 'Original creation receipt survives restore');
      assert.deepEqual(snapshot(restoredFile), beforeReplay);
    } finally {
      recovered.server.closeAllConnections();
      await recovered.close();
    }
    assert.equal(digest(readFileSync(original)), helperHashes.original);
    assert.equal(digest(readFileSync(current)), helperHashes.current);
    const receipt = {nativeRuns, restored: beforeReplay,
      archiveSHA256: digest(readFileSync(archive)), archiveSizeBytes: statSync(archive).size,
      exactV6HistoryAndRichBytes: true, sourceConnectionOpenDuringBackup: true,
      restoredSessionsAndBothNativeReceiptsVerified: true};
    if (evidence) writeFileSync(path.join(evidence, 'rolling-restore.json'), JSON.stringify(receipt, null, 2) + '\n');
    t.diagnostic(JSON.stringify(receipt));
  });
