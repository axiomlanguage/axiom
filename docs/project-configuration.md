# Project configuration

Axiom 0.6 adds a passive reader for repository and deployment declarations inside a
project. The existing `config` syntax is unchanged. `repo`, `deployments`, `host`
and `runtime` are profile conventions, not provider-specific grammar keywords.

```text
import { Host as QaPc } from "./host.config.axiom"

project Systems {
    config repo {
        url: Text = "https://example.test/systems.git"
    }
    config deployments {
        config production {
            host = QaPc
            runtime: {native, container} = native
        }
    }
}
```

## Project versus feature

Attach this metadata to an actual project/application boundary. An internal feature
or a delivery plan should not become a new `project` just to use these fields.
Use modules/functions or work namespaces instead; see [the modeling guide](../.agents/skills/axiom/references/modeling.md).
The feature specification for this reader is a `module ProjectConfiguration`;
its implementation-anchor paths remain unchanged.

## Read and inspect

Open a Axiom file and run **Axiom: Inspect Project Configuration** from the command
palette. It opens an untitled JSON snapshot beside the source. Unsaved Axiom and
imported configuration edits are included; inspection does not save, export,
change the original document, open the repository URL or deploy anything.
The snapshot is deliberately marked `purpose: "inspection-only"`.

The portable API is `inspectProjectConfiguration(analysis, sourceUri?)` in
`src/projectConfiguration.ts`, with the existing `analyze` result as input.
It is a typed adapter to `crates/axiom-core/src/configuration.rs`, compiled to
WebAssembly for the editor. The Rust reader imports no editor, filesystem,
process or network APIs; the adapter loads the bundled module at initialization.
The result contains:

- `projects`: project identity and directly attached configuration entries;
- `definitions`: referenced configuration/value declarations, each stored once;
- `findings`: parser evidence plus bounded profile/inspection diagnostics.

Each entry retains its source URI, declaration path, UTF-16 range, annotation and
value. References remain explicit source-backed edges, not copied host objects.
Missing, ambiguous and draft references have separate states and no guessed
replacement. Numbers retain exact decimal text rather than being rounded into
JavaScript numbers. Supported literal values are ordinary quoted strings,
booleans, null and finite states admitted by a declared constraint. Static
aliases are followed for profile type checks, with cycle/depth protection.
Arbitrary expressions, arrays, functions, environment lookups, shell commands,
MDX evaluation and unknown value syntax remain open; nothing is executed.

A snapshot is a view of the understood subset, not a roundtrip serialization of
all source or a proof that all syntax was understood. Preserve the authored Axiom
files. The current workspace/file limits still apply; detected limits remain
visible. Regenerate the snapshot explicitly after editing instead of maintaining
its JSON as a second source of truth.

## Minimal profile rules

Repository and deployment sections are optional. `repo` and `deployments` can be
inline config blocks or aliases to config blocks. A known `repo.url` must be text.
Each named member of `deployments` is a configuration; its optional `host` is a
config block/reference, and `runtime` is text or a declared finite state. Other
provider-specific fields are retained. No provider registry or closed list of
runtimes is hard-coded. No default branch, target host or production environment
is inferred. Missing metadata is not an automatic todo.

Concrete shape/type mismatches produce editor warnings. Missing definitions and
unsupported values remain informational. Supported constraint violations still
use the existing core errors. Duplicate fields/projects are never merged and no
last-value-wins rule is applied. Draft files retain lexical highlighting and no
ordinary Axiom diagnostics; an explicit inspection reports them as unvalidated.

## Boundaries

This is not a Systems YAML loader, an Architecture canvas importer, a package
manager, a deployment planner or an apply operation. It does not create stable
cross-repository identities or infer a live deployment from a declaration.
Adapter-specific required fields, exact versions, authorization and planning must
be checked at a future explicit export/apply boundary. Existing Systems YAML and
Architecture YAML/MDX remain authoritative until an adapter is separately reviewed.

The accepted ASCII algorithm/case-body syntax and `todo[refine]` remain a separate
language implementation task. This feature does not make those constructs checked.
