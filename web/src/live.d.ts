/** One authenticated transport. Hosts have no access to the editor's input. */
interface LiveHost {
  actions: HTMLElement;
  call(action: string, args: object): Promise<unknown>;
  address(id: string): string;
  mode(): string;
  show(id: string, mode: string | undefined, info: string): void;
  showCode(): void;
  ready(session: LiveSession): void;
}
interface LiveEditor {
  input: HTMLTextAreaElement;
  readonly shown: string;
  readonly file: string;
  readonly generation: number;
  readonly shareable: boolean;
  readonly mode: string;
  show(id: string, source: string): Promise<void>;
  restore(): Promise<void>;
  redraw(): void;
  reveal(at: number): void;
  error(message: string): void;
}
export interface LiveSession {
  readonly active: boolean;
  join(id: string): Promise<void>;
  readonly busy: boolean;
  leave(): void;
  switchView(): void;
  info(): string;
}
declare global { interface Window { axiomLiveHost?: LiveHost } }
export function mountLive(editor: LiveEditor, actions: HTMLElement, host?: LiveHost): LiveSession;
