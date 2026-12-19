import { strict as assert } from "node:assert";
import * as vscode from "vscode";

type Message = { type: string; event?: string; command?: string; body?: Record<string, unknown> };

/** The debugger as the extension contributes it: VS Code starts the adapter, sets the breakpoint and steps. */
export async function runDebuggerChecks(root: vscode.Uri): Promise<void> {
  const uri = vscode.Uri.joinPath(root, "debug.axiom");
  await vscode.workspace.fs.writeFile(uri, new TextEncoder().encode(
    "twice: Integer -> Integer ! {} = {\n    n in Integer => {\n        let all = n * 2\n        return all\n    }\n}\nx = twice(4)\n"));
  await vscode.window.showTextDocument(await vscode.workspace.openTextDocument(uri));
  const inbox: Message[] = [], waiting: { wants: (m: Message) => boolean; done: (m: Message) => void }[] = [];
  const next = (what: string, wants: (m: Message) => boolean) => new Promise<Message>((done, fail) => {
    const i = inbox.findIndex(wants);
    if (i >= 0) { done(inbox.splice(i, 1)[0]); return; }
    const timer = setTimeout(() => fail(new Error(`The debugger sent no ${what}`)), 20000);
    waiting.push({ wants, done: m => { clearTimeout(timer); done(m); } });
  });
  const event = (name: string) => next(name, m => m.type === "event" && m.event === name);
  const tracker = vscode.debug.registerDebugAdapterTrackerFactory("axiom", {
    createDebugAdapterTracker: () => ({
      onDidSendMessage: (m: Message) => {
        const i = waiting.findIndex(w => w.wants(m));
        if (i >= 0) waiting.splice(i, 1)[0].done(m); else inbox.push(m);
      }
    })
  });
  let over = false;
  const ended = new Promise<void>(done => {
    const listener = vscode.debug.onDidTerminateDebugSession(() => { over = true; listener.dispose(); done(); });
  });
  const breakpoint = new vscode.SourceBreakpoint(new vscode.Location(uri, new vscode.Position(2, 0)));
  vscode.debug.addBreakpoints([breakpoint]);
  try {
    assert.ok(await vscode.debug.startDebugging(vscode.workspace.workspaceFolders![0], { type: "axiom", request: "launch", name: "x", program: uri.fsPath }), "the debug type is contributed");
    assert.equal((await event("stopped")).body?.reason, "breakpoint");
    const session = vscode.debug.activeDebugSession!;
    const line = async () => (await session.customRequest("stackTrace", { threadId: 1 })).stackFrames[0].line as number;
    assert.equal(await line(), 3);
    await session.customRequest("next", { threadId: 1 });
    await event("stopped");
    assert.equal(await line(), 4);
    assert.equal((await session.customRequest("evaluate", { expression: "all + n" })).result, "12");
    await session.customRequest("stepBack", { threadId: 1 });
    await event("stopped");
    assert.equal(await line(), 3);
    await session.customRequest("continue", { threadId: 1 });
    assert.equal((await event("output")).body?.output, "x = 8\n");
    await event("terminated");
    await ended;
    console.log("PASS: debugger stops at a breakpoint, steps forward and back, and gives the value");
  } finally {
    vscode.debug.removeBreakpoints([breakpoint]);
    tracker.dispose();
    if (!over) await vscode.debug.stopDebugging();
    await vscode.workspace.fs.delete(uri);
  }
}
