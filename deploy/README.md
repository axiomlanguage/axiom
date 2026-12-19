# The Axiom editor in the cluster

The cluster runs a pinned editor image. The deployment configuration
supplies the private host names and registry address. Keep these values
outside the source tree.

`axiom serve` is one static binary with the page and the core embedded. It
needs no runtime, no database and nothing on the network except its port. The
image is that binary on an empty base, about 1.6 MB compressed.

| What | Where |
| --- | --- |
| Address | Private ingress with TLS. Use the host configured by the operator. |
| Image | `$AXIOM_REGISTRY/dotnaos/axiom/axiom-editor:sha-<commit>`, deployed by digest |
| Built by | [deploy/publish.sh](publish.sh) using an authenticated self-hosted publisher |
| Image definition | `publish.sh` writes the image directly; [`deploy/Containerfile`](Containerfile) builds the same image with BuildKit. Keep the two in step. |
| Manifests | DotNaos/gitops: `apps/base/axiom-editor`, `clusters/pilot/apps/axiom-editor`, the Flux Kustomization `axiom-editor`, `deployments/apps.json`, and the `axiom` route in `clusters/pilot/apps/private-app-domains/registry.json` |
| Files | Retained local volume for project data and a synchronized, read-only checkout |

The manifests follow the other small apps: restricted pod security, a quota,
`runAsNonRoot` with user 10001, read-only root, no capabilities, default-deny
network policies with ingress only from Traefik, probes on `/healthz`, one
replica with `Recreate` because there is one writer.

**The service has no login.** Anyone who reaches the route can edit the files,
so it stays on the private ingress; it gets no public route.

## Publishing a new image

Run the build from a clean checkout on a Linux host. The script needs
Git, Node.js, npm, Rust with the WebAssembly and musl targets, tar, gzip,
sha256sum and jq. A local build needs no registry credentials.

```sh
deploy/publish.sh
```

For a direct push, set `AXIOM_REGISTRY` to the private registry host and
optional port, without a scheme or repository path. Sign in with the
publisher account through the host's credential helper. The script checks
that a destination is configured before starting the build.

```sh
deploy/publish.sh --push
```

To publish a previously built layout, use `crane push <layout> <image>`
and compare `crane digest <image>` with the recorded digest.

`publish.sh` clones the commit clean, runs `npm ci`, `npm run build`,
`cargo test --workspace`, the musl release build and a smoke test, writes the
one layer and the OCI layout itself (so the digest is known before the push),
pushes `sha-<commit>` and checks that the registry reports the same digest.
Without `--push` it only builds. The password never appears on a command line
or in the terminal.

Then pin the printed `sha-<commit>@sha256:…` in
`apps/base/axiom-editor/app.yaml` in DotNaos/gitops, validate with
`kustomize build | kubeconform`, open the pull request and merge it (gitops has
no CI); Flux rolls it out.

Use a publisher identity scoped to the Axiom image repository. Manage
credentials through the private deployment environment.

## The MCP server beside it

Run `axiom mcp` as a separate deployment on port 4871. It opens no
workspace files and needs no data volume. Route `/mcp` to it ahead of the
editor route and pin its image independently. The public connector needs
its own HTTPS endpoint and access policy. Keep the editor on the private
ingress. Verify the connector from an authorized client and verify that
other clients cannot access it.

## Shown inside Chat

DotNaos Chat lists the editor as the app plugin `axiom` and frames this
address (DotNaos/chat `docs/axiom-plugin.md`). The editor allows a frame only
from origins named with `--allow-frame`; they are arguments of the Deployment
in DotNaos/gitops `apps/base/axiom-editor/app.yaml`, next to `--allow-host`.
The image must be built from a commit that knows the flag.

## The dev editor

Three scripts in [dev-host](dev-host) maintain the development checkout.

- `install.sh` writes the systemd user units `axiom-dev.service`,
  `axiom-dev-update.service` and `axiom-dev-update.timer`, copies the other two
  scripts to `~/.local/share/dotnaos/axiom-dev/bin` and runs the first update.
- `update.sh` (every 5 minutes) fetches `main` into the host's own checkout,
  builds the page and the binary there (`npm ci`, `npm run build`,
  `cargo build --release`, two jobs, niced) and restarts the editor only when a
  new binary was built. A commit that does not build, or a binary that does not
  answer `/healthz`, keeps the previous one.
- `run.sh` starts `axiom serve` on that checkout, on `127.0.0.1:18351`.

The dev editor serves the repository itself, so `README.axiom`, `work.axiom`
and `roadmap.axiom` are there as `main` has them. An edit made there is not
committed and lasts until `main` moves.

The default service listens on loopback. Before installing or updating
the service behind an ingress, put all allowed host names in
`$AXIOM_DEV_HOME/hosts.env`. The default directory is
`~/.local/share/dotnaos/axiom-dev`. Use a single space-separated list.
For example, a test deployment could use

```text
AXIOM_DEV_NAMES="dev.example.org editor.example.org"
```

Reinstall the units once to enable the optional environment file. After
editing it, restart `axiom-dev.service`. The service reads this file outside
the Git checkout. The production image remains pinned.

## Not done

- Never put a plain copy of this repository on the volume: it goes stale. It is there only as the synced clone `DotNaos/axiom/`.
- The clone is read only in the editor. Saving an edit there as a commit (a service with its own credentials and a commit rule) is later work, see `work.axiom`, namespace `Editor`; the owner's files at the top stay on the volume.
- The volume is not in the live backup yet.
- The Containerfile itself has not been built with BuildKit; `publish.sh` is
  what publishes.
