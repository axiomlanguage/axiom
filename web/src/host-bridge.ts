/** Editor metadata for a framing host expressly configured on the server. */
type Point = { line: number; column: number };
export interface EditorState {
  kind: "editor";
  file: string | null;
  title: string;
  mode: string;
  cursor: Point;
  selection: { start: Point; end: Point; lines: number } | null;
  visibleRange: { startLine: number; endLine: number } | null;
  dirty: boolean;
  findingsAtCursor: { severity: string; line: number; column: number }[];
  extra: { surface: string; readOnly: boolean };
}

export function hostOrigins(config: string): Set<string> {
  const allowed = new Set<string>();
  for (const token of config.split(/\s+/)) {
    if (!token || token.includes("*")) continue;
    try {
      const url = new URL(token);
      if ((url.protocol === "https:" || url.protocol === "http:") &&
          !url.username && !url.password && url.pathname === "/" && !url.search && !url.hash) allowed.add(url.origin);
    } catch { /* Invalid entries never permit reporting. */ }
  }
  return allowed;
}

export function createHostBridge(
  snapshot: () => EditorState, config: string, win: Pick<Window, "parent" | "addEventListener"> = window,
  referrer = "",
): { notify: () => void } {
  const allowed = hostOrigins(config), parent = win.parent;
  if (!allowed.size || parent === win) return { notify() {} };
  let origin = "", sent = "", timer: ReturnType<typeof setTimeout> | undefined;
  const notify = () => {
    if (!origin || timer !== undefined) return;
    timer = setTimeout(() => {
      timer = undefined;
      const state = snapshot(), signature = JSON.stringify(state);
      if (signature === sent) return;
      parent.postMessage({ type: "chat:plugin-state", version: 1, state }, origin);
      sent = signature;
    }, 180);
  };
  win.addEventListener("message", (event: MessageEvent) => {
    if (event.source !== parent || !allowed.has(event.origin) ||
        event.data?.type !== "chat:plugin-state-request" || event.data.version !== 1) return;
    origin = event.origin;
    notify();
  });
  try {
    const enclosing = new URL(referrer).origin;
    if (allowed.has(enclosing)) {
      origin = enclosing;
      notify();
    }
  } catch { /* A blank referrer requires the verified parent handshake. */ }
  return { notify };
}
