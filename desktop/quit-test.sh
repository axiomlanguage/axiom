#!/bin/zsh
# The desktop app quits when asked (2026-12-10: it did not, while a folder
# dialog from the launch was open behind other windows). Starts the binary
# without a folder and with one, asks it to quit as `osascript … quit` and
# Cmd+Q do (NSRunningApplication terminate, a quit Apple Event), and fails
# when it still runs after five seconds. The app shares its data folder with
# the installed Axiom Dev: the kept folders are put back after.
#
# Usage: desktop/quit-test.sh <path to axiom-desktop> [scratch folder]
set -u
BIN=${1:?the path to the axiom-desktop binary}
SCRATCH=${2:-${TMPDIR:-/tmp}/axiom-quit-test}
DATA="$HOME/Library/Application Support/dev.axlang.axiom.dev"
mkdir -p "$SCRATCH/folder" "$SCRATCH/kept"
print 'A {\n}' > "$SCRATCH/folder/a.axiom"
for kept in last-folder recent-folders; do
  rm -f "$SCRATCH/kept/$kept"
  [[ -f "$DATA/$kept" ]] && cp "$DATA/$kept" "$SCRATCH/kept/$kept"
done
put_back() {
  for kept in last-folder recent-folders; do
    if [[ -f "$SCRATCH/kept/$kept" ]]; then cp "$SCRATCH/kept/$kept" "$DATA/$kept"; else rm -f "$DATA/$kept"; fi
  done
}
trap put_back EXIT

failed=0
quits() { # $1: what is tried, then the arguments of the app
  local what=$1; shift
  # Without a folder the app opens the last one: none is kept for the try.
  rm -f "$DATA/last-folder" "$DATA/recent-folders"
  "$BIN" "$@" > "$SCRATCH/app.log" 2>&1 &
  local pid=$!
  sleep 4
  osascript -l JavaScript -e "ObjC.import('AppKit'); \$.NSRunningApplication.runningApplicationWithProcessIdentifier($pid).terminate" > /dev/null
  for i in {1..20}; do
    if ! kill -0 $pid 2> /dev/null; then print "ok: $what, quit after $((i * 250)) ms"; return; fi
    sleep 0.25
  done
  print "FAILED: $what, still running five seconds after quit"
  kill -9 $pid
  failed=1
}
quits "without a folder"
quits "with a folder" "$SCRATCH/folder"
exit $failed
