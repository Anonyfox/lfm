(* The rules templates report (section 5). *)
open Lfm_base

let syntax = Rule.define "template.syntax" "A template does not parse: Jinja or HTML syntax."
let structure = Rule.define "template.structure" "Template tags and HTML elements do not nest."
let bindings = Rule.define "template.bindings" "A template reads a value that is not set."
let render = Rule.define "template.render" "An expression cannot be computed with these values."
let value = Rule.define "template.value" "A value cannot go where it is printed."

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
