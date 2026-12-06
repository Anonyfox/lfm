(* The rules the command line reports (section 7). *)
open Lfm_base

let usage = Rule.define "lfm.usage" "The command line cannot be understood."
let not_implemented = Rule.define "lfm.not-implemented" "A command the rewrite does not have yet."
let internal = Rule.define "lfm.internal" "lfm itself failed: a bug, reported instead of a crash."
let unknown_key = Rule.define "config.unknown-key" "lfm config was asked for a key the page lacks."

(* Linking the libraries defines their rules. *)
let () =
  ignore (Lfm_tmpl.Tmpl_rules.syntax, Lfm_site.Site_rules.structure, Lfm_compile.Compile_rules.css)

(* A rule is a value made by Rule.define, so a rule any code reports is in the catalogue by
   construction; what can go wrong is a family that never got linked, or a summary that is not a
   sentence. *)
let%test "the catalogue: every family linked, every rule a one-sentence summary" =
  let all = Rule.catalogue () in
  let ids = List.map (fun r -> Rule_id.to_string (Rule.id r)) all in
  let has prefix = List.exists (String.starts_with ~prefix) ids in
  List.for_all has
    [ "config."; "site."; "template."; "build."; "assets."; "images."; "links."; "public."; "lfm." ]
  && List.for_all
       (fun r ->
         let s = Rule.summary r in
         String.length s > 10 && s.[String.length s - 1] = '.')
       all
