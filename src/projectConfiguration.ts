import type { Analysis } from "./core";
import type { Span } from "./syntax";

export interface ConfigurationLocation extends Span { uri: string; path: string[] }
export interface ConfigurationFinding extends ConfigurationLocation {
  code: string; message: string; severity: "information" | "warning" | "error";
}
export type ConfigurationValue =
  | { kind: "literal"; value: string | boolean | null }
  | { kind: "number"; text: string }
  | { kind: "state"; name: string }
  | { kind: "object"; entries: ConfigurationEntry[] }
  | { kind: "reference"; path: string[]; status: "resolved" | "missing" | "ambiguous" | "unvalidated"; targets: ConfigurationLocation[] }
  | { kind: "open"; reason: string; text: string };
export interface ConfigurationEntry {
  name: string;
  source: ConfigurationLocation;
  constraint?: string;
  value: ConfigurationValue;
}
export interface ProjectConfiguration {
  name: string;
  source: ConfigurationLocation;
  configuration: ConfigurationEntry[];
}
export interface ProjectConfigurationSnapshot {
  format: "axiom-project-configuration/v1";
  purpose: "inspection-only";
  projects: ProjectConfiguration[];
  definitions: ConfigurationEntry[];
  findings: ConfigurationFinding[];
}

import { callCore } from "./rustBridge";
import { analysisHandle } from "./analysisOwner";
/** Passive inspection performed by the shared Rust core. */
// @axiom implements "../docs/project-configuration.spec.axiom#ProjectConfiguration.Reader"
export function inspectProjectConfiguration(analysis: Analysis, sourceUri?: string): ProjectConfigurationSnapshot {
  // Decode the JSON snapshot directly so escaped UTF-16 code units round-trip.
  return JSON.parse(callCore<string>("inspectProjectConfiguration", { handle: analysisHandle(analysis), sourceUri })) as ProjectConfigurationSnapshot;
}
