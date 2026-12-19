import type { DocumentModel } from "./core";
import { callCore } from "./rustBridge";

type Lease = { handle?: number };
// Bound native snapshots even when the JS collector defers finalizers. Evicted
// owners retain their immutable document snapshot and can rebuild on demand.
const MAX_RESIDENT_ANALYSES = 8;
const resident = new Map<number, Lease>();
function release(lease: Lease): void {
  if (lease.handle === undefined) return;
  callCore("release", { handle: lease.handle });
  resident.delete(lease.handle);
  lease.handle = undefined;
}
const finalizer = new FinalizationRegistry<Lease>(release);
const owners = new WeakMap<object, AnalysisOwner>();

export class AnalysisOwner {
  private readonly lease: Lease;
  constructor(handle: number, private readonly documents: DocumentModel[], private readonly rebuildOp: "analyzeDocuments" | "createNameResolver" = "analyzeDocuments") {
    this.lease = { handle };
    finalizer.register(this, this.lease);
    this.touch();
  }
  private touch(): void {
    const handle = this.lease.handle!;
    resident.delete(handle);
    resident.set(handle, this.lease);
    while (resident.size > MAX_RESIDENT_ANALYSES) release(resident.values().next().value!);
  }
  acquire(): number {
    if (this.lease.handle === undefined) {
      const snapshot = callCore<{ handle: number }>(this.rebuildOp, { documents: this.documents });
      this.lease.handle = snapshot.handle;
    }
    this.touch();
    return this.lease.handle!;
  }
  call<T>(op: string, args: object = {}): T {
    return callCore(op, { ...args, handle: this.acquire() });
  }
}
export function retainAnalysis(analysis: object, owner: AnalysisOwner): void {
  owners.set(analysis, owner);
}
export function analysisHandle(analysis: object): number {
  const owner = owners.get(analysis);
  if (!owner) throw new Error("Expected an analysis created by the Axiom Rust core");
  return owner.acquire();
}
