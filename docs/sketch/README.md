# Axiom sketch: one language for every level

A sketch of how Axiom could read and write, from intent down to machine
instructions and across to UI. Nothing here runs. Every file starts with
`@draft`, so today's linter skips it.

Goal (2026-12-06): very abstract and very exact in one language, every
abstraction level, easy to read, little to write, UI included.

## Files

1. `1-kernel.axiom`: the four things everything is written with.
2. `2-levels.axiom`: one function as intent, algorithm and Arm64 code.
3. `3-ui.axiom`: a view with state, layout and events.
4. `4-system.axiom`: a check done through a shell.
5. `5-types.axiom`: user-defined types of blocks, so any hierarchy can be modelled.
6. `6-roadmap.axiom`: target, stages on the way, and steps derived from the difference.
7. `7-parts.axiom`: a physical part with lengths and rules.
8. `8-examples.axiom`: examples and properties first; a body is valid only when they hold.
9. `9-adapters.axiom`: the outside world behind adapters that classify every answer.
10. `10-tree.axiom`: the whole hierarchy as keywords with quoted names.
11. `11-platform.axiom`: one installation for several people: users, environments, assistants, network.
12. `12-federation.axiom`: no centre: one installation per person, joined by gateways and links.
13. `13-central.axiom`: the small central part as a closed list of what it may do, and what happens without it.
14. `14-sharing.axiom`: own database per installation; cards with named fields cross the gateway; why that is safe by design.
15. `15-roles.axiom`: roles instead of products; providers in the background; one `use` line per installation.
16. `16-storage.axiom`: where the model lives (four stores by owner of the fact) and how it is changed.
17. `17-deltas.axiom`: target, observed now and deltas that must add up to the target; adopting a project that already has a tracker.
18. `18-merge.axiom`: own merge service as the truth, the forge as a one-way mirror.
19. `19-approval.axiom`: a signed stamp in the first line that says when the owner last approved the file.
20. `20-surfaces.axiom`: one stored form, several surfaces to read and write it, and the laws they keep.
21. `21-tools.axiom`: the developer tools declared in the language, and the three steps towards writing them in it.
22. `22-signing.axiom`: selections as sets of nodes with the usual set operations; signing and revoking any set, top down or bottom up, in a record that only grows.
23. `23-wire.axiom`: a protocol for models: read a selection with handles, answer with coded operations on the tree instead of text, rendered for the owner in his surface.
24. `24-stream.axiom`: a surface where every line is complete, checked while it is written; refuted lines are taken back and the stream continues from the last point that held.
25. `25-words.axiom`: English words for every sign (`UNION` for `|`), and queries typed in a terminal with completion, colours and a check before Enter.
26. `26-schedule.axiom`: where a roadmap comes from: target typed, now read, deltas, order and priority derived; what time adds (history read, forecast derived, a date typed only when it comes from outside).
27. `27-has.axiom`: a thing that also has what another type has (`has Logo`): declared once with defaults, written per thing only where it differs; union for alternatives, a type that demands a part as the interface.
28. `28-ends.axiom`: no open end: every value is a set of states, a transformation is a switch over all of them, every output is wired on (`<->`), taken case by case or ended on purpose (`[]`); effects and changing state only at the ends.
29. `29-picture.axiom`: a visualiser in Axiom: the chain from text to image as four switches without an open end, the laws that make the nested rectangles provably the picture of that text, and what the editor shows at the cursor (what the scope still has open, what the chain holds, the tinted region).
30. `30-stamp.axiom`: every file carries its stamp: `@draft`, `@open` or `@approved …` as its first line, a file without one is not valid (the rule is for files, not for a text in a playground); `axiom stamp` gives the files that exist theirs; a stamp line above a block signs a part of a file.
31. `31-combinations.axiom`: `2 of Color` is every choice of two members where the order does not count; a case names a property (`red`, `same, not red`, `white + black`) and the checker counts the combinations it takes, so none is listed by hand: one left out is open, one taken by two cases is named. Built in the core and the editor; places that count and counts as words are not.
32. `32-types.axiom`: a name alone is a type, a name with a block is a type with fields and types inside it, a type followed by a name is an instance; the braces can be left out and a name may stand in quotes. Built in the core, with an instance as a value of its type.
33. `33-states.axiom`: class, type and set are one thing: a type with fields is the set of every state they can take together, an instance is one of them, and what needs no instance is reached through the type (`Cat.describe`). Built: each value of an instance is held against the field of its type, and a comma ends a field. Not built: naming the fields left open, counting states, a match over a type.
34. `34-targets.axiom`: a target is a state to reach: `now Type { }` is the state that is, `target Type name { }` the one to reach, both instances of one type; the steps between them are derived, a target is taken apart by instances of its type inside it, the parts have to give what it states (gap, surplus, twice), and its state (`done`, `next`, `later`) is read. Built for one file with a typed `now`: the core, `axiom deltas` and the editor's picture. Not built: `now` read from the repository, the roadmap written as targets, history and forecast.
35. `35-render.axiom`: a structure is written once and rendered through a destination: a user interface is a tree of instances in words that are types, a destination is an instance that holds one text per type (`$name`, `$children`, `$field`), the words for the members of a set and what a text is escaped with, so the same structure becomes HTML or SwiftUI and the core knows neither. Built: the core, `axiom render`, examples/ui. Not built: flow charts of a function through the same rule, a preview in the editor, state and events.
36. `36-workflow.axiom`: a function is a workflow and a canvas edits its text: the input is the trigger, a call an action with its contract as typed ends, a `match` a decision, what a branch gives an end, anything else a node that shows its text; the graph is read from the text every time, a change on the canvas is one patch, a node is named by the labels on the way to it, and what does not fit is said on the node. Built: the core (`flow.rs`), the canvas in the editor, a walk with chosen outcomes. Not built: one node shared by two branches, arguments beyond a name, the notes in `check`, kinds of trigger and connectors.
37. `37-embeds.axiom`: an embed is a value shown where it is written: `@show` above a declaration asks an editor to show it, a line like `@draft` that means nothing to the language; without a name the value is shown by its shape (a set as its members, a colour, an address, a number), with a name it is written out through that destination, whose text for the type is its visualiser, and shown as a document of its own without an origin and without a network; a change made there is one patch of the value. Built: the core (`embed.rs`, `$value`), the rows and frames in both views of the editor. Not built: a visualiser that is a file of the folder (a component library, a model), fields of an instance, values fetched for a link.
38. `38-activity.axiom`: what agents do is seen beside the text, with two things kept apart: a change is seen (the editor looks at its folder, and a file that became another text is a change with the lines it touched) and what an agent does is said (`axiom say` names the agent, the person it works for, what it does and where; nothing checks it). Who a change is from is said only as far as it is known: a file found changed on disk names the agents that said they were on it as a guess. Built: the panel under the file list, the open file following the disk with its new lines marked in both views, `axiom say`. Not built: people, anything outside the served folder, a hook that makes a session say it by itself, a merge with typed text, keeping what happened.
41. `41-open.axiom`: a name is open, bound or written: an interface first, bound to code of another language, written in Axiom later; the ladder a repository climbs on its way to Axiom.
43. `43-show.axiom`: how a type is shown is said once, for the type (`show Angle = Dial`), found after a name in the request and before the shape of the value; since 2026-12-10 the request is `show(name)`, also in the body of a function, and `@show` is retired (point 9); an instance is shown by its fields; a value that is worked out can be shown when its function has no effect, inside a bound and only when asked; `show` is open, bound or written like any name of sketch 41, and written it gives a structure of sketch 35. Implementation choices remain subject to review. Built: `show Type = Renderer` in the file or with the type from the file that writes it (`by_type` in embed.rs), an instance shown and changed by its fields, arithmetic and functions with `! {}` worked out for a row, the command renamed to `axiom view`, and a `show` written in Axiom drawn through the destination of the file, with a control for each field it names as it is.
44. `44-stands-in.axiom`: a set says what its instances stand in (`Machine { in Site, Zone }`); an instance elsewhere is `invalid-nesting`, an instance whose parent is not read is information; the editor orders its file list by it. Built in the core and over the bridge; the file list is the editor's.
45. `45-hierarchy.axiom`: architecture diagrams are hierarchy diagrams: every instance a box inside the instance it is written in or whose folder holds its file, every field that names another instance an arrow labelled with it; logic stays with flow charts and the workflow canvas. Built: the core (`hierarchy.rs`), the side Architecture of the editor's picture with a switch per linking field. A box its type's `in` does not allow there (sketch 44) is tinted with the finding. A box is drawn by the `show` line of its type, the one `show(name)` uses, and shows the icon its type or the instance gives in a field of type `Icon`; `$icon` writes it in a destination. Not built: the diagram outside the editor, changes made from it, a component given the fields of the box.
46. `46-tree.axiom`: the first piece of the editor written in Axiom (where a file stands in the file list), and the steps of a body `axiom gen` gives for it: `let`, `var`, assignment, `for`, `if`, `and`/`or`/`not`, comparisons, `+`, fields, records and lists, in TypeScript and Rust. Built: the generator, web/src/tree.axiom and its generated file; the page calls it.
47. `47-components.axiom`: a standard library of components in Axiom (`import { Button } from "axiom:ui"`, built into the core from lib/), modelled on the list of HeroUI and written anew; more control by fields that are closed sets (layout, variants, sizes, tones, states, slots); a `frame` in a destination; one mechanism for pictures of instances: the `show` line of the type. Built: lib/ui.axiom with Html, lib/swiftui.axiom, `axiom render <file>` without `--to`, and the side UI of the editor's picture, drawn live beside the text with zoom and Fit. Icons on Button, Chip and Alert. `axiom:values`: Color, Url, Email, Percent, Length, Duration, used by Swatch and Link. Not built: a destination that adds to another, events.
48. `48-nixos.axiom`: the NixOS configuration of a host written in Axiom, its secrets named and never held (the value stays in Doppler), and `axiom gen <file> [instance] --to nix`, which writes one instance as a NixOS module; chosen over a render destination, with the trade-offs. Built: the emitter; the sets and a sample host in the architecture model, evaluated to the same system as the hand-written Nix.
49. `49-operations.axiom`: every file is a workflow: each statement (an import, a set, an instance, a value, `now`, `target`, a function, a line that declares nothing) is an operation, in the order of the text and inside the box of the instance it is written in, so the flow runs through the boxes of the architecture diagram (sketch 45). Built: the core (`operations.rs`, `operations` of the hierarchy), the tab File of the side Workflow, shown wherever the caret is in no function with a body. Not built: the steps of a body in the function's box, changes from the flow, the flow of a folder.
50. `50-ide.axiom`: our own IDE, decided on 2026-12-10: compatible with VS Code (its extensions install and run, through an extension host), plugins as MCP apps for people and agents alike, and the Axiom editor as its first form, written in Axiom piece by piece.
51. `51-around.axiom`: the editor shows the files around the open one, so the file list need not be opened: the other files of its instance above and below it as dimmed ghost text, indented as far as each stands in, without their imports; a click on a ghost line opens that file there and the line stays where it was; the open file's owners and what stands in it start unfolded, the rest folded to one line each. Built: web/src/around.ts and the editor's rows.
53. `53-languages.axiom`: a language is a set (`Markdown = language"markdown"`, every text written `markdown"…"`), and what shows it or turns it into another language is said for its set: `show Markdown = html`, `html: Markdown -> Html ! {}`, a translation the core has built in. `Doc = Markdown`, so `doc` texts are Markdown (2026-12-10). Built: lib/languages.axiom (`axiom:languages`), the core's Markdown reader (markdown.rs), `show(name)` of Markdown, the side Docs of the editor's picture, `axiom render notes.md`. Open: `latex` and `html` through their sets, a translation written in Axiom, the docs outside the editor, `.md` files in the editor.
54. `54-arrangement.axiom`: how the text and what is drawn of it stand (2026-12-10): `Arrangement = {beside, below, tabs}` (five until 2026-12-10; stacked became below, toggle tabs), said in web/editor.axiom (`views.arrangement`) and switched by the setting Arrangement. Built: the three arrangements for the editor's picture. Not built: one per `show(…)` embed, one said in the file shown, the site's playground.
56. `56-hover.axiom`: a type is drawn by a function on it, found by its contract (one input of the type, `! {}`, a result a destination of its file writes), and the editor shows a value while the pointer rests on its name (2026-12-10). Built: the function found by its contract (embed.rs, `drawer`), a destination with a text for the type, the value of the name at a place (`value_at`), and the hover in the editor with the controls that write; `show(name)`, `show(name, Name)` and `show Type = Name` are retired like `@show`. Open: the controls in the playground of the site.
57. `57-numerics.axiom`: numbers on a grid, so a solver can be written in Axiom and generated (2026-12-10). Built: `Grid(T)` with `t[i, j]`, `for i in a..b by s`, `while`, whole numbers and `%`, `sqrt`/`abs`/`min`/`max`/`floor`/`ceil`/`round`, and `axiom gen --to cpp`, and `each` loops as OpenMP with `max`/`min` reductions and, with `-DAXIOM_MPI`, split among MPI processes that share the lines they wrote. Open: MPI halos, Python.
58. `58-terminal.axiom`: a program in a terminal written in Axiom (2026-12-10): `axiom:terminal` names the lines of a screen (Screen, Header, Line, Note, Gap, Hint, Check, Task), its destination Terminal writes them with the colours of ANSI, and the program gives the fields that change while it runs (`render_given`). Built: the screens of `axiom setup` and `axiom uninstall` (crates/axiom-cli/src/setup.axiom). Open: drawing them in the editor, a list given by the program, the invite code before there is a binary.
59. `59-sets-and-maps.axiom`: Axiom has sets and maps, a set made of sets is written with round brackets (2026-12-10), and an operator means one thing: `| & \` on sets, `+ - * / %` and comparisons on numbers, `and or not` on Bool, none on a text. Built: `angle-brackets`, an error with the round form; `gen` refuses `+` and `-` of texts. Open: `Set(T)` and maps as values in every target, `axiom:image`.
60. `60-notation.axiom`: the notation, words for the signs (2026-12-10): the tokenizer turns a word into its sign, `notation = en` in `axiom.axiom` turns on English words, `signs { }` adds own ones, a word in a name position stays a name. Built: the tokenizer, the settings, check, verify, gen, render, the web editor and VS Code. Built the same day: a notation for each person, shown in it and stored in the folder's (`axiom view --notation`, the editor's setting Notation, VS Code's Open in My Notation).
61. `61-operators.axiom`: operators by kind of value, in a file of the language (2026-12-10): lib/operators.axiom is `axiom:operators`, the table of what each sign means on a set, a number, a list or any value, and the notations; a sign that works on numbers works on each member of a set of numbers (`0..10 + 10`). Built: the table, the core reading it, the checker on each member. Open: `gen` of such sets, `A + B` of two sets.
62. `62-events.axiom`: a button that does something (2026-12-10): the state is the values of the file, a part says what an event changes in a block named for it (`press { count = count + step }`), a text reads `$count`. Built: the press worked out by the core for the editor's preview, `$value` in texts and `value = count`, `Event` and `press` in axiom:ui, examples/ui/counter.axiom; a page written by `axiom render` that works a press out itself (the destination's text `Script`); Input, Switch, Checkbox and Tab change the value their field names (`checked = dark`, `text = name`, `Tabs { selected = view }`), examples/ui/settings.axiom. Open: `not` on a Flag in a block, other controls, `for` and `match`, state of one part.
63. `63-ways.axiom`: the picture draws the part at the caret, and its tabs are the ways that draw it, each a rendering function (2026-12-10): the destinations and functions that draw its type, then the editor's own views as functions of `axiom:views` by what they take; Nested, Indented and Stream are the setting Blocks beside the notation. Built: `ways`, the tabs, the setting; the arrangement (Beside, Below, …) is the setting Arrangement, both rows as icons. Open: the editor's views written in Axiom, a part inside another.
64. `64-components.axiom`: a component is a function onto smaller parts (2026-12-10): a part the destination has no text for is written through the function on its type, by `axiom render` and the preview, with the part as a value (`r.name`, `r.children`, `r.press`, the values of the file as they stand). Built: that; a page that chooses between a part worked out once for each member of a value; `Box`, and `Radio` and `RadioGroup` written in Axiom from Row, Column, Label and Box, examples/ui/plans.axiom. Also built: a list in what is worked out (`[a, b]`, `for`, `count`, a part by its place) and `for` and `if` inside a part a body builds, examples/ui/steps.axiom. Open: `match` there and `for` over a set, the text of a destination as a function, roles and keys of a built part.
65. `65-lean.axiom`: what is said about Axiom is proved, and Lean 4 checks the proof (2026-12-10). Built: `proofs/`, a Lean project of its own without packages, where nothing is assumed (no `sorry`, no `axiom` of Lean) and four rules of the sketches are proved for a model: a list is a map from `0..n-1`, a value reached inside a bound is the value under every larger bound, exactly one part of a group is chosen, a page that runs no function shows what the function gives. Open: the kernel as a model, an Axiom file written out as Lean, the model and the core run on the same examples.
66. `66-mappings.axiom`: a type is mapped onto another language by a function (2026-12-10). Built: `Element`, HTML as a structure with one text in Html; a text in a body joined from its names; one function on a type for each language, of which a destination takes the one whose result it has a text for; `Kbd` written by `kbd: Kbd -> Element`. Open: an attribute Element does not declare, SwiftUI, the sheet and the script as structures. The components of the library moved to functions in sketch 70.
67. `67-panels.axiom`: the room of the editor is panels with tabs, as in VS Code (2026-12-10): a tree of splits in rows and columns, a group of tabs at each end, a tab a file as text or a view of a part that follows the caret until it is pinned, a tab dropped on an edge splits, the room kept for each folder; the picture becomes a view tab. First of three. Built 2026-12-11: groups, splits, drag and drop, the commands and the room kept for each folder, the picture as one tab; open: the focus as a property of the tab (point 6), views and pinning, keys between groups.
68. `68-drawn-at-the-set.axiom`: what draws a set is offered where a value of it stands, without `@show` (2026-12-10): drawn in the hover, opened under the line by a sign with the hover's controls, or as a view tab; `@show` keeps it open. Built 2026-12-11 (AGENTS.md names the sign): the sign that opens the drawing under the line with the hover's controls; open: the view tab, a sign for a solid, `@show`.
69. `69-editor-in-axiom.axiom`: the editor carries its own Axiom (style, shell, parts, the description, the views), a person changes a copy of it, Apply renders it with the core the page has and loads it, Reset goes back (2026-12-10). What the page does stays TypeScript until it is written in Axiom. Not built.
70. `70-library.axiom`: every component of axiom:ui is a function onto an element (2026-12-10). Built: Html writes three texts, `Element`, `Void` (an element without content) and `Field`, and has no text for a component and no words for a set; a word of a set is a class of the sheet (`ax-gap-md`), so a function only hands it on and a page needs no variant for it; a field HTML sets by being there stands under `if`; an icon is a value, an event a part does not write an empty one, a field left open is said and the rest written; a type of a library is drawn by the destination its library maps it onto, so the way is still Html and the pages are the same picture. Open: SwiftUI, the sheet and the script as structures.
71. `71-files-by-ending.axiom`: a file is a value of the language its ending names, and a file can be imported as one (2026-12-11). Built: a file in SVG is drawn as a picture through an `<img>`, so nothing in it runs; Markdown was drawn already. Open: how the import is written (the owner's approval), the endings in the library, pictures that are not text.
73. `73-unnamed.axiom`: a part without a name (2026-12-11). Built: inside a structure a set the file knows at its top, alone on a line or before a block, is a part of it without a name (`Divider`, `Button { icon = plus }`), where it used to declare a set that nothing drew; it is told from the others by the word of its set and a number (`Page.Row 1.Button 2`) and says no name. Open: a set of the same folder the file does not name at its top, a value alone on a line (`plus`).
74. `74-page.axiom`: the page is a structure (2026-12-11). Built: Html holds the line a page begins with, `$Document`, an element, a field, an event and the escape, and nothing else; `document: Document -> Element` writes `html`, `head` and `body`; the look of the components is a sheet of axiom:css (lib/ui-sheet.axiom) and the script a `Program` that the destination JavaScript writes (lib/ui-script.axiom); a word with a capital letter in a frame is a part around the structure; a part the destination has no way for is written by the destination in the file of its type; a part a file declares, named alone in a body, is handed on as it is. The pages hold the same title, rules, parts and script. Found on the way: `axiom check` asks where a reference stands before it works out a set: a file that draws with axiom:ui is checked in 0.04 s where it took 0.19 s. Open: JavaScript as a structure, the names `Script` and `value` in the core, `$Document` as a word in a text, the frame of SwiftUI (75).
75. `75-swiftui.axiom`: SwiftUI is a structure (2026-12-11). Built: in lib/swiftui.axiom a view of SwiftUI is a set (`VStack`, `TextView`, `Toggle`) and so is what is said about one after it (`Padding`, `Font`, `Background`); a `View` holds a view and what is said about it, each on a line; every component of axiom:ui but seven is a function onto them (`chip: Chip -> View`), and the destination has one short text for each set. In the core: a function that draws a type is looked for in the file of the destination too; the text `Between` stands between two fields of `$fields`; a member is written with the words of the sets its field is written from (`Length = Space | 0..999`); a set alone in a body is one part of it (`Bold`); an event a function hands on does what its part says; a field named as the value it holds follows that value (`said = said`); what an app cannot follow is said. The Swift written for every file of the repository is the same but for the ends of lines. Open: the frame of SwiftUI with its 720 lines of Swift, two sets for one view where an argument is left out, the words of a destination as a function, compiling the Swift.
76. `76-models.axiom`: a hierarchy of models (2026-12-11). A design, nothing built, no new word: a model is a block of sets, maps and laws; a value has the parts its set is written from, so an atom is a value without parts in its model; a law is a map into `{true}`, with no word for it; `encode` and `decode` stand between two models; a model stands on another when its values come back (`decode(encode(n)) == n`) and its maps are carried (`decode(Memory.add(x, y)) == Program.add(decode(x), decode(y))`), and the hierarchy is read from that, not from the order of the blocks; a state has parts and a change is one map from state to state, seen whole; what is one step depends on the model as what is an atom does; a write that does not read what it replaces is applied only when that part is unchanged. Proved of a model in Lean (proofs/Axiom/Models.lean): standing on goes on, a carried map is carried all the way down, a run of carried steps is carried. Open: a `decode` that reads only some forms, the checker derives nothing yet.
77. `77-no-words.axiom`: no words, and the language in the hierarchy it describes (2026-12-11). A design, nothing built: what a file means stands on its text, and the grammar is the pair of maps between the two; a sign is an atom of the text, characters, bytes and bits below it; a character stands on bytes and on a glyph, so the hierarchy is no line; down to a bit every step is exact, below it a law holds within a tolerance and is observed; a word is a name a file declares (a set before a name, a map of a library, or nothing), and the core keeps signs. A programming language is a model with a text of its own, and a compiler a map onto the model below; finitely many atoms and a way to put them together write everything that can be written down, not what has no end to its writing; the rules are in the maps, not in the atoms (bytes with `add` are numbers, with `xor` a vector space); the words of the idea with what mathematics calls each. Tried: a structure rendered through short texts comes out as Axiom text; reading from the same texts is not built. Open: reading, `import`, a body without words.
78. `78-one-graph.axiom`: one graph, and a place in it for everything (2026-12-11). A design, nothing built: all models and the maps between them are one graph with three lines (in, to, on), none a word; a file is a piece of it and an import a line out of it; a place is what a thing is in and what it stands on, so projects, machines and people are points like numbers; a line is written, observed or both; a drawing is a view (a point, the lines followed, a depth). Today `src/graph.ts` reads `in` and part of `to` inside one workspace.
79. `79-where-one-is.axiom`: knowing which model one is in, and when to leave it (2026-12-11). Built: the skill `skills/problem-model`: a way of working (frame, locate, act, check, diagnose, adapt, map, validate) with the model said as atoms, maps, laws and below, signals as checks that start a look at their cause, the moves stay, up, down, across and new with what each keeps and loses, and an answer like a program that ends in code, a formula or a diagram (revised 2026-12-11). `axiom setup` installs it next to the skill `axiom` and get.sh keeps both current. A first run with ChatGPT (stairs without two 2-steps in a row) brought a wrong hypothesis inside the model as its own diagnosis, MINIMIZE_STATE and the rule that a result is not finished without its artifact (point 11). Before the model comes a survey of the sources (2026-12-11): the block SOURCES in step 01 sorts what the goal needs into what is there, what can be got and how, and what cannot be got (point 12). Measured (point 13, `research/problem-model`, seven models): on questions answered by thinking the skill makes no model better and the mean slightly worse; on projects with a stale note it makes the two weakest agents look at the files and believe them (Haiku 4.5 65 % to 95 %, GPT-6.2 Sol 60 % to 100 %), the checks alone do the same and a sentence asking for care does nothing. Since point 14 the skill stands on Axiom: its decisions are sets of cases and maps in `skills/problem-model/model.axiom`, which `SKILL.md` carries in place; what cannot be got is eight cases, a limit is tried or read before it is said, and a rule has an origin and an age. Point 15: the roadmap is a map from the givens of the immediate context to the requirements that have to be handed in, the goal is its image, and the answer says the state of every requirement. Not measured: the survey of sources, the Axiom form, and the skill over long work.
80. [Inline text previews](80-inline-preview.axiom) shows how adjacent literals
    and references read in the editor. Open the [rendered SVG](../inline-preview.svg)
    in a browser and hover over a label or press Tab to inspect its value.
    The [mockup](../inline-preview.axiom) uses fixed examples. Try the [working example](../../examples/ui/inline-labels.axiom).

    ![Three Label expressions with inline results and the conversion of 42 to text](../inline-preview.svg)

39. `targets/`: Arm64, Web and Shell, each described in the language itself.

## Ideas

- Four building blocks on every level: sets, contracts, bodies, blocks.
- A body is always `name = { cases }`. A lower level is `name on Target = { cases }`.
- A target is a library: its words are contracts with a meaning (`means`) and
  the text they are written as (`text`, `html`, `css`).
- `at` says where a value lives on a machine.
- `example` lines hold on every level. They are the cheap bridge between levels.
- UI uses the same `match` and `for` as everything else. Look is fields with
  closed sets, so a wrong value is an error.
- Examples and properties come before the body. A function is `open`,
  `specified`, `failing`, `tested` or `proven`; nothing is built from a failing
  one. An example can be wrong against the contract, against another example
  or against the body.
- The outside is reached only through an `adapter`. It puts every raw answer
  into one class (`otherwise` and `timeout` are mandatory); callers route each
  class. Which class comes is unknown, but the set is finite, so the handling
  can be proven. The adapter itself is only `observed`.
- No `!` on a contract means it touches nothing outside.
- `type Name { fields }` declares a type of block. `config`, `part`, `step` and
  `issue` are then ordinary types, and "all steps" has a name. (The word was
  `kind` until 2026-12-06.)
- A roadmap is the target plus stages. Each stage is a full state, written as
  the difference to the stage before. Steps (issues) are the computed
  difference between two stages; the last stage must equal the target.

## Rough edges

1. A bare name can be a state or a new binding. `n in Count =>` avoids the
   doubt but is wordy.
2. Braces mean three things: a set `{a, b}`, a record type `{x: Integer}` and
   a record value `{x = 0}`.
3. Target words are called without brackets (`add x0, x0, 1`), functions with
   them (`increment(41)`).
4. `label` and jumps exist only inside a machine target. The kernel has none.
5. How a list becomes an address and a length (`values.first at x0`) is hand
   written. Nothing derives it.
6. `means` needs something that can run the kernel. `text` is plain string
   filling.
7. A view changes its state in an event, and `probe` takes time. The kernel has
   no notion of waiting.
8. `Machine` is a set of names here, but `machine.name` treats a member as a
   block with fields.
9. "No `!` means pure" differs from the current rule that every function
   states its effects.
10. Ranges such as `{x0 .. x30}` are new.
11. Derived steps are one per added, removed or changed block. How fine they
    are depends on how fine the model is; size and wording are not derived.
12. "Done when observed" needs a check against reality for every kind of
    block. Only the fallback Doctor has that idea so far.
13. Units (`96 mm`) and arithmetic in rules are new.
14. Inside a type block, `Deployment dev { ... }` and `width: Length = 96 mm`
    sit side by side: children and fields look alike.
15. A property over an endless set can only be sampled. That is `tested`, not
    `proven`, and the two must never look the same.
16. A body that never ends would hang the check. Running examples needs a limit.
17. `given` stands in for the outside world. How much of an effect it may
    replace is not settled.
18. How a raw answer is matched (`{exit = 1, err has "..."}`) is made up and
    differs per target.
19. A proof behind an adapter is only as good as its classification. A wrong
    class is found by observing, not by checking.
20. Retrying and waiting (`retry(path)`) hide time and repetition the kernel
    cannot express yet.
21. Quoted names ("qa-pc") allow hyphens, but a string is then either a name
    or plain text. After a keyword it is a name; after `=` it is unclear.
    Today's linter accepts quoted names silently and checks nothing about them.
22. `step` means a workflow step; the roadmap's derived unit is called
    `change` to keep the two apart.
23. The operator runs the hosts, so data stored there is within technical
    reach unless it is encrypted per user. "Never reaches another user's
    vault" is a rule the language can state but only the storage can keep.
24. `reach environment -> same environment` and `own user` are words for
    "relative to where this line sits". How such relative names work is open.
25. A user's own machine joining the platform's tailnet without giving the
    operator a way in depends on what the network product allows.
26. The first tree had `owner "dotnaos"` on top. With several people the top
    is the platform, and DotNaos is where the suite's code lives.
27. Each tailnet still depends on its network vendor's coordination service.
    "No centre" holds between installations, not below them.
28. A gateway is shared device plus proxy: a shared Tailscale device answers
    only, is seen by one person on the other side and passes no subnet. So the
    gateway has to serve the offered services itself.
29. Whose word counts for an identity from another installation (who vouches
    for "kira") is open. Each side has its own sign-in.
30. Only cards (the fields a share lists) are copied to the other side. They
    cannot be called back, so they carry an end date.
31. "Holds no key" is a claim about a machine. Code can be checked for never
    sending a key; that the server has none can only be observed.
32. Which network product carries a link is open. Hosted
    Tailscale has device sharing and Tailnet Lock, but its coordination
    service is not his server. Headscale runs on his server, but is one
    tailnet per instance and does not share across instances.
33. `when central down` is new: a rule about what must still work when a part
    is missing.
34. "Safe by design" holds for code that follows the design. That the code
    follows it is the refinement check, which does not exist yet.
35. `Shared` as a type that only a share block can produce is new, and so is
    a generic type such as `Card(Agent)`.
36. The design says nothing about what the other side does with a card once
    it has it.
37. A role has to be small enough that several products can fill it, and
    still say enough to be useful. Where products differ (sharing a device),
    the provider says `unsupported` and the checker reports who needs it.
38. Names of things that exist only once (a machine "qa-pc", a domain) are not
    products and stay. Where the line runs for "hardware-key" or "passkey" is
    a matter of taste.
39. Imports across repositories (`import suite "lab-suite" at "1.4"`, a lock
    file) do not exist. Today an import is a relative path inside one folder.
40. Each app keeping its own model means the suite store only lists apps. A
    view over all apps then needs every repository checked out or an index.
41. A view that writes files back has to keep comments and order, or people
    stop editing by hand.
42. "now + deltas = target" needs states that can be added and compared.
    For blocks and fields that is clear; for behaviour it is not.
43. "Read now from the system" needs a way to observe every kind of part.
44. The merge service becomes the most trusted part: it alone moves the main
    line and holds the key to the mirror.
45. Without a change-request page there is no place for review and discussion
    until a view of deltas exists.
46. This replaces parts of the adopted release strategy (status check and
    auto-merge on the forge). It is a sketch, not a decision record.
47. A stamp inside a file cannot name the commit that contains it. It names
    the commit the owner looked at and arrives one commit later.
48. The hash leaves out the first line, so the stamp is the one line nobody
    approved.
49. One stamp per file is coarse: one changed line turns the whole file to
    `changed`. A stamp per block would come later.
50. If the signer stays unlocked for a while, a program on the same machine
    can sign. The unlock has to be asked for every single signature.
51. A lost key turns every stamp to `forged` until the files are approved
    again with a new key.
52. Comments and blank lines must live in the tree, or editing in another
    surface loses them.
53. A finding has to be mapped back to the place in the surface the reader
    sees.
54. A compact surface saves tokens only if a model writes it without
    mistakes. An unfamiliar syntax has to be taught in the prompt first.
    Measure with a tokenizer and real edits; do not guess.
55. `bind` couples a declaration to hand-written Rust. Nothing proves the
    Rust does what the contract says; only examples and properties run
    against it.
56. A compiler written in the language needs a first compiler written in
    something else. The hand-written kernel stays trusted unless it is
    checked itself.
57. Generated Rust is fast, but then the generator belongs to what has to be
    trusted. Proof and speed pull in different directions here.
58. Sketch 19 keeps the stamp in the first line of the file; sketch 22 keeps
    a record that only grows. Both cannot be the truth. The record would be
    the truth and the first line a view of it, or the first line goes.
59. The record has to live somewhere that cannot be rewritten: a file in the
    repository is append only just as long as `main` is.
60. A signature names nodes by path. Renaming or moving a node makes it a
    new node with state `none`, although nothing in it changed.
61. Signing `above` signs the frame of each parent, not its content. That
    is easy to misread as "everything up there is approved".
62. A revoke has to be signed too, or anyone could take approvals away.
63. A selection is evaluated when it is signed. A node added under a signed
    subtree later turns the parent to `changed`; whether it should read
    `none` on its own is open.
64. Set operations on selections exist today only for finite sets of
    values (`|`, `&`, `\`). Sets of nodes, `below`, `above` and rules as
    filters are new.
65. What a token is, is fixed by the model, not by us. A code saves
    something only if the model's tokenizer takes it as one token and the
    model writes it without mistakes. Short is not the same as cheap.
66. Models are trained on text that looks like code, not on our codes. The
    protocol has to be taught in every prompt; that costs tokens before it
    saves any. The saving is the change instead of the file, more than the
    codes. Measure both on real edits.
67. Handles are valid for one state of the tree. Two writers at once need
    either a fresh reading or operations that can be replayed on a newer
    tree.
68. Some providers can force the output to follow a grammar. Then every
    stream decodes; without that the decoder must refuse and explain.
69. A person cannot read the stream. Trust comes from the rendered
    difference and the checker, so a wrong but valid edit is only caught
    by reading the difference.
70. Checking early is sound only for rules that more text can never
    repair. Every rule has to say which kind it is; today's `refuted` and
    `open` are that split already, but nobody has proven it for each rule.
71. A cursor makes a line depend on the lines before it. Without a cursor
    every line repeats its path and gets longer than braces.
72. Lines may arrive before the node they belong to. Either that is open
    until the node arrives, or the order is fixed and the freedom is gone.
73. Going back costs with a model: generation stops and starts again with
    everything read once more. It pays when mistakes are found early in
    long outputs, not for short ones.
74. A text with no closing mark never says "I am finished". The end has to
    be said (`finish`), or a half-written tree looks complete.
75. Two streams at different places of the same tree need an answer to
    what happens when one is taken back and the other built on it.
76. A common word such as `uses` is usually one token already, while a
    hex code is often split into several. A codebook therefore has to be
    measured against each model's tokenizer; the gain sits in long names,
    paths, punctuation and indentation, less in the keywords.
77. Reserving words takes them away from names. Capitals only keeps lower
    case free, but then `union` and `UNION` differ, which is easy to get
    wrong when speaking or dictating.
78. Several words for one sign (`UNION`, `OR`) read well and make the
    language larger. Whether `OR` on sets and `OR` on truth values are the
    same word needs a decision.
79. Without brackets a line in words needs fixed precedence, or it reads
    two ways: `a UNION b MINUS c`.
80. Starting a program on every keystroke has to stay under a few
    milliseconds with a large tree. That needs a cache or a process that
    stays alive, and then there is state to keep in step with the files.
81. Path separators: `/` in the shell, `.` in the language. Both have to
    mean the same node, and names with a dash or a slash need quotes that
    the shell also wants to take.
82. Only zsh is described. Other shells need their own small adapter; the
    two commands behind it stay the same.
83. The word `target` now means two things: a machine a body is lowered to
    (`targets/`) and the state a project should reach (sketches 17 and 26).
    One of them needs another word.
84. Pace needs a measure. Counting nodes of the difference treats a renamed
    field and a new compiler stage alike, so a forecast built on it is rough
    until deltas carry a size that is itself read from the history.
85. `now` has to be read from the code, not from a description of it. Until
    the tools are declared in Axiom and checked against their code (sketch
    21), README.axiom is typed and can be wrong about what exists.
86. Priority from the order of the target text means reordering the target
    to change what comes next. A change of priority then shows as a change
    of the target in the history, which may or may not be wanted.
87. Defaults that use the owner (`"assets/{owner.name}/logo.svg"`) need text
    with holes and the word `owner`; neither exists. Without them a default
    can only be a constant, and the path is written per project after all.
88. Nested parts are chosen over merged fields (`chat.logo.file`, not
    `chat.logoFile`). Whether a flat form is ever wanted, for a type with a
    single field, is open.
89. `has`, `contains` and `uses` are three words for "this belongs to that".
    `uses` points at something that exists on its own; the other two own
    their part. Whether `contains` is just `has` with a count is open.
90. `Project where has Logo` invents a query form. It should be the same
    selection language as sketch 22, not a second one.
91. `of "*.blend"` decides the type of a file by its name. A wrong name then
    gives a wrong type without a finding; reading the first bytes of the file
    would be the honest test and makes the checker open every asset.
92. A pointer to a file (`-> "models/chat.blend"`) and a pointer to a value
    (`-> shape.gap`) are one sign for two address forms, quoted path and
    dotted name. Rough edge 81 (`/` and `.` for one node) applies here too.
93. `type` now has three forms: `type Path` (a set nobody lists), `type Small =
    Exit & {0, 1}` (a set from other sets) and `type Logo { fields }` (a set of
    records with defaults). They are one idea, a named set, but the third
    also declares a word that opens blocks (`Logo { ... }`), which the first
    two do not.
94. `[]` can end anything, so a lazy program ends every state and is valid.
    Ended states have to be as visible as findings (a list of all of them,
    and a count that a review sees), or the rule proves nothing.
95. A set that cannot be listed (`Natural`, `Text`) has no case per member.
    Cases then cover subsets, and that they cover everything is a proof, not
    a lookup. `otherwise` (sketch 9) covers the rest without one, which is
    exactly the gap this sketch wants closed.
96. A chain that leads back into itself (a retry, a loop) never reaches an
    end. Whether it stops is a different question from whether every state
    has a place, and this sketch only answers the second.
97. Two-way joints (`<->`) and one-way calls (`->`) are both "what is given
    is within what is taken". A call is a joint used in one direction;
    whether both signs are needed is open.
98. `{...}` already means a set and `[...]` is new. A socket and a plug are
    both sets of what may pass; the bracket only says which side offers and
    which accepts. A word (`gives`, `takes`) may read better than a bracket.
99. A frame with fewer points than the tree has nodes cannot give every node
    a box of its own. `roomy` hides that case. The honest answer is one more
    state: a node folded into its parent, shown as folded and counted.
100. Size in proportion is exact only in fractions. On a grid of points it
    holds up to one border per side, which is what the property says; a
    label needs a smallest size, and that works against proportion.
101. The proofs need induction over a type and arithmetic on naturals. The
    checker has neither. Whether that is a small kernel of our own or a
    solver from outside is a stack decision for the owner; until then a property
    over an endless set is `tested`, and the editor must say so.
102. `->` is now the arrow of a function type, the joint of two steps
    (`lex -> parse`) and the sign of a pointer (`= -> shape.gap`). The
    last two can stand in the same place of a line.
103. Only placing a state provably shrinks the tint. Any other keystroke
    can open ends (a `{`), and an unfinished text is mostly holes: the
    parser has to keep a hole small, or the whole file is tinted while
    someone types.
104. The laws say the picture has the structure of the text. They say
    nothing about whether it is the picture that helps: which shapes are
    drawn at all, which colour means what, where a label goes.
105. `open` needs the sets of sketch 28 to be known to the checker. For a
    set that cannot be listed (rough edge 95) "2 of 4 left" has no number.
106. Sketch 28 has two spellings now (sections 1 to 6, and section 7 with
    `takes`/`gives`, one arrow and `end`). Sketch 29 writes its chain with
    `->` and its one joint with `<->`. One of the two has to go.
107. `target` and `now` are words only in front of a type, so `target: Text`
    stays a field and a type may still be called `target`. Then `target
    Editor` alone reads as an instance of that type, and with a name as a
    target: the same two words mean two things, told apart by a third.
108. The sum rule compares values field by field. A part that reaches a state
    on the way (`views = braces` on the way to `both`) sets something the
    target does not state and is a surplus; saying that it lies on the way
    needs an order on the members of a set.
109. Several parts can be `next` at once. Which one is being worked on is a
    fact about people and branches, not about the states, and has no place
    in the text yet (`active` in sketch 17, `state` in roadmap.axiom).
110. The name of an instance is the text it shows (`Button "Check all"`). Two
    buttons with the same text cannot stand in one block, and changing the
    text renames the node, which a signature or a selection would notice.
111. `$word` in a text of a destination is a placeholder, in a doc text it is
    a reference. One sign, two readers, and only the reference is checked
    before it is used.
112. A destination is an instance of a type without fields, so nothing holds
    it against the words before a render. Whether `Destination` gets the
    words as its fields, or the check reads them from the structures, is open.
113. Sketch 3 and `targets/web.axiom` describe an interface with keywords
    (`view`, `element`, `html`, `on press`); the built form has none. The
    two have to become one, and `target` there is a fourth meaning of the
    word (rough edge 83).
114. The body of a function is a tree, a workflow is a graph. Two cases that
    lead to one step are two copies of it in the text, and the canvas cannot
    draw them as one node without lying about the text. A shared step needs
    a name, which makes it a function; whether a step can be named without
    becoming one is open.
115. A node of the canvas is named by the labels on the way to it. Renaming
    a member renames every node behind it, so a layout, a selection or a
    signature kept by that name is lost; the same question as rough edge 110.
116. What does not fit in a workflow (an input of another type, an effect
    that is not said) is found by the reading that draws the canvas and not
    by `check`. Two readers of one body: `routes.rs` and `structure.rs` read
    it too, each in its own way.
117. A function with a body is a workflow, so `kind: Port -> … = { hdmi =>
    picture }` is one as well, with a trigger and four ends. Whether a table
    of cases and a process are the same thing to a reader is open; no word
    tells them apart.
118. `show(name)`, `show Type = Name` and `@show` are lines the checker
    knows and does not read: since 2026-12-10 they are retired and
    `retired-show`, and the editor shows a value on hover (sketch 56). Another `@word` is nothing to `check` and unverified
    syntax to `verify`, so `@shwo` passes a check without a word. `@draft`,
    `@open` and `@approved` are lines of the same form with a meaning.
    Whether decorators are a set the language knows, each with what may
    follow it, is open.
119. A visualiser is the text of a destination, so "one text per type" means
    one visualiser of a type per destination, and choosing between two ways
    to show a colour is choosing between two destinations. The word
    destination was made for writing a tree out as a file; a place to show
    one value is a second use of it.
120. `$word` in the text of a destination is a placeholder, and a script in
    that text may hold a `$` of its own. A third reader of the sign (rough
    edge 111), and the one that is hardest to see: a script that says
    `$name` gets the name of the value written into it.
121. Without a destination a value is shown by its shape, not by its type:
    a text typed `Text` that holds `#86d9ea` is a colour, a `Colour` that
    holds `red` is not. A type cannot say the shape of its values yet (a
    pattern); once it can, the type decides and the shape is only the
    fallback.
122. An embed changes a variable that holds one value. An instance has a
    value per field, and a frame that shows one has no way to say which
    field it means; the same handle a model would need to edit a node
    (sketch 23).
123. What an agent says is not Axiom: it is JSON over HTTP, held in the
    memory of the editor. The language has `now` for a state that is and a
    target for one to reach (sketch 34); "this is being done, by this one,
    here" is neither, and it changes every minute. Whether it is an instance
    in a file (which a second writer then changes under the person), or
    stays outside the language, is open.
124. A change is told in lines, and the language has no lines: it has a
    tree, and the stream surface puts the same tree in another order. "Line
    12" is a place in the stored text only, mapped to each view; what
    changed is a node, and naming it needs the identity that survives an
    edit (sketch 23, rough edge 122).
125. The person an agent works for is `for` over HTTP and cannot be a field
    of that name in Axiom, where `for` starts a loop of the algorithm
    design. Sketch 38 writes `worksFor`. A word that is free on one side and
    taken on the other, as with `on`, which here names a file.
126. An agent, a person at a page and a file found changed are three kinds
    of "who", and only the first has a name, which is its own word. The
    stamp (sketch 30) says who approved a text and is not checked either.
    One notion of who did something, and how far it is known, would serve
    both.
127. The word `type` goes (2026-12-09). This takes back edge 93: of its three forms the name
    alone, the name with `=` and the name with a block stay, each without
    the word. The parser still reads `type` in front of a name, names it
    (`type-word`) and reads on as if it were not there; `axiom fmt` takes
    it out. With the word, `type Small = 5` was a set; without it `Small =
    5` is a value, which is what the text says. Inside the core and in what
    the editor is told a declared set is still of kind "type", and the
    messages still say type.
