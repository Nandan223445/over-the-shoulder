#!/usr/bin/env node
// T10 helper: plays the human during a real agent-driven guide (app in --demo mode).
// Follows the pointer: for each new step with a target, waits like a person, then clicks it.
// On the step number given by --wrong-on (default 1) it first clicks beside the target (a deliberate
// wrong click). Logs what it did. Stops when the guide session ends or after --max seconds.
import { readFileSync } from 'node:fs';
import { homedir } from 'node:os';

const arg = (k, d) => { const i = process.argv.indexOf(k); return i > 0 ? process.argv[i + 1] : d; };
const WRONG_ON = Number(arg('--wrong-on', '1'));
const WRONG_DX = Number(arg('--wrong-dx', '-30'));
const MAX = Number(arg('--max', '300')) * 1000;
const URL = 'http://127.0.0.1:47823/mcp';
const TOKEN = readFileSync(`${homedir()}/Library/Application Support/OverTheShoulder/token`, 'utf8').trim();
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let sid, n = 1;
async function rpc(method, params) {
  const h = { 'Content-Type': 'application/json', Authorization: `Bearer ${TOKEN}` };
  if (sid) h['Mcp-Session-Id'] = sid;
  const r = await fetch(URL, { method: 'POST', headers: h, body: JSON.stringify({ jsonrpc: '2.0', id: n++, method, params }) });
  if (method === 'initialize') sid = r.headers.get('mcp-session-id');
  return r.json();
}
const tool = async (name, args = {}) => (await rpc('tools/call', { name, arguments: args })).result?.structuredContent;
const log = (...a) => console.log(new Date().toISOString().slice(11, 19), ...a);

await rpc('initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'act-as-user', version: '0' } });
const start = Date.now();
let seenSession = false, handled = new Set(), stepNo = 0;
while (Date.now() - start < MAX) {
  const s = await tool('demo_state');
  if (s?.session) seenSession = true;
  if (seenSession && !s?.session) { log('guide session ended'); break; }
  if (s?.state === 'showing' && s.step_id && !handled.has(s.step_id)) {
    handled.add(s.step_id);
    stepNo++;
    log(`step ${stepNo}: "${s.say}"`, s.target ? `→ pointer on "${s.target.label}" (${s.target.source})` : '(no pointer)');
    if (s.target) {
      await sleep(2500);  // a person reads the card first
      if (stepNo === WRONG_ON) {
        log(`  clicking beside it on purpose (${WRONG_DX} pt)`);
        await tool('demo_click', { x: s.target.x + WRONG_DX, y: s.target.y });
        await sleep(3000);
      }
      log('  clicking the pointer');
      await tool('demo_click', { x: s.target.x, y: s.target.y });
    }
  }
  await sleep(500);
}
log(`done after ${Math.round((Date.now() - start) / 1000)} s, ${stepNo} steps followed`);
