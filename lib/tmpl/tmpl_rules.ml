(* The rules templates report (section 5). *)
open Lfm_base

let syntax = Rule.define "template.syntax" "A template does not parse: Jinja or HTML syntax."
let structure = Rule.define "template.structure" "Template tags and HTML elements do not nest."
let bindings = Rule.define "template.bindings" "A template reads a value that is not set."
let render = Rule.define "template.render" "An expression cannot be computed with these values."
let value = Rule.define "template.value" "A value cannot go where it is printed."
