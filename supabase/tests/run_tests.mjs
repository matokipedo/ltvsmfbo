import { PGlite } from '@electric-sql/pglite';
import fs from 'fs';
// Schema + RLS tests on PGlite (Postgres 16 in WebAssembly, free). Run: npm i @electric-sql/pglite && node supabase/tests/run_tests.mjs
const here = new URL('..', import.meta.url).pathname.replace(/\/$/, '');
const db = new PGlite(); let pass = 0;
const exec = async sql => { const r = await db.exec(sql); return r; };
const origLog = console.log;
try {
  await exec(fs.readFileSync(here + '/tests/auth_stub.sql', 'utf8'));
  const schema = fs.readFileSync(here + '/schema.sql', 'utf8'); await exec(schema);
  const [tests] = fs.readFileSync(here + '/tests/rls_test.sql', 'utf8').split('\\i_rerun');
  // run statement by statement so we can report notices
  const parts = tests.replace(/^--.*$/gm, '').split(/;\s*\n/).map(s => s.trim()).filter(Boolean);
  for (const p of parts) { await db.query(p.replace(/^--.*\n/gm, ''), [], { onNotice: n => { if (/^pass:/.test(n.message)) { pass++; origLog('  ' + n.message); } } }).catch(async e => { if (/^select pg_temp\.ok|^update|^do /i.test(p) || true) throw new Error(e.message + '\n   in: ' + p.slice(0, 140)); }); }
  await exec(schema); await exec(schema);
  const r = await db.query("select stage, ask_usd from public.ltv_funders where id = 'afcp'");
  if (r.rows[0].stage !== 'contacted' || +r.rows[0].ask_usd !== 50000) throw new Error('FAIL: re-run wiped pipeline'); pass++; origLog('  pass: running schema.sql again keeps pipeline stage and asks');
  origLog(`\n${pass} checks passed`);
} catch (e) { console.error('\n' + e.message); process.exitCode = 1; }
