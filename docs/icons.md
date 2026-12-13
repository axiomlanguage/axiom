# SVG icons

Name the shapes that fill the icon, then combine them the same way as sets.
See [the compass example](../examples/icon.axiom).

~~~axiom
Icon plus {
    shape = vertical | horizontal
    Rect2 vertical { x = 10, y = 3, width = 4, height = 18 }
    Rect2 horizontal { x = 3, y = 10, width = 18, height = 4 }
}
~~~

Resting the pointer on `plus` in the editor shows the icon, and its SVG can be
downloaded there. The CLI reads the file
and its imports and produces one standalone SVG:

~~~sh
axiom svg examples/icon.axiom compass > compass.svg
~~~

- Union **|** combines the filled regions. Intersection **&** keeps their overlap.
  Difference **\** cuts the right region out of the left. **&** and **\** bind
  before **|**; parentheses override grouping.
- **Icon** defaults to a 24 × 24 view box with origin at the top left. Customize
  width, height and fill. Fill is currentColor or an RGB hex color.
- **Rect2** has x, y, width, height and optional corner radius. **Circle2**
  has centre x and y and a radius. **Path2** takes an SVG path literal with
  commands M/L/H/V/C/S/Q/T/Z, uppercase or lowercase. Dimensions and positions
  are finite numeric literals.
- Output uses SVG masks for the set operations and retains curves. It is not
  flattened into a single path; the first slice does not import SVG files,
  compile arc commands or support multiple fill colors.
- Use each output as a standalone image or SVG file. Inline copies in one
  document need unique IDs. Browser previews read the current file; export via
  CLI when the shapes come from another file.

## Native export

The self-hosted compiler exports one named icon. Both commands below
produce the same compass. Choose a project root explicitly to allow the
reader to follow relative imports. The path after the root names the entry.
The optional final argument is the full dotted name within that file.

~~~sh
target/native/axiomc svg examples/icon.axiom compass > target/compass.svg
target/native/axiomc svg --project . examples/icon.axiom compass > target/project.svg
cmp target/compass.svg target/project.svg
~~~

Use `svg -` to read one source from standard input. Check the exit status
before using the result. Errors also go to standard output. The exporter
resolves aliases and shape declarations, validates the whole selected
drawing, then writes definitions and backward references. It accepts
literal path commands, decimal coordinates and allowlisted colors.
It never copies user-supplied markup into the output.

A drawing has at most 256 nodes, depth 32 and 2,048 nodes when references
are expanded. Each expression has at most 768 tokens. A depth limit of
24 covers grouping and name resolution. Paths hold at most 8,192 decoded
ASCII bytes. Geometry is limited to magnitude 1,000,000, at most 64
significant digits and a leading decimal exponent of at least −323 for
nonzero values. Dimensions preserve the significant decimal digits and
normalize either spelling of zero to `0`. The original CLI rounds through
binary floating point, so some long numbers and signed zeros print
differently. The native command checks the selected drawing and supported
entry values. It does not run the full editor analysis.

## Icons in UI components

`Button`, `Chip` and `Alert` take a `UiIcon`. Use a geometric icon from
`axiom:ui`, a drawing from `axiom:icons`, or an explicitly tagged SVG
fragment. Omitting the field uses `none`.

~~~axiom
import { Row, Button, plus } from "axiom:ui"
import { Icons } from "axiom:icons"

Row Tools {
    Button Add { icon = Icons.plus }
    Button Geometric { icon = plus }
    Button Plain
}
~~~

The HTML destination displays a fragment as a 24 × 24 stroke drawing in
the surrounding text colour. Its SVG image is isolated from the page.
Geometric icons retain their view box, fills and boolean masks. SwiftUI
embeds each drawing in the generated source and displays it as a template
image in the label. No asset catalogue or network access is required.
