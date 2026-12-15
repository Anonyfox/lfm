open Lfm_base

let esc = Xml.escape
let decl = {|<?xml version="1.0" encoding="UTF-8" standalone="yes"?>|} ^ "\n"
let ns_main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
let ns_r = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
let ns_rel = "http://schemas.openxmlformats.org/package/2006/relationships"
let ns_a = "http://schemas.openxmlformats.org/drawingml/2006/main"
let ns_c = "http://schemas.openxmlformats.org/drawingml/2006/chart"
let ns_xdr = "http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing"
let rel_type t = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/" ^ t

(* A text as <t>, keeping its outer spaces when it has them. *)
let t_element t =
  let space = t <> "" && (Text.is_space t.[0] || Text.is_space t.[String.length t - 1]) in
  (if space then {|<t xml:space="preserve">|} else "<t>") ^ Xml.excel_text t ^ "</t>"
