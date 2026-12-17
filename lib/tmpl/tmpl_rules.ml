(* The rules templates report (section 5). *)
open Lfm_base

let syntax =
  Rule.define "template.syntax" "Templates parse as Jinja and HTML."
    ~help:
      "Errors when a template does not parse: an unclosed tag or expression, an unknown statement, \
       or HTML lfm cannot read around the template syntax. The page cannot render. Fix the \
       template at the line given."

let structure =
  Rule.define "template.structure" "Template tags and HTML elements nest."
    ~help:
      "Errors when template blocks and HTML elements overlap: an {% if %} that opens inside one \
       element and closes inside another, or an element that opens in one branch and closes \
       outside it. Every branch must produce well-formed HTML. Close each block where its element \
       closes."

let bindings =
  Rule.define "template.bindings" "Templates read only values that are set."
    ~help:
      "Errors when a template reads a value the page or site does not set, or calls a component \
       with arguments it does not take. Every branch is checked against the real values, not only \
       the one taken. Set the value in lfm.json, fix the name, or guard it with an if."

let render =
  Rule.define "template.render" "Every template expression can be computed."
    ~help:
      "Errors when an expression cannot be computed with the values it gets: arithmetic on text, \
       an index out of range, a filter given the wrong kind of value. The page cannot render. Fix \
       the expression or the value it reads."

let value =
  Rule.define "template.value" "Every printed value fits where it is printed."
    ~help:
      "Errors when a value cannot go where a template prints it: a list, object or other value \
       that is not a string or number printed as text, or a component's HTML printed into a script \
       or an attribute. Print a field of the value, loop over it, or pass values to the script \
       instead."

let empty =
  Rule.define "template.empty" ~severity:Severity.Warning
    "A template prints nothing where it expects content."
    ~help:
      "Warns when a printed value is an empty string, or a for loop has nothing to loop over and \
       no else. The page then shows a gap (an empty heading, a list without items) that no check \
       sees as wrong. Supply the content, guard an optional value with {% if %}, or give the loop \
       an {% else %} for the empty case."

let unused =
  Rule.define "template.unused" ~severity:Severity.Warning "Every component is called somewhere."
    ~help:
      "Warns, when a whole site compiles, for a component in _shared/ that no page or component \
       calls, in any branch. Dead components cost nothing on the page but mislead whoever reads \
       the site next. Call it, or delete its folder."

let () =
  Rule.retire "template.browser-data" ~why:"Data for page.js is a JSON literal in page.js now.";
  Rule.retire "template.inactive"
    ~why:
      "Every branch is checked against the values the pages give, so a branch no page takes is no \
       defect."
