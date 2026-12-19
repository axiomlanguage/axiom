#!/usr/bin/env bash
# Compile and run the Axiom editor modules without a browser.
# All dependencies are supplied explicitly. No UI state is opened.
set -euo pipefail
compiler=$1
target=$2
dir=$(mktemp -d "$3/axiom-editor.XXXXXXXX")
export TMPDIR="$dir"
root=$(cd "$(dirname "$0")/.." && pwd)
case "$target" in
    1) platform=x86_64-linux; flags=() ;;
    2) platform=aarch64-linux; flags=() ;;
    3) platform=x86_64-macos; flags=(-arch x86_64) ;;
    4) platform=arm64-macos; flags=(-arch arm64) ;;
    *) exit 2 ;;
esac
cat > "$dir/calculations.ax" <<'AX'
import { Terminal } from "axiom:effects"
import { Move, lineIndex, mapPosition } from "./notation-map.axiom"
import { Sizing, sidebar, findings, clamp } from "./panels.axiom"
import { Branches, arrange } from "./flow-layout.axiom"
import { Routine, ViewRequest, visibleFlow, Reply, Revision, revise, Window, scale } from "./flow-view.axiom"
import { Entry, set, place } from "./tree.axiom"

positions: Integer -> Integer ! {} = {
    unused => {
        var starts = grid(4, 1, 2)
        starts[0, 0] = 0
        starts[3, 0] = 3
        var targets = grid(3, 1, 0)
        targets[0, 0] = 1
        targets[1, 0] = 2
        let result = arrange(Branches(starts: starts, targets: targets))
        if result.width != 312 or result.height != 165 { return 1 }
        if result.x[0, 0] != 90 or result.y[0, 0] != 12 { return 2 }
        if result.x[1, 0] != 12 or result.x[2, 0] != 168 { return 3 }
        if result.y[1, 0] != 111 or result.y[2, 0] != 111 { return 4 }
        return 0
    }
}

selection: Integer -> Integer ! {} = {
    unused => {
        let options: List(Routine) = [Routine(path: "dot", start: 0, end: 5), Routine(path: "dot.next", start: 7, end: 12)]
        if visibleFlow(ViewRequest(functions: options, selected: "dot", caret: 10)) != "dot.next" { return 5 }
        if visibleFlow(ViewRequest(functions: options, selected: "dot.next", caret: 20)) != "dot.next" { return 6 }
        let old: List(Reply) = [Reply(node: "a", value: "x"), Reply(node: "b", value: "y"), Reply(node: "c", value: "z")]
        let current = revise(Revision(history: old, node: "b", value: "new"))
        if count(current) != 2 or current(0).value != "x" or current(1).value != "new" { return 7 }
        if old(1).value != "y" or old(2).value != "z" { return 8 }
        if scale(Window(wide: 300, high: 300, width: 600, height: 900, zoom: 3)) != 2 { return 9 }
        return 0
    }
}

placement: Integer -> Integer ! {} = {
    unused => {
        let items: List(Entry) = [
            Entry(path: "b.ax", folder: "", above: "", folderName: "", stem: "b", declares: "B", kind: set, within: ["A"]),
            Entry(path: "a.ax", folder: "", above: "", folderName: "", stem: "a", declares: "A", kind: set, within: [])
        ]
        let placed = place(items)
        if count(placed) != 2 or placed(0).parent != "a.ax" or placed(1).parent != "" { return 10 }
        return 0
    }
}

main: Integer -> Integer ! {Terminal} = {
    n => {
        let layoutStatus = positions(n)
        if layoutStatus != 0 { return layoutStatus }
        let viewStatus = selection(n)
        if viewStatus != 0 { return viewStatus }
        let treeStatus = placement(n)
        if treeStatus != 0 { return treeStatus }
        if clamp(Sizing(part: sidebar, size: 900, room: 800)) != 400 { return 11 }
        if clamp(Sizing(part: findings, size: 12, room: 900)) != 48 { return 12 }
        let moves: List(Move) = [Move(fromStart: 1, fromEnd: 3, toStart: 2, toEnd: 10)]
        if mapPosition(moves, 1, false) != 2 or mapPosition(moves, 8, true) != 3 { return 13 }
        if mapPosition(moves, 5, false) != 12 or mapPosition(moves, 12, true) != 5 { return 14 }
        let starts: List(Integer) = [0, 3, 4, 9]
        if lineIndex(starts, 0) != 0 or lineIndex(starts, 4) != 2 { return 15 }
        if lineIndex(starts, 8) != 2 or lineIndex(starts, 9) != 3 { return 16 }
        return line("Editor calculations passed.")
    }
}
AX
units=()
for unit in panels flow-layout flow-view tree; do
    units+=("$root/web/src/$unit.axiom")
    cp "$root/web/src/$unit.axiom" "$dir/$unit.axiom"
done
cp "$root/src/notation-map.axiom" "$dir/"
units+=("$dir/notation-map.axiom" "$dir/calculations.ax")
"$compiler" check --units "${units[@]}" > "$dir/check"
grep -Fxq 'Native contracts and bodies checked.' "$dir/check"
"$compiler" compile --target "$platform" --units "${units[@]}" > "$dir/editor.s"
"${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/editor.s" -o "$dir/editor"
${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/editor" > "$dir/actual" || {
    status=$?
    echo "Editor check failed at $status for $platform" >&2
    exit 1
}
printf 'Editor calculations passed.\n' | cmp "$dir/actual" -
"$compiler" check --project "$dir" calculations.ax > "$dir/scoped.check"
cmp "$dir/check" "$dir/scoped.check"
"$compiler" compile --target "$platform" --project "$dir" calculations.ax > "$dir/scoped.s"
"${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/scoped.s" -o "$dir/scoped"
${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/scoped" > "$dir/scoped.out"
cmp "$dir/actual" "$dir/scoped.out"

# The tab operation open and the workflow verdict open have different
# meanings. Run both unchanged modules in their own project scopes.
for unit in tabset simulation; do
    cp "$root/web/src/$unit.axiom" "$dir/$unit.axiom"
done
cat > "$dir/interactions.ax" <<'AX'
import { Terminal } from "axiom:effects"
import { Tab, Tabs, Opening, Moving, Present, Marking, has, open, close, rename, mark, present } from "./tabset.axiom"
import { Atom, Domain, Branch, Step, Trial, Report, simulate } from "./simulation.axiom"
import * as Flow from "./simulation.axiom"

tabChanges: Integer -> Integer ! {} = {
    unused => {
        let original = Tabs(tabs: [Tab(path: "a", gone: false), Tab(path: "c", gone: true)], current: "a")
        if not has(Opening(tabs: original, path: "a")) or has(Opening(tabs: original, path: "b")) { return 13 }
        let added = open(Opening(tabs: original, path: "b"))
        if count(added.tabs) != 3 or added.current != "b" { return 14 }
        if added.tabs(0).path != "a" or added.tabs(1).path != "b" or added.tabs(2).path != "c" { return 15 }
        let restored = open(Opening(tabs: added, path: "c"))
        if count(restored.tabs) != 3 or restored.tabs(2).gone or restored.current != "c" { return 16 }
        let middle = close(Opening(tabs: added, path: "b"))
        if middle.next != "c" or middle.tabs.current != "c" or count(middle.tabs.tabs) != 2 { return 17 }
        let right = close(Opening(tabs: middle.tabs, path: "c"))
        if right.next != "a" or right.tabs.current != "a" { return 18 }
        let last = close(Opening(tabs: right.tabs, path: "a"))
        if last.next != "" or last.tabs.current != "" or count(last.tabs.tabs) != 0 { return 19 }
        let other = close(Opening(tabs: added, path: "a"))
        if other.next != "b" or other.tabs.tabs(0).path != "b" { return 20 }
        let gone = mark(Marking(tabs: added, path: "b", gone: true))
        if not gone.tabs(1).gone or gone.current != "b" { return 21 }
        let refreshed = present(Present(tabs: gone, files: ["b", "c"]))
        if not refreshed.tabs(0).gone or refreshed.tabs(1).gone or refreshed.tabs(2).gone { return 22 }
        let moved = rename(Moving(tabs: gone, from: "b", to: "c"))
        if moved.current != "c" or count(moved.tabs) != 2 or moved.tabs(1).path != "c" or moved.tabs(1).gone { return 23 }
        if count(original.tabs) != 2 or original.current != "a" or not original.tabs(1).gone or added.tabs(1).gone { return 24 }
        return 0
    }
}

gate: Integer -> Domain ! {} = { n => Domain(name: "Gate", members: ["yes", "no"]) }
sample: Text -> Atom ! {} = { text => Atom(text: text, kind: "name") }
start: List(Branch) -> Step ! {} = {
    links => Step(id: "start", kind: "trigger", subject: Atom(), domain: gate(0), branches: links, reply: Atom(), binds: "", forwarded: false)
}
fetch: (Text, Text) -> Step ! {} = {
    (answer, binding) => Step(id: "fetch", kind: "action", subject: Atom(), domain: gate(0),
        branches: [Branch(next: "end")], reply: sample(answer), binds: binding, forwarded: false)
}
finish: (Text, Bool) -> Step ! {} = {
    (text, direct) => Step(id: "end", kind: "end", subject: sample(text), domain: gate(0),
        branches: [], reply: Atom(), binds: "", forwarded: direct)
}
runTrial: (Text, List(Step), Text) -> Report ! {} = {
    (given, graph, expected) => simulate(Trial(first: "start", steps: graph, given: sample(given), expected: expected, output: gate(0)))
}

routing: Integer -> Integer ! {} = {
    unused => {
        let single = start([Branch(name: "yes", literal: "yes", next: "fetch")])
        let empty = runTrial("", [single], "")
        if empty.status != Flow.input or count(empty.trace.nodes) != 0 { return 25 }
        let invalid = runTrial("other", [single], "")
        if invalid.status != Flow.invalid or count(invalid.trace.ports) != 0 { return 26 }
        if runTrial("no", [single], "").status != Flow.open { return 27 }
        let unfinished = start([Branch(name: "yes", literal: "yes", open: true, next: "end")])
        if runTrial("yes", [unfinished, finish("yes", false)], "yes").status != Flow.open { return 28 }
        let ambiguous = start([Branch(name: "yes", literal: "yes"), Branch(binds: "any")])
        if runTrial("yes", [ambiguous], "").status != Flow.unknown { return 29 }
        let cycle = runTrial("yes", [start([Branch(next: "start")])], "")
        if cycle.status != Flow.unknown or count(cycle.trace.nodes) != 1 { return 30 }
        let pending = runTrial("yes", [single, fetch("", "")], "no")
        if pending.status != Flow.waiting or pending.waits != "fetch" or pending.result != "" { return 31 }
        if runTrial("yes", [single, fetch("invalid", "")], "").status != Flow.invalid { return 32 }
        return 0
    }
}

// The action replaces an older binding with its reply. The end reads
// the nearest binding. A direct return instead receives a forwarded value.
comparison: Integer -> Integer ! {} = {
    unused => {
        let first = start([Branch(name: "answer in Gate", binds: "answer", next: "fetch")])
        let graph: List(Step) = [first, fetch("no", "answer"), finish("answer", false)]
        let result = runTrial("yes", graph, "no")
        if result.status != Flow.pass or result.result != "no" { return 33 }
        let nodes = result.trace.nodes
        if count(nodes) != 3 or nodes(0) != "start" or nodes(1) != "fetch" or nodes(2) != "end" { return 34 }
        let ports = result.trace.ports
        if count(ports) != 2 or ports(0).id != "start" or ports(0).name != "answer in Gate" or ports(1).id != "fetch" { return 35 }
        let mismatch = runTrial("yes", graph, "yes")
        if mismatch.status != Flow.fail or mismatch.result != "no" { return 36 }
        let complete = runTrial("yes", graph, "")
        if complete.status != Flow.done or complete.result != "no" { return 37 }
        let direct = runTrial("yes", [first, fetch("no", ""), finish("", true)], "no")
        if direct.status != Flow.pass or direct.result != "no" { return 38 }
        let decide = Step(id: "fetch", kind: "decision", subject: sample("answer"), domain: gate(0),
            branches: [Branch(name: "yes", literal: "yes", next: "end")], reply: Atom(), binds: "", forwarded: false)
        if runTrial("yes", [first, decide, finish("answer", false)], "yes").status != Flow.pass { return 39 }
        if runTrial("yes", [first, decide, finish("absent", false)], "").status != Flow.unknown { return 40 }
        return 0
    }
}
main: Integer -> Integer ! {Terminal} = {
    n => {
        let tabs = tabChanges(n)
        if tabs != 0 { return tabs }
        let route = routing(n)
        if route != 0 { return route }
        let reports = comparison(n)
        if reports != 0 { return reports }
        return line("Editor interactions passed.")
    }
}
AX
"$compiler" check --project "$dir" interactions.ax > "$dir/interactions.check" || {
    head -3 "$dir/interactions.check" >&2
    exit 1
}
cmp "$dir/check" "$dir/interactions.check"
"$compiler" compile --target "$platform" --project "$dir" interactions.ax > "$dir/interactions.s" || {
    head -3 "$dir/interactions.s" >&2
    exit 1
}
"${CC:-cc}" ${flags[@]+"${flags[@]}"} "$dir/interactions.s" -o "$dir/interactions"
${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$dir/interactions" > "$dir/interactions.out" || {
    status=$?
    echo "Editor interaction failed at $status for $platform" >&2
    exit 1
}
printf 'Editor interactions passed.\n' | cmp "$dir/interactions.out" -
echo "44 editor checks passed on $platform (16 in both modes, 28 more in project mode)"
