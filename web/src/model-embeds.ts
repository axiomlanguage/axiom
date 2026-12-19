/** The built-in view of a solid shown on hover (web/src/app.ts, `hovered`). The slider moves only its preview until a value is chosen. */
import { Model } from "./model.js";
import { controlOf, nearest, parameterAt, within, type Parameter, type Solid, type Solids } from "./solid.js";

const el = <K extends keyof HTMLElementTagNameMap>(tag: K, cls: string): HTMLElementTagNameMap[K] => {
  const node = document.createElement(tag);
  node.className = cls;
  return node;
};

interface Card {
  host: HTMLElement;
  canvas: HTMLElement;
  view?: Model;
  controls: HTMLElement;
  text: string;
  locked: boolean;
  frame: number;
}

export class ModelEmbeds {
  private readonly cards = new Map<string, Card>();
  constructor(
    private readonly reveal: (start: number, end: number) => void,
    private readonly write: (text: string, field: Parameter, value: string) => void,
    private readonly read: (text: string) => Solids,
    private readonly previewPrimary?: (solids: Solids, caret: number) => void,
  ) {}

  show(root: HTMLElement, text: string, found: Solids | undefined, wanted: Map<string, Solid>, caret: number, locked: boolean, primary?: string): void {
    for (const [key, card] of this.cards) {
      if (wanted.has(key)) continue;
      card.view?.dispose();
      cancelAnimationFrame(card.frame);
      this.cards.delete(key);
    }
    if (!found) return;
    for (const slot of root.querySelectorAll<HTMLElement>(".cad-embed-slot")) {
      const key = slot.closest<HTMLElement>("[data-embed]")?.dataset.embed;
      const part = key && wanted.get(key);
      if (!key || !part) continue;
      let card = this.cards.get(key);
      if (!card) {
        const host = el("section", "cad-embed"), canvas = el("div", "cad-embed-model"), controls = el("div", "cad-controls");
        host.setAttribute("aria-label", `Model of ${part.name}`);
        host.append(canvas, controls);
        card = { host, canvas, controls, text: "", locked, frame: 0 };
        this.cards.set(key, card);
      }
      if (card.host.parentElement !== slot) slot.append(card.host);
      const inPrimary = primary === part.path;
      card.host.toggleAttribute("data-primary-embed", inPrimary);
      card.canvas.hidden = inPrimary;
      if (inPrimary) {
        if (card.view) {
          card.view.dispose();
          card.canvas.replaceChildren();
          card.view = undefined;
        }
      } else {
        card.view ??= new Model(card.canvas, { reveal: this.reveal });
        card.view.show({ solids: [part], sources: found.sources }, caret);
      }
      if (card.text === text && card.locked === locked) {
        this.active(card.controls, parameterAt(part, caret)?.name);
        continue;
      }
      cancelAnimationFrame(card.frame);
      card.text = text;
      card.locked = locked;
      card.controls.replaceChildren(...(part.parameters ?? []).map(field => this.control(card!, part, field, text, locked)));
      this.active(card.controls, parameterAt(part, caret)?.name);
    }
  }

  private active(controls: HTMLElement, name: string | undefined): void {
    for (const el of controls.children) el.toggleAttribute("data-selected", (el as HTMLElement).dataset.field === name);
  }

  private control(card: Card, part: Solid, field: Parameter, text: string, locked: boolean): HTMLElement {
    const label = el("label", "cad-control"), name = el("span", "cad-control-name"), output = el("output", "cad-control-value");
    name.textContent = field.name;
    output.value = field.shown;
    label.dataset.field = field.name;
    label.append(name, output);
    const range = sliderRange(field);
    if (!range) return label;
    const slider = el("input", "cad-slider");
    slider.type = "range";
    slider.min = String(range.min);
    slider.max = String(range.max);
    slider.step = String(range.step);
    slider.value = String(range.value);
    slider.setAttribute("aria-label", `${part.name} ${field.name}`);
    slider.setAttribute("aria-valuetext", output.value);
    slider.disabled = locked;
    label.append(slider);

    slider.addEventListener("input", () => {
      const value = String(range.read(slider.valueAsNumber));
      output.value = value;
      slider.setAttribute("aria-valuetext", value);
      this.active(card.controls, field.name);
      cancelAnimationFrame(card.frame);
      card.frame = requestAnimationFrame(() => {
        if (card.text !== text) return;
        try {
          const preview = this.read(text.slice(0, field.value_start) + value + text.slice(field.value_end));
          const shown = preview.solids.find(s => s.path === part.path);
          if (!shown?.tree) return;
          if (card.view) card.view.show({ solids: [shown], sources: preview.sources }, field.start);
          else this.previewPrimary?.(preview, field.start);
        } catch { /* The last valid picture stays. */ }
      });
    });
    slider.addEventListener("change", () => {
      const value = String(range.read(slider.valueAsNumber));
      cancelAnimationFrame(card.frame);
      if (card.text === text && text.slice(field.value_start, field.value_end) !== value) this.write(text, field, value);
    });
    return label;
  }
}

interface Range { min: number; max: number; step: number; value: number; read(n: number): number }

export function sliderRange(field: Parameter): Range | undefined {
  const number = field.number;
  if (number === null || !Number.isFinite(number)) return undefined;
  const length = ["wide", "deep", "high", "radius"].includes(field.name);
  const nonnegative = ["top", "round"].includes(field.name);
  const count = field.name === "count";
  const valid = (n: number) => Number.isFinite(n) && (!length || n > 0) &&
    (!nonnegative || n >= 0) && (!count || Number.isInteger(n) && n >= 1 && n <= 64);
  if (!valid(number)) return undefined;
  // A size that has to be in a set of numbers is moved inside that set: its
  // ends are the ends of the slider and its step is the step. An end the set
  // leaves open is as far from the value as for a size without a set.
  if (field.bounds && within(field.bounds, number)) {
    const bounds = field.bounds, control = controlOf(bounds, field.shown);
    const reach = Math.min(100_000, Math.max(5, Math.abs(number)));
    const floor = length ? control.step : nonnegative ? 0 : -Infinity;
    const min = nearest(bounds, Math.max(floor, control.min ?? number - reach)), max = nearest(bounds, control.max ?? number + reach);
    if (!(max > min) || !valid(min)) return undefined;
    return { min, max, step: control.step, value: number, read: n => nearest(bounds, n) };
  }
  if (field.constrained) {
    const choices = [...new Set(field.choices.filter(valid))].sort((a, b) => a - b);
    const value = choices.indexOf(number);
    if (choices.length < 2 || value < 0) return undefined;
    return { min: 0, max: choices.length - 1, step: 1, value, read: n => choices[Math.round(n)] };
  }
  if (count) return { min: 1, max: 64, step: 1, value: number, read: n => Math.round(n) };
  const span = Math.min(100_000, Math.max(5, Math.abs(number)));
  // Use the written value as a tick even for values such as 2.65.
  const step = Number.isInteger(number) ? 1 : 0.01;
  const floor = length ? step : nonnegative ? 0 : number - span;
  const steps = Math.floor((number - Math.max(floor, number - span)) / step);
  if (steps < 0 || number + span <= number) return undefined;
  return { min: number - steps * step, max: number + Math.floor(span / step) * step, step, value: number, read: n => Number(n.toPrecision(12)) };
}
