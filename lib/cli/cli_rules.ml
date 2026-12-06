(* The rules the command line reports (section 7). *)
open Lfm_base

let usage = Rule.define "lfm.usage" "The command line cannot be understood."
let not_implemented = Rule.define "lfm.not-implemented" "A command the rewrite does not have yet."
let internal = Rule.define "lfm.internal" "lfm itself failed: a bug, reported instead of a crash."
let unknown_key = Rule.define "config.unknown-key" "lfm config was asked for a key the page lacks."

(* Linking the libraries defines their rules. *)
let () =
  ignore (Lfm_tmpl.Tmpl_rules.syntax, Lfm_site.Site_rules.structure, Lfm_compile.Compile_rules.css)

let%test "the catalogue: every linked rule has a one-sentence summary" =
  let all = Rule.catalogue () in
  List.length all >= 30
  && List.for_all
       (fun r ->
         let s = Rule.summary r in
         String.length s > 10 && s.[String.length s - 1] = '.')
       all
