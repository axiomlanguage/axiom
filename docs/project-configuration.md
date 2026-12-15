# Project configuration

A project can describe a repository and its deployments with ordinary
`config` declarations. The names `repo`, `deployments`, `host` and `runtime`
belong to the project profile. Both sections are optional.

## How the reader handles declarations

The reader preserves unknown values and records references to their source.
Reading a declaration never contacts a host or executes a deployment.
A concrete value with an unexpected shape produces a warning.

See the [project configuration specification](project-configuration.spec.axiom)
for the reader and inspection contracts.
