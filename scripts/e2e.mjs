#!/usr/bin/env node
// End-to-end guide flows (T6) against the running app in --demo mode, using the GuideDemo and
// PrivateStub fixtures and real CGEvent clicks (demo_click). It moves the mouse: don't touch it.
//   node scripts/e2e.mjs            (scripts/build-fixtures.sh first; the app must run with --demo)
import { execSync, spawn } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { randomBytes } from 'node:crypto';

const URL = `http://127.0.0.1:${process.env.PORT || 47823}/mcp`;
const TOKEN = readFileSync(`${homedir()}/Library/Application Support/OverTheShoulder/token`, 'utf8').trim();
const FIX = new globalThis.URL('../.build/fixtures/', import.meta.url).pathname;
let sid, nextId = 1, failures = 0;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const ok = (cond, what) => { console.log(`${cond ? 'ok  ' : 'FAIL'} ${what}`); if (!cond) failures++; };

async function rpc(method, params, { signal } = {}) {
  const headers = { 'Content-Type': 'application/json', Authorization: `Bearer ${TOKEN}` };
  if (sid) headers['Mcp-Session-Id'] = sid;
  const res = await fetch(URL, { method: 'POST', headers, signal, body: JSON.stringify({ jsonrpc: '2.0', id: nextId++, method, params }) });
  if (method === 'initialize') sid = res.headers.get('mcp-session-id');
  return res.json();
}
async function tool(name, args = {}, opts) {
  const r = await rpc('tools/call', { name, arguments: args }, opts);
  return r.result?.structuredContent ?? r.error;
}
// Global screen point of a control in the front app, via look() (pixels → points with the mapping).
async function where(label) {
  const l = await tool('look');
  const c = (l.controls || []).find((c) => c.label === label);
  if (!c) return null;
  const m = l.mapping;
  return { x: m.origin_x + (c.x + c.w / 2) / m.scale, y: m.origin_y + (c.y + c.h / 2) / m.scale };
}
async function click(label) {
  const p = await where(label);
  if (p) await tool('demo_click', p); else console.log(`     (could not find "${label}" to click)`);
  return p;
}
function demo() {
  try { execSync('pkill -x GuideDemo'); } catch {}
  execSync(`open -n "${FIX}GuideDemo.app"`);
}
const step = (extra = {}) => ({ say: 'Click Open Anyway', target: { ax_label: 'Open Anyway' },
  done_when: { kind: 'text_visible', value: 'Opened it' }, ...extra });

await rpc('initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'e2e', version: '0' } });
const tools = (await rpc('tools/list')).result.tools.map((t) => t.name);
await tool('end_guide');  // clear a session left by an interrupted run
ok(tools.includes('demo_click'), 'app runs in --demo mode');
ok((await tool('guide_step', step())).error === 'no_session', 'guide_step before start_guide → no_session');
ok(!!(await tool('start_guide', { goal: 'e2e' })).session_id, 'start_guide');

// 1. Happy path: pointer on an AX target, a real click, postcondition via on-screen text.
demo(); await sleep(1500);
let t0 = Date.now();
let run = tool('guide_step', step());
await sleep(2000);
ok(!!(await click('Open Anyway')), 'found Open Anyway via look() controls');
let r = await run;
ok(r.status === 'done' && r.verified === true, `click → done, verified (got ${r.status}/${r.verified})`);
ok(r.observation?.target?.source === 'ax', `target found by accessibility (got ${r.observation?.target?.source})`);
console.log(`     took ${((Date.now() - t0) / 1000).toFixed(1)} s`);

// 2. Wrong clicks: two clicks on another control that change the screen → wrong + screenshot.
demo(); await sleep(1500);
run = tool('guide_step', step());
await sleep(2000); await click('Print');
await sleep(2500); await click('Print');
r = await run;
ok(r.status === 'wrong' && r.observation?.wrong_clicks === 2, `2 wrong clicks → wrong (got ${r.status}, ${r.observation?.wrong_clicks})`);
ok(!!r.snapshot_id, 'wrong result carries a screenshot');

// 3. Stall: nothing happens for stall_s → stuck(stalled).
demo(); await sleep(1500);
t0 = Date.now();
r = await tool('guide_step', step({ stall_s: 3 }));
ok(r.status === 'stuck' && r.user_reason === 'stalled', `idle → stuck(stalled) (got ${r.status}/${r.user_reason})`);
ok((Date.now() - t0) < 8000, `stall noticed in ${((Date.now() - t0) / 1000).toFixed(1)} s`);

// 3b. screen_changed only counts after the user's own click (apps animate by themselves).
demo(); await sleep(1500);
run = tool('guide_step', { say: 'Click Print', target: { ax_label: 'Print' }, done_when: { kind: 'screen_changed' }, stall_s: 60 });
await sleep(4000);
const st = await tool('demo_state');
ok(st.state === 'showing', `screen_changed not satisfied without a click (state ${st.state})`);
await click('Print');
r = await run;
ok(r.status === 'done', `screen_changed → done after the click (got ${r.status})`);

// 3c. Already true at the start: a screen-state goal must not finish until the user acts (review decision).
demo(); await sleep(1500);
run = tool('guide_step', { say: 'Click Cancel', target: { ax_label: 'Cancel' }, done_when: { kind: 'window_title', contains: 'GuideDemo' }, stall_s: 60 });
await sleep(4000);
ok((await tool('demo_state')).state === 'showing', 'already-true window title does not finish the step on its own');
await click('Cancel');
r = await run;
ok(r.status === 'done', `already-true goal finishes after the user acts (got ${r.status})`);

// 3d. A guide belongs to the connection that started it (review decision).
{
  const other = { sid: null };
  const h = { 'Content-Type': 'application/json', Authorization: `Bearer ${TOKEN}` };
  const init = await fetch(URL, { method: 'POST', headers: h, body: JSON.stringify({ jsonrpc: '2.0', id: 1, method: 'initialize', params: { protocolVersion: '2025-06-18' } }) });
  other.sid = init.headers.get('mcp-session-id');
  const res = await fetch(URL, { method: 'POST', headers: { ...h, 'Mcp-Session-Id': other.sid },
    body: JSON.stringify({ jsonrpc: '2.0', id: 2, method: 'tools/call', params: { name: 'end_guide', arguments: {} } }) });
  const out = (await res.json()).result?.structuredContent;
  ok(out?.error === 'guide_owned_by_other_connection', `another connection cannot end this guide (got ${out?.error ?? out?.status})`);
}

// 4. Not found: candidates come back so the agent can re-plan.
r = await tool('guide_step', { say: 'Click Frobnicate', target: { ax_label: 'Frobnicate' }, done_when: { kind: 'screen_changed' } });
ok(r.status === 'target_not_found' && (r.candidates || []).some((c) => c.label === 'Open Anyway'), `missing target → target_not_found + candidates`);

// 5. Pending + wait, and step_active for a second step meanwhile.
demo(); await sleep(1500);
r = await tool('guide_step', step({ stall_s: 120 }));
ok(r.status === 'pending' && !!r.step_id, `long step → pending at the deadline (got ${r.status})`);
const sid1 = r.step_id;
ok((await tool('guide_step', step())).error === 'step_active', 'second guide_step meanwhile → step_active');
run = tool('wait', { step_id: sid1 });
await sleep(1500); await click('Open Anyway');
r = await run;
ok(r.status === 'done' && r.step_id === sid1, `wait → done after the click (got ${r.status})`);

// 6. Esc: the client cancels mid-step → after the 10 s grace the step ends (ended_by_client).
demo(); await sleep(1500);
const ac = new AbortController();
run = tool('guide_step', step({ stall_s: 120 }), { signal: ac.signal }).catch(() => null);
await sleep(2000); ac.abort(); await run;
await sleep(11500);
const sid2 = (await tool('guide_step', step({ stall_s: 120 }))).step_id;  // previous step must have ended to allow this
ok(!!sid2, 'cancelled step ended after the grace, a new step can start');
await tool('end_guide');

// 7a. Key-shaped text is redacted in text and blacked out in the screenshot (T7).
demo(); await sleep(1500);
await tool('start_guide', { goal: 'redaction' });
const look1 = await tool('look');
const fakeKey = readFileSync(`${homedir()}/Library/Logs/OverTheShoulder/guidedemo-fake-key.txt`, 'utf8').trim().slice(8);
const lookText = JSON.stringify(look1);
const chunks = Array.from({ length: fakeKey.length - 7 }, (_, i) => fakeKey.slice(i, i + 8));
ok(!chunks.some((c) => lookText.includes(c)), 'no 8-char piece of the fake API key in look() text');
ok(look1.redacted_boxes >= 1, `screenshot has blacked-out boxes (${look1.redacted_boxes})`);
await tool('end_guide');

// 7b. Private apps never reach the agent.
await tool('start_guide', { goal: 'privacy' });
const phrase = 'ZQ' + randomBytes(4).toString('hex').toUpperCase().replace(/[0-9]/g, (d) => 'KLMNPRSTVW'[d]);
const stub = spawn(`${FIX}PrivateStub.app/Contents/MacOS/PrivateStub`, [phrase], { stdio: 'ignore' });
await sleep(2000);
const l = await tool('look');
ok(!JSON.stringify(l).includes(phrase), 'PrivateStub text absent from look()');
ok(l.hidden_private_apps >= 1, `look() reports hidden private apps (${l.hidden_private_apps})`);
stub.kill();

ok((await tool('end_guide')).status === 'ended', 'end_guide');
ok((await tool('look')).error === 'no_session', 'look after end_guide → no_session');
try { execSync('pkill -x GuideDemo'); } catch {}
console.log(failures ? `e2e: ${failures} FAILED` : 'e2e: all passed');
process.exit(failures ? 1 : 0);
