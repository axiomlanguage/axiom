/** Bridge the workflow's named ports and the numeric rows used by flow-layout.axiom. */
import { arrange, type Grid } from "./flow-layout.js";
import type { Layout, Place, Port, Workflow } from "./workflow.js";

export interface FlowLayout extends Layout {
  /** A target position for every unwired case. The port itself identifies the branch. */
  outlets: Map<Port, Place>;
}

const row = (cells: number[]): Grid<number> => ({ width: cells.length, height: 1, cells });

export function flowPlaces(flow: Workflow): FlowLayout {
  const index = new Map(flow.nodes.map((node, i) => [node.id, i]));
  const starts = [0], targets: number[] = [], open: Port[] = [];
  for (const node of flow.nodes) {
    for (const port of node.ports) {
      const target = port.open || port.to === null ? undefined : index.get(port.to);
      if (target === undefined) {
        targets.push(flow.nodes.length + open.length);
        open.push(port);
      } else {
        targets.push(target);
      }
    }
    starts.push(targets.length);
  }
  // An open case is a leaf. It has no edges of its own.
  for (let i = 0; i < open.length; i++) starts.push(targets.length);
  const { x, y, width, height, nodeWidth, nodeHeight } = arrange({ starts: row(starts), targets: row(targets) });
  const box = (i: number): Place => ({ x: x.cells[i], y: y.cells[i], width: nodeWidth, height: nodeHeight });
  const places = new Map(flow.nodes.map((node, i) => [node.id, box(i)]));
  const outlets = new Map(open.map((port, i) => [port, box(flow.nodes.length + i)]));
  return { width, height, places, outlets };
}
