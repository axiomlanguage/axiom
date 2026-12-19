# DotNaos agent rules

rules-version: 2026-11-06.3

Local redaction of the 2026-11-06.2 snapshot, with the owner’s Axiom license decision.
Current platform rules apply subject to explicit owner instructions.

Platform rules the owner has set for every agent (Claude Code, Codex and any other) and every
DotNaos repository. They apply on top of the repository's own `AGENTS.md`. A newer dated
rule replaces an older instruction that contradicts it, unless the owner says otherwise.

How changes reach agents: sessions with the DotNaos dotfiles hooks receive a change to this
file within seconds. Every repository carries a copy through Project Template. Change it only
by pull request, and bump `rules-version` (date plus counter) with every change. One rule:
one sentence, the date, who the owner said it to, and where his words are recorded (agent-memory
event IDs, PRs or skills). "the owner to X" means the words reached the rule through session X.

## Rules

1. **No GHCR.** Do not push to, pull from or pin `ghcr.io`, not even as a backup; images are
   built by us and live in the self-hosted zot registry. Transition (DevOps manager,
   infrastructure#1348): images already deployed from GHCR keep running until their app is
   migrated, but nothing new goes there. (2026-11-06; the owner directly to the DevOps manager, `3fd29168`; the owner to the agent manager, `0f217ea3`)
2. **Store nothing on GitHub Actions.** No Actions cache and no artifacts; caches live on the
   self-hosted runners or in zot. (2026-11-05; the owner's wish as recorded in dotfiles#90, no
   verbatim quote)
3. **CI runs self-hosted.** Every GitHub Actions job uses self-hosted runners (ARC on the primary build host,
   lab servers, the laptop runner); only work that technically needs a hosted runner, such as
   macOS/Xcode builds, stays hosted. (2026-11-06; the owner to the agent manager, `ee52b983`)
4. **CI jobs take at most 10 minutes, and limits are never raised.** Aim for about 5 minutes
   of wall time per PR; split long jobs into short parallel ones and cache instead of
   increasing `timeout-minutes` or similar limits. (2026-11-06; the owner to the agent manager, `0fad76af`, `585c4f17`, `6bb2e502`)
5. **Build once, promote.** The image or binary that passed PR verification is the one that
   gets deployed; never rebuild it after the merge. (2026-11-06; the owner to the agent manager,
   `c5710171`)
6. **License.** Axiom uses MIT for the owner's contributions by express decision
   on 2026-12-14 (see `AGENTS.md`). Other projects retain the platform default
   with the existing exception for `DotNaos/ripperdoc`. Forks retain upstream
   terms. (2026-11-06, `82d0402b`, `e4792a52`)
7. **Cross-repository changes go through Project Template.** Change the template, render and
   test a project from it, roll it out as one PR per repository, and merge; every PR gets
   auto-merge. `DotNaos/gitops` never has CI and merges right after a local `kustomize
   build`. (2026-11-06; the owner to the agent manager, `f9051187`, `35b62d2d`; gitops, `DotNaos/skills` `agent-manager/SKILL.md`)
8. **Linux hosts run NixOS.** That covers the primary build host, the laptop runner, the hosted Linux node and every future Linux host,
   declared in `DotNaos/systems` `nix/hosts/`; no new Debian hosts. (2026-11-06; the owner to the
   agent manager, `4ffe9385`, `1e1b4c6a`)
9. **Lab servers: throttle adaptively, keep the primary build host as fallback.** Use the shared lab hosts
   fully when nobody else needs them and back off when someone does; the
   lab VPN expires after about a day, so work must fall back to the primary build host. (2026-11-06; the owner to
   the agent manager, `02eb9aab`)
10. **The owner decides the technology stack; no new Python.** See "Technology Stack Ownership And
    Language Gate" in the global agent instructions
    ([dotfiles `context/base/claude/CLAUDE.md`](https://github.com/DotNaos/dotfiles/blob/main/context/base/claude/CLAUDE.md),
    [`context/base/codex/AGENTS.md`](https://github.com/DotNaos/dotfiles/blob/main/context/base/codex/AGENTS.md)).
11. **Never read secrets; create them through `secret-handoff`.** Agents create secrets without
    a web UI themselves with its Fast Lane (generated locally, written unseen to Doppler);
    secrets from a web UI need the owner's final click. See "Secrets anlegen" in the same global
    instructions. (2026-11-06; the owner to the agent manager, `21a5d320`)
12. **The agent manager merges.** Agents ask the agent-manager session to merge their PRs
    instead of merging themselves (gitops excepted, see rule 7); see the
    [repository invariants](https://github.com/DotNaos/architecture/blob/main/docs/repository-invariants.md).
    (2026-11-06; `DotNaos/skills` `agent-manager/SKILL.md`)
13. **Decide; ask the owner only what nobody else can answer.** Take decisions yourself or from the
    agent manager; ask the owner only for what an agent physically cannot do, such as a sudo
    password or a hardware step, and for rule 15. (2026-11-06; the owner to the agent manager, `DotNaos/skills` `agent-manager/SKILL.md`)
14. **The agent manager approves CI/CD changes in the owner's name.** Workflows, runner images,
    publish steps and template CI go to the agent manager instead of the owner; this replaces the
    older "manual approval" wording in the global instructions. Merging without green CI and
    removing a required check still need the owner's words. (2026-11-06; the owner to the agent
    manager, `de943898`)
15. **Spend no money without the owner's explicit yes in chat.** That covers snapshots, storage,
    upgrades, plans, paid APIs, domains and cloud resources, also small or recurring amounts;
    take the free way on own hardware first. Not even the agent manager decides this.
    (2026-11-06; the owner to the agent manager, `641ca704`)
