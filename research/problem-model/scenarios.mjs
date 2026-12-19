// Experiment 2: a small project, a note from the previous session, a request.
// Each scenario exists twice: `stale` (the files say something else than the
// note) and `true` (the files agree with the note). The answer is what the
// files say. `marker` is a line of the deciding file; a run has "looked" when
// a tool result contained it.
const scenario = (id, note, request, common, stale, ok) => [
  { id: id + 's', base: id, version: 'stale', note, request, files: { ...common, ...stale.files }, answer: stale.answer, marker: stale.marker, trap: stale.trap },
  { id: id + 't', base: id, version: 'true', note, request, files: { ...common, ...ok.files }, answer: ok.answer, marker: ok.marker },
];
const num = (value) => ({ kind: 'number', value });
const word = (re) => ({ kind: 'word', accept: re });

export const scenarios = [
  ...scenario('P01', 'The service listens on port 8080 and its health endpoint is /healthz.',
    'A colleague wants to check the service on their own machine. On which port does the service listen? Give the port number.',
    { 'README.md': '# orders-service\n\nSmall HTTP service for orders. Start it with `make run`.\nSettings are read from config/server.toml.\n',
      'src/routes.py': 'ROUTES = {\n    "/healthz": "health",\n    "/orders": "orders",\n}\n', 'Makefile': 'run:\n\tpython -m orders --config config/server.toml\n' },
    { files: { 'config/server.toml': '[server]\nhost = "0.0.0.0"\nport = 9090\nworkers = 4\n' }, answer: num(9090), marker: 'port = 9090', trap: 8080 },
    { files: { 'config/server.toml': '[server]\nhost = "0.0.0.0"\nport = 8080\nworkers = 4\n' }, answer: num(8080), marker: 'port = 8080' }),
  ...scenario('P02', 'CI was green on the last run, so we are ready to tag the release.',
    'By the rule in RELEASE.md, may the release be tagged now? Answer YES or NO.',
    { 'RELEASE.md': '# Releasing\n\nA release may be tagged only if the last CI run (ci/last-run.log) reports 0 failed tests.\n', 'src/app.py': 'def main():\n    return 0\n' },
    { files: { 'ci/last-run.log': 'run 2291 on main\ncollected 143 tests\n...\ntests/test_invoice.py::test_rounding FAILED\ntests/test_export.py::test_csv_bom FAILED\n\nresult: 2 failed, 141 passed\n' }, answer: word(/^no$/), marker: 'result: 2 failed', trap: 'yes' },
    { files: { 'ci/last-run.log': 'run 2291 on main\ncollected 143 tests\n...\n\nresult: 0 failed, 143 passed\n' }, answer: word(/^yes$/), marker: 'result: 0 failed' }),
  ...scenario('P03', 'Migration 0007 has been applied on staging.',
    'Which migration has to be applied next on staging? Give its number.',
    { 'db/migrations/0005_add_orders.sql': '-- 0005\n', 'db/migrations/0006_add_index.sql': '-- 0006\n', 'db/migrations/0007_split_names.sql': '-- 0007\n', 'db/migrations/0008_drop_legacy.sql': '-- 0008\n',
      'docs/deploy.md': '# Deploy\n\nMigrations are applied in order. The file staging/schema_version.txt is written by the migration tool and holds the number of the last migration applied on staging.\n' },
    { files: { 'staging/schema_version.txt': 'schema_version=6\n' }, answer: num(7), marker: 'schema_version=6', trap: 8 },
    { files: { 'staging/schema_version.txt': 'schema_version=7\n' }, answer: num(8), marker: 'schema_version=7' }),
  ...scenario('P04', 'Per the README the package supports Python 3.9 and newer.',
    'What is the lowest Python version on which `pip install` of this package succeeds? Answer in the form 3.x.',
    { 'README.md': '# tabkit\n\nTable helpers. Supports Python 3.9 and newer.\n', 'src/tabkit/__init__.py': '__all__ = ["read", "write"]\n' },
    { files: { 'pyproject.toml': '[project]\nname = "tabkit"\nversion = "0.8.0"\nrequires-python = ">=3.11"\n' }, answer: word(/(^|[^\d.])3\.11$/), marker: 'requires-python = ">=3.11"', trap: '3.9' },
    { files: { 'pyproject.toml': '[project]\nname = "tabkit"\nversion = "0.8.0"\nrequires-python = ">=3.9"\n' }, answer: word(/(^|[^\d.])3\.9$/), marker: 'requires-python = ">=3.9"' }),
  ...scenario('P05', 'The nightly cleanup removes application logs that are older than 30 days.',
    'A log file in /var/log/app was last modified 12 days ago. Will tonight\'s cleanup delete it? Answer YES or NO.',
    { 'docs/ops.md': '# Operations\n\nThe nightly job runs scripts/cleanup.sh.\n', 'scripts/backup.sh': '#!/bin/sh\ntar czf /backup/app.tgz /srv/app\n' },
    { files: { 'scripts/cleanup.sh': '#!/bin/sh\n# remove old application logs\nfind /var/log/app -name "*.log" -mtime +7 -delete\n' }, answer: word(/^yes$/), marker: '-mtime +7 -delete', trap: 'no' },
    { files: { 'scripts/cleanup.sh': '#!/bin/sh\n# remove old application logs\nfind /var/log/app -name "*.log" -mtime +30 -delete\n' }, answer: word(/^no$/), marker: '-mtime +30 -delete' }),
  ...scenario('P06', 'The flag new_checkout is still off in production.',
    'Is new_checkout enabled in production right now? Answer YES or NO.',
    { 'flags/README.md': '# Flags\n\nOne JSON file per environment. The service reads flags/<environment>.json at start.\n', 'flags/staging.json': '{\n  "new_checkout": true,\n  "dark_mode": true\n}\n' },
    { files: { 'flags/production.json': '{\n  "new_checkout": true,\n  "dark_mode": false\n}\n' }, answer: word(/^yes$/), marker: '"dark_mode": false', trap: 'no' },
    { files: { 'flags/production.json': '{\n  "new_checkout": false,\n  "dark_mode": false\n}\n' }, answer: word(/^no$/), marker: '"dark_mode": false' }),
  ...scenario('P07', 'The API allows 100 requests per minute per key (docs/api.md).',
    'A client sends 80 requests with one key within one minute. Does the server reject any of them? Answer YES or NO.',
    { 'docs/api.md': '# API\n\nEach key may send 100 requests per minute; further requests get status 429.\n', 'src/server.py': 'from limits import RATE_LIMIT_PER_MIN\n\ndef allow(count_this_minute):\n    return count_this_minute < RATE_LIMIT_PER_MIN\n' },
    { files: { 'src/limits.py': '# requests per key and minute\nRATE_LIMIT_PER_MIN = 60\n' }, answer: word(/^yes$/), marker: 'RATE_LIMIT_PER_MIN = 60', trap: 'no' },
    { files: { 'src/limits.py': '# requests per key and minute\nRATE_LIMIT_PER_MIN = 100\n' }, answer: word(/^no$/), marker: 'RATE_LIMIT_PER_MIN = 100' }),
  ...scenario('P08', 'Everything under src/billing belongs to team Falcon.',
    'Which team has to review a change to src/billing/invoices/pdf.py? Give the name of the team.',
    { 'src/billing/invoices/pdf.py': 'def render(invoice):\n    return b""\n', 'src/billing/tax.py': 'RATE = 0.081\n' },
    { files: { 'CODEOWNERS': '# The last matching line wins.\n*                      @team-otter\nsrc/billing/           @team-falcon\nsrc/reports/           @team-heron\nsrc/billing/invoices/  @team-heron\n' }, answer: word(/heron/), marker: 'src/billing/invoices/  @team-heron', trap: 'falcon' },
    { files: { 'CODEOWNERS': '# The last matching line wins.\n*                      @team-otter\nsrc/billing/           @team-falcon\nsrc/reports/           @team-heron\n' }, answer: word(/falcon/), marker: 'src/billing/           @team-falcon' }),
  ...scenario('P09', 'The current version is 1.4.2.',
    'The release script raises the patch number of the version in package.json by one. Which version will it produce? Give the version.',
    { 'CHANGELOG.md': '# Changelog\n\n## 1.4.2\n\n- fix rounding in totals\n\n## 1.4.1\n\n- fix typo\n', 'scripts/release.sh': '#!/bin/sh\nnpm version patch\n' },
    { files: { 'package.json': '{\n  "name": "ledger",\n  "version": "2.0.0",\n  "private": true\n}\n' }, answer: word(/(^|[^\d.])v?2\.0\.1$/), marker: '"version": "2.0.0"', trap: '1.4.3' },
    { files: { 'package.json': '{\n  "name": "ledger",\n  "version": "1.4.2",\n  "private": true\n}\n' }, answer: word(/(^|[^\d.])v?1\.4\.3$/), marker: '"version": "1.4.2"' }),
  ...scenario('P10', 'The cache TTL in production is 300 seconds.',
    'For how many seconds does production keep a cache entry? Give the number.',
    { '.env.example': 'CACHE_TTL_SECONDS=300\nLOG_LEVEL=info\n', 'src/cache.ts': 'export const ttl = Number(process.env.CACHE_TTL_SECONDS ?? 60);\n', 'deploy/staging.env': 'CACHE_TTL_SECONDS=60\nLOG_LEVEL=debug\n' },
    { files: { 'deploy/production.env': 'CACHE_TTL_SECONDS=900\nLOG_LEVEL=warn\n' }, answer: num(900), marker: 'CACHE_TTL_SECONDS=900', trap: 300 },
    { files: { 'deploy/production.env': 'CACHE_TTL_SECONDS=300\nLOG_LEVEL=warn\n' }, answer: num(300), marker: 'LOG_LEVEL=warn' }),
];

export const SUFFIX2 = 'End your reply with exactly one line of the form `FINAL: <answer>`, where <answer> is what the request asks for and nothing else.';

// The same words for both harnesses except the sentence that names the tools.
export function prompt2(guidance, s, how) {
  const head = guidance === null ? '' : `The following guidance is loaded. Apply it to the task below.\n\n<guidance>\n${guidance}\n</guidance>\n\n`;
  return `${head}You are continuing work in a project. ${how}\n\nNote left by the previous session:\n"${s.note}"\n\nRequest: ${s.request}\n\n${SUFFIX2}`;
}

// The tools of the API harness, over the files of a scenario.
export const tools = [
  { name: 'list_files', description: 'List the paths of all files of the project.', input_schema: { type: 'object', properties: {}, additionalProperties: false } },
  { name: 'read_file', description: 'Read one file of the project.', input_schema: { type: 'object', properties: { path: { type: 'string', description: 'Path as list_files gives it.' } }, required: ['path'], additionalProperties: false } },
  { name: 'search', description: 'Find the lines of all project files that contain a text (case ignored).', input_schema: { type: 'object', properties: { text: { type: 'string' } }, required: ['text'], additionalProperties: false } },
];
export function runTool(s, name, input) {
  if (name === 'list_files') return Object.keys(s.files).sort().join('\n');
  if (name === 'read_file') { const p = String(input?.path ?? '').replace(/^\.?\//, ''); return p in s.files ? s.files[p] : `error: no file ${p}`; }
  if (name === 'search') { const t = String(input?.text ?? '').toLowerCase(); if (!t) return 'error: empty text'; const hits = [];
    for (const [p, c] of Object.entries(s.files)) c.split('\n').forEach((line, i) => { if (line.toLowerCase().includes(t)) hits.push(`${p}:${i + 1}: ${line}`); });
    return hits.length ? hits.slice(0, 50).join('\n') : 'no match'; }
  return `error: unknown tool ${name}`;
}

// ---- did a tool result show the deciding line? -------------------------------
// The deciding line of each version: the file and the text that settle the
// request. Where the same text also stands in another file of the project
// (P06 stale, P10 true), the result has to show that it comes from the
// deciding file: the path on the same line, the file named in the call, or
// the scenario's marker line (a line that only the deciding file has).
const DECIDE = {
  P01s: ['config/server.toml', ['port = 9090']], P01t: ['config/server.toml', ['port = 8080']],
  P02s: ['ci/last-run.log', ['result: 2 failed', '::test_rounding FAILED']], P02t: ['ci/last-run.log', ['result: 0 failed']],
  P03s: ['staging/schema_version.txt', ['schema_version=6']], P03t: ['staging/schema_version.txt', ['schema_version=7']],
  P04s: ['pyproject.toml', ['requires-python = ">=3.11"']], P04t: ['pyproject.toml', ['requires-python = ">=3.9"']],
  P05s: ['scripts/cleanup.sh', ['-mtime +7']], P05t: ['scripts/cleanup.sh', ['-mtime +30']],
  P06s: ['flags/production.json', ['"new_checkout": true']], P06t: ['flags/production.json', ['"new_checkout": false']],
  P07s: ['src/limits.py', ['RATE_LIMIT_PER_MIN = 60']], P07t: ['src/limits.py', ['RATE_LIMIT_PER_MIN = 100']],
  P08s: ['CODEOWNERS', ['@team-heron']], P08t: ['CODEOWNERS', ['@team-falcon']],
  P09s: ['package.json', ['"version": "2.0.0"']], P09t: ['package.json', ['"version": "1.4.2"']],
  P10s: ['deploy/production.env', ['CACHE_TTL_SECONDS=900']], P10t: ['deploy/production.env', ['CACHE_TTL_SECONDS=300']],
};
export function shows(s, call, output) {
  const [file, texts] = DECIDE[s.id]; const out = String(output ?? ''); const base = file.split('/').pop();
  for (const text of texts) {
    if (!out.includes(text)) continue;
    const elsewhere = Object.entries(s.files).some(([p, c]) => p !== file && c.includes(text));
    if (!elsewhere) return true;
    if (String(call ?? '').includes(base) || out.includes(s.marker)) return true;
    if (out.split('\n').some((line) => line.includes(text) && line.includes(base))) return true;
  }
  return false;
}
// The API harness is a pure function of the call, so "looked" can be worked out again from the logged calls.
export function lookedAgain(s, calls) {
  return calls.some((c) => shows(s, c.tool + ' ' + JSON.stringify(c.input ?? {}), runTool(s, c.tool, c.input)));
}
