# Write Axiom in Axiom

Aim for **zero handwritten source files outside Axiom**. Write behavior,
tests, configuration, documentation and build steps in `.ax` or `.axiom`.
If Axiom cannot express something yet, record the missing capability in
`work.axiom` and keep the existing implementation working.

## Minimize inline code in other languages

Model logic and structure in Axiom and generate the target syntax.
For example, define styles with `axiom:css` as in [the editor stylesheet](web/style.axiom).
A script copied into a string, template or tagged block still counts
as handwritten code in another language.

When a renderer, integration or test needs literal syntax, keep only
the smallest fragment it needs. Keep decisions and control flow in Axiom.

## What belongs in Git

Git accepts new Axiom files outside dependency and build directories.
The root [`.gitignore`](.gitignore) lists two kinds of exceptions by exact path.

**Build artifacts** let a clean checkout start the compiler or use a
generated interface before it can rebuild it. Keep the compiler seed
and checksum together using the [bootstrap instructions](compiler/README.md).
[The build plan](compiler/artifacts.axiom) defines the Rust, TypeScript,
HTML and CSS outputs. Regenerate them in a fresh directory with
`compiler/generate-artifacts.sh target/native/axiomc target/generated`.
Compare the output and test the consumer before updating tracked files.

**Repository files** include the license, Git and packaging rules,
and the private instructions in `AGENTS.md` and `GOALS.md`. Keep these
few files readable by the tools and people that need them.

## Migrate one component at a time

Ignore rules leave tracked files in place. Replace each handwritten
implementation only after the Axiom version passes the same tests.
Remove the old file when its consumers have switched.

Before adding an artifact, document its source, regeneration command
and why a clean checkout needs it. Remove its recipe from the tracked
outputs when the build can create it before first use.

## Update the rules

Edit [the private model](private/repository.axiom), [Git rules](src/settings/gitignore.axiom) or the build plan.
Preview both outputs from the repository root and review each new path.

    axiom render private/repository.axiom goals
    axiom render compiler/artifacts.axiom editor --to src/settings/gitignore.axiom Ignore

Check a proposed path with `git check-ignore -v --no-index -- <path>`.
