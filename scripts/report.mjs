#!/usr/bin/env node
// Summarizes ~/Library/Logs/OverTheShoulder/run.jsonl (T9): how guides went, where people got stuck,
// and what broke.   node scripts/report.mjs [--since 2026-11-18] [--all]
import { readFileSync, existsSync } from 'node:fs';
import { homedir } from 'node:os';

const dir = `${homedir()}/Library/Logs/OverTheShoulder`;
const args = process.argv.slice(2);
const since = args.includes('--since') ? args[args.indexOf('--since') + 1] : null;
const files = [`${dir}/run.1.jsonl`, `${dir}/run.jsonl`].filter(existsSync);
const events = files.flatMap((f) => readFileSync(f, 'utf8').split('\n')).filter(Boolean)
  .map((l) => { try { return JSON.parse(l); } catch { return null; } })
  .filter((e) => e && (!since || e.ts >= since));
if (!events.length) { console.log('No events yet.'); process.exit(0); }

const count = (xs, key) => xs.reduce((m, x) => (m[x[key]] = (m[x[key]] || 0) + 1, m), {});
const median = (xs) => { const s = [...xs].sort((a, b) => a - b); return s.length ? s[Math.floor(s.length / 2)] : 0; };
const ends = events.filter((e) => e.event === 'step_end');
const calls = events.filter((e) => e.event === 'tool_call');
const show = (title, obj) => {
  console.log(`\n${title}`);
  const rows = Object.entries(obj).sort((a, b) => b[1] - a[1]);
  if (!rows.length) console.log('  (none)');
  for (const [k, v] of rows) console.log(`  ${String(v).padStart(5)}  ${k || '(blank)'}`);
};

console.log(`over-the-shoulder log: ${events.length} events, ${events[0].ts} → ${events.at(-1).ts}`);
console.log(`guides started: ${calls.filter((c) => c.tool === 'start_guide' && !c.error).length}   steps: ${ends.length}`);
show('Step results', count(ends.map((e) => ({ k: e.reason ? `${e.status} (${e.reason})` : e.status })), 'k'));
const done = ends.filter((e) => e.status === 'done');
console.log(`\nDone steps: median ${median(done.map((e) => e.s))} s; wrong clicks per step (all): ${(ends.reduce((a, e) => a + (e.wrong_clicks || 0), 0) / (ends.length || 1)).toFixed(2)}`);
show('Tool errors', count(calls.filter((c) => c.error).map((c) => ({ k: `${c.tool}: ${c.status}` })), 'k'));
show('Ignored clicks', count(events.filter((e) => e.event === 'click_ignored'), 'why'));
show('Problems', count(events.filter((e) => /failed|unavailable|expired|reset|http_reject/.test(e.event))
  .map((e) => ({ k: e.event + (e.status ? ` ${e.status}` : '') + (e.why ? ` ${e.why}` : '') })), 'k'));
if (args.includes('--all')) show('Every event type', count(events, 'event'));
