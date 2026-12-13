# LaTeX in the Workbench

Use a tagged literal to keep a formula in Axiom; the editor shows it while the
pointer rests on its name:

~~~axiom
heat = latex"\frac{\partial u}{\partial t} = \frac{\partial^2 u}{\partial x^2}"
~~~

The quotes hold raw LaTeX, so backslashes do not need to be doubled. A
triple-quoted literal can span lines. The Workbench uses KaTeX for math
expressions and displays the result as native MathML. Unsupported commands or
invalid syntax produce a message where the formula is shown.

The renderer does not run a TeX engine, read files, follow URLs, or turn a
typeset expression into a number. Use Axiom operations for the computation and
LaTeX for its presentation.
