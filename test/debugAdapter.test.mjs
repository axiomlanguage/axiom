// The debugger as an editor drives it: the adapter runs as its own process
// and every message goes over its stdin and stdout.
import { strict as assert } from 'node:assert';
import { spawn } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const adapter = fileURLToPath(new URL('../out/src/debugAdapter.js', import.meta.url));
const folder = mkdtempSync(join(tmpdir(), 'axiom debug ü '));
after(() => rmSync(folder, { recursive: true, force: true }));
const file = (name, text) => {
  const path = join(folder, name);
  writeFileSync(path, text);
  return path;
};

class Client {
  constructor(args = [adapter]) {
    this.child = spawn(process.execPath, args, { cwd: tmpdir(), stdio: ['pipe', 'pipe', 'pipe'] });
    this.exit = new Promise(done => this.child.on('exit', done));
    this.seq = 1;
    this.inbox = [];
    this.waiting = [];
    this.errors = '';
    this.child.stderr.on('data', chunk => { this.errors += chunk; });
    let rest = Buffer.alloc(0);
    this.child.stdout.on('data', chunk => {
      rest = Buffer.concat([rest, chunk]);
      for (;;) {
        // Nothing but framed messages is on stdout.
        const head = /^Content-Length: (\d+)\r\n\r\n/.exec(rest.toString('latin1', 0, 40));
        if (!head) { assert.ok(rest.length < 40, rest.toString()); return; }
        const until = head[0].length + Number(head[1]);
        if (rest.length < until) return;
        this.take(JSON.parse(rest.toString('utf8', head[0].length, until)));
        rest = rest.subarray(until);
      }
    });
  }
  take(message) {
    const i = this.waiting.findIndex(w => w.wants(message));
    if (i >= 0) this.waiting.splice(i, 1)[0].done(message);
    else this.inbox.push(message);
  }
  wait(wants) {
    const i = this.inbox.findIndex(wants);
    if (i >= 0) return Promise.resolve(this.inbox.splice(i, 1)[0]);
    return new Promise(done => this.waiting.push({ wants, done }));
  }
  event(...names) { return this.wait(m => m.type === 'event' && names.includes(m.event)); }
  async ask(command, args) {
    const seq = this.seq++, body = Buffer.from(JSON.stringify({ seq, type: 'request', command, arguments: args }));
    this.child.stdin.write(`Content-Length: ${body.length}\r\n\r\n`);
    this.child.stdin.write(body);
    return this.wait(m => m.type === 'response' && m.request_seq === seq);
  }
  async get(command, args) {
    const answer = await this.ask(command, args);
    assert.equal(answer.success, true, `${command}: ${answer.message}`);
    return answer.body;
  }
  /** Launches and gives the first stop, or the end. */
  async start(launch, lines = {}, options = {}) {
    await this.get('initialize', { adapterID: 'axiom', ...options });
    await this.event('initialized');
    await this.get('launch', launch);
    this.set = {};
    for (const [path, all] of Object.entries(lines)) {
      const body = await this.get('setBreakpoints', { source: { path }, breakpoints: all.map(line => ({ line })) });
      this.set[path] = body.breakpoints;
    }
    if (options.filters) await this.get('setExceptionBreakpoints', { filters: options.filters });
    return this.go('configurationDone');
  }
  /** Moves, and says where: `reason name:line` and the names held there. */
  async go(command) {
    await this.get(command, { threadId: 1 });
    const event = await this.event('stopped', 'terminated');
    if (event.event === 'terminated') return 'terminated';
    this.stop = event.body;
    this.stack = (await this.get('stackTrace', { threadId: 1 })).stackFrames;
    return `${event.body.reason} ${this.stack[0].name}:${this.stack[0].line}`;
  }
  async names(frame = 0) {
    const { scopes } = await this.get('scopes', { frameId: this.stack[frame].id });
    const { variables } = await this.get('variables', { variablesReference: scopes[0].variablesReference });
    this.held = variables;
    return variables.map(v => `${v.name}=${v.value}`).join(' ');
  }
  async value(expression, frame = 0) {
    const answer = await this.ask('evaluate', { expression, frameId: this.stack[frame].id, context: 'hover' });
    return answer.success ? answer.body.result : answer.message;
  }
  async quit() {
    await this.get('disconnect', {});
    assert.equal(await this.exit, 0);
    assert.equal(this.errors, '');
  }
}
/** One session; the adapter is stopped whatever happens. */
const session = (name, body) => test(name, { timeout: 30_000 }, async () => {
  const client = new Client();
  try { await body(client); } finally { client.child.kill(); }
});

const math = file('math.axiom', `fact: Integer -> Integer ! {} = {
    n in Integer => {
        if n <= 1 { return 1 }
        let rest = fact(n - 1)
        return n * rest
    }
}

total: Integer -> Integer ! {} = {
    last => {
        var sum = 0
        for i in 1..last {
            sum = sum + i
        }

        // Nothing runs on the two lines above.
        let more = fact(last)
        return sum + more
    }
}

plain = 1
result = total(3)
`);

session('a breakpoint, steps over, into and out, and the result at the end', async c => {
  const { supportsStepBack, supportsConfigurationDoneRequest, supportsEvaluateForHovers, supportsTerminateRequest } =
    await c.get('initialize', { adapterID: 'axiom' });
  assert.ok(supportsStepBack && supportsConfigurationDoneRequest && supportsEvaluateForHovers && supportsTerminateRequest);
  await c.event('initialized');
  assert.equal(await c.start({ program: math }, { [math]: [17] }), 'breakpoint total:17');
  assert.deepEqual(c.stop.hitBreakpointIds, [c.set[math][0].id]);
  assert.deepEqual((await c.get('threads')).threads, [{ id: 1, name: 'result' }]);
  assert.deepEqual(c.stack.map(f => `${f.name}:${f.line}:${f.column}`), ['total:17:9', 'result:23:1']);
  assert.equal(c.stack[0].source.path, math);
  assert.equal(await c.names(), 'last=3 sum=6');
  // Over the call, with what it gave.
  assert.equal(await c.go('next'), 'step total:18');
  assert.equal(await c.names(), 'last=3 sum=6 more=6');
  // Back over it, then into it: the case first, then its first statement.
  assert.equal(await c.go('stepBack'), 'breakpoint total:17');
  assert.equal(await c.go('stepIn'), 'step fact:2');
  assert.equal(await c.go('next'), 'step fact:3');
  assert.deepEqual(c.stack.map(f => f.name), ['fact', 'total', 'result']);
  assert.equal(await c.names(1), 'last=3 sum=6');
  assert.equal(await c.go('stepOut'), 'step total:18');
  assert.equal(await c.go('next'), 'step total:18');
  assert.equal(await c.names(), '(return)=12 last=3 sum=6 more=6');
  await c.get('continue', { threadId: 1 });
  const end = [await c.event('output', 'terminated', 'exited'), await c.event('output', 'terminated', 'exited'), await c.event('output', 'terminated', 'exited')];
  assert.deepEqual(end.map(m => m.event), ['output', 'terminated', 'exited']);
  assert.deepEqual(end[0].body, { category: 'stdout', output: 'result = 12\n' });
  assert.equal(end[2].body.exitCode, 0);
  await c.quit();
});

session('a loop stops at each round and runs back to where it began', async c => {
  assert.equal(await c.start({ program: math, expression: 'total(3)' }, { [math]: [13] }), 'breakpoint total:13');
  const seen = [await c.names()];
  while (await c.go('continue') !== 'terminated') seen.push(await c.names());
  assert.deepEqual(seen, ['last=3 sum=0 i=1', 'last=3 sum=1 i=2', 'last=3 sum=3 i=3']);
  assert.equal((await c.event('output')).body.output, 'total(3) = 12\n');
  await c.quit();
});

session('recursion grows the stack and going back shrinks it', async c => {
  assert.equal(await c.start({ program: math, expression: 'fact(3)' }, { [math]: [3] }), 'breakpoint fact:3');
  assert.equal(await c.go('continue'), 'breakpoint fact:3');
  assert.equal(await c.go('continue'), 'breakpoint fact:3');
  assert.deepEqual(c.stack.map(f => `${f.name}:${f.line}`), ['fact:3', 'fact:4', 'fact:4']);
  assert.deepEqual([await c.names(0), await c.names(1), await c.names(2)], ['n=1', 'n=2', 'n=3']);
  const part = await c.get('stackTrace', { threadId: 1, startFrame: 1, levels: 1 });
  assert.deepEqual([part.stackFrames.length, part.totalFrames, part.stackFrames[0].id], [1, 3, c.stack[1].id]);
  assert.equal(await c.go('stepOut'), 'step fact:5');
  assert.equal(await c.names(), 'n=2 rest=1');
  assert.equal(await c.go('reverseContinue'), 'breakpoint fact:3');
  assert.equal(await c.names(), 'n=1');
  assert.equal(await c.go('reverseContinue'), 'breakpoint fact:3');
  assert.equal(await c.go('reverseContinue'), 'breakpoint fact:3');
  assert.equal(c.stack.length, 1);
  assert.equal(await c.go('reverseContinue'), 'entry fact:2');
  await c.quit();
});

session('two calls in one expression are stepped over as two', async c => {
  const path = file('twice.axiom', 'up: Integer -> Integer ! {} = { n => n + 1 }\nadd: (Integer, Integer) -> Integer ! {} = { (a, b) => a + b }\nx = add(up(1), up(2))\n');
  assert.equal(await c.start({ program: path, stopOnEntry: true }), 'entry x:3');
  assert.equal(await c.go('stepIn'), 'step up:1');
  assert.equal(await c.go('next'), 'step up:1');
  assert.equal(await c.names(), '(return)=2 n=1');
  // The second call is not entered by a step that stays in this one.
  assert.equal(await c.go('next'), 'step x:3');
  assert.equal(await c.names(), '(return)=5');
  assert.equal(await c.go('next'), 'terminated');
  await c.quit();
});

session('work that stops shows where and why', async c => {
  const path = file('stops.axiom', 'share: (Integer, Integer) -> Number ! {} = {\n    (all, people) => {\n        let each = all / people\n        return each\n    }\n}\nbroken = share(4, 0)\n');
  assert.equal(await c.start({ program: path }), 'exception share:3');
  assert.equal(c.stop.text, 'Division by zero.');
  assert.equal(await c.names(), 'all=4 people=0');
  assert.equal(await c.value('all + 1'), '5');
  assert.equal(await c.go('stepBack'), 'step share:3');
  assert.equal(await c.go('continue'), 'exception share:3');
  assert.equal(await c.go('continue'), 'terminated');
  const { category, output, line } = (await c.event('output')).body;
  assert.deepEqual([category, output, line], ['stderr', `broken: Division by zero. (${path}:3)\n`, 3]);
  assert.equal((await c.event('exited')).body.exitCode, 1);
  await c.quit();
});

session('an editor that asks for no stop at errors gets the reason at the end', async c => {
  assert.equal(await c.start({ program: join(folder, 'stops.axiom') }, {}, { filters: [] }), 'terminated');
  assert.equal((await c.event('output')).body.category, 'stderr');
  await c.quit();
});

session('values open into their parts and expressions read the frame', async c => {
  const path = file('stops2.axiom', `Zone = {city, region}
Stop { name: Text, zone: Zone = city }
Trip { label: Text, stops: List(Stop) }
far: Trip -> Integer ! {} = {
    trip => {
        let n = count(trip.stops)
        return n
    }
}
x = far(Trip { label = "a", stops = [Stop { name = "Lake", zone = region }, Stop { name = "Hill" }] })
`);
  assert.equal(await c.start({ program: path }, { [path]: [7] }), 'breakpoint far:7');
  await c.names();
  const open = async v => (await c.get('variables', { variablesReference: v.variablesReference })).variables;
  const [trip, n] = c.held;
  assert.deepEqual([trip.type, n.type, n.variablesReference], ['Trip', 'Number', 0]);
  const [label, stops] = await open(trip);
  assert.deepEqual([label.name, label.value, stops.evaluateName], ['label', '"a"', 'trip.stops']);
  const [lake] = await open(stops);
  assert.deepEqual([lake.name, lake.value], ['0', 'Stop { name = "Lake", zone = region }']);
  assert.deepEqual((await open(lake)).map(v => `${v.evaluateName}=${v.value}`), ['trip.stops(0).name="Lake"', 'trip.stops(0).zone=region']);
  assert.equal(await c.value('trip.stops(1).zone'), 'city');
  assert.equal(await c.value('trip.label'), '"a"');
  assert.equal(await c.value('n * 20 + count(trip.stops)'), '42');
  assert.equal(await c.value('nothing'), 'nothing is not known here.');
  assert.equal(await c.value('n', 1), 'n is not known here.');
  await c.quit();
});

session('an imported function is stepped into in its own file', async c => {
  mkdirSync(join(folder, 'lib'));
  const lib = file('lib/rates.axiom', 'import { base } from "../base.axiom"\n\nrate: Integer -> Integer ! {} = {\n    km => {\n        let all = base(km)\n        return all * 2\n    }\n}\n');
  const base = file('base.axiom', 'base: Integer -> Integer ! {} = { n => n + 1 }\n');
  const path = file('main.axiom', 'import { rate } from "./lib/rates.axiom"\n\nprice = rate(4)\n');
  assert.equal(await c.start({ program: path }, { [lib]: [6] }), 'breakpoint rate:6');
  assert.deepEqual(c.stack.map(f => f.source.path), [lib, path]);
  assert.equal(await c.names(), 'km=4 all=5');
  assert.equal(await c.go('stepBack'), 'step rate:5');
  assert.equal(await c.go('stepIn'), 'step base:1');
  assert.equal(c.stack[0].source.path, base);
  await c.quit();
});

session('a breakpoint moves to a line that runs or says why it does not', async c => {
  await c.start({ program: math, stopOnEntry: true }, { [math]: [1, 5, 8, 14, 15, 19, 22, 23], [join(folder, 'absent.axiom')]: [1] });
  const told = c.set[math].map(b => b.verified ? b.line : b.message);
  assert.deepEqual(told, [
    2, 5,
    'Nothing runs on this line: it is in no function and in no value that calls one.',
    17, 17,
    'No statement of total follows this line.',
    'Nothing runs on this line: it is in no function and in no value that calls one.',
    23
  ]);
  const [absent] = c.set[join(folder, 'absent.axiom')];
  assert.equal(absent.verified, false);
  assert.match(absent.message, /There is no file/);
  await c.quit();
});

session('lines and columns are counted as the editor says', async c => {
  assert.equal(await c.start({ program: math, line: 23 }, { [math]: [16] }, { linesStartAt1: false, columnsStartAt1: false }), 'breakpoint total:16');
  assert.deepEqual([c.set[math][0].line, c.stack[0].column], [16, 8]);
  await c.quit();
});

session('a launch that cannot run says what to write', async c => {
  await c.get('initialize', {});
  const refused = async args => {
    const answer = await c.ask('launch', args);
    assert.equal(answer.success, false);
    assert.equal(answer.body.error.format, answer.message);
    return answer.message;
  };
  assert.match(await refused({}), /`program`/);
  assert.match(await refused({ program: 'math.axiom' }), /absolute/);
  assert.match(await refused({ program: join(folder, 'absent.axiom') }), /There is no file/);
  assert.equal(await refused({ program: math, expression: 'fact' }), 'fact is a function and needs an input. Write a call in `expression`, for example `fact(1)`.');
  assert.equal(await refused({ program: math, line: 4 }), 'fact is a function and needs an input. Write a call in `expression`, for example `fact(1)`.');
  assert.equal(await refused({ program: math, expression: 'nothing(1)' }), 'nothing(1): nothing is not known here.');
  assert.match(await refused({ program: math, line: 99 }), /no line 99/);
  const net = file('net.axiom', 'effect Net\nsend: Integer -> Integer ! {Net} = { n => n }\n');
  assert.equal(await refused({ program: net, expression: 'send(1)' }), 'send(1): send has effects ({ Net }) and is not run.');
  assert.match(await refused({ program: net }), /`expression`/);
  await c.quit();
});

session('a program that never ends is recorded up to the bound', async c => {
  const path = file('spin.axiom', 'spin: Integer -> Integer ! {} = {\n    n => {\n        var i = 0\n        while i >= 0 { i = i + 1 }\n        return i\n    }\n}\nx = spin(1)\n');
  assert.equal(await c.start({ program: path }), 'exception spin:4');
  assert.match((await c.event('output')).body.output, /are left out/);
  assert.match(c.stop.text, /^Not reached within/);
  assert.deepEqual(c.stack.map(f => f.name), ['spin', 'x']);
  await c.quit();
});

session('terminate ends the session and closing stdin ends the process', async c => {
  await c.start({ program: math, stopOnEntry: true });
  await c.get('pause', { threadId: 1 });
  await c.get('terminate', {});
  await c.event('terminated');
  assert.equal((await c.ask('restartFrame', {})).success, false);
  c.child.stdin.end();
  assert.equal(await c.exit, 0);
});

test('an editor can start the adapter through require', { timeout: 30_000 }, async () => {
  const client = new Client(['-e', 'require(process.argv[1])', adapter]);
  try {
    assert.equal(await client.start({ program: math, stopOnEntry: true }), 'entry result:23');
    await client.quit();
  } finally { client.child.kill(); }
});

test('the manifest names the adapter that is built', () => {
  const manifest = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'));
  const [debug] = manifest.contributes.debuggers;
  assert.deepEqual([debug.type, debug.runtime, debug.languages], ['axiom', 'node', ['axiom']]);
  assert.equal(fileURLToPath(new URL(`../${debug.program}`, import.meta.url)), adapter);
  assert.deepEqual(manifest.contributes.breakpoints, [{ language: 'axiom' }]);
  assert.deepEqual(Object.keys(debug.configurationAttributes.launch.properties), ['program', 'expression', 'line', 'stopOnEntry']);
});
