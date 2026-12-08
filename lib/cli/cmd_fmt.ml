open Lfm_base
module T = Lfm_tty.Tty
open Output

let plural = Lfm_agent.Human.plural

(* lfm fmt [target…]: every template and config file under the targets in canonical form. *)
let run ~json (p : Args.parsed) =
  let targets = match p.positionals with [] -> [ "." ] | l -> l in
  let changed = ref [] and unchanged = ref 0 and findings = ref [] in
  List.iter
    (fun t ->
      match Lfm_site.Discover.discover Lfm_compile.Project.fs t with
      | Error ds -> findings := !findings @ ds
      | Ok project ->
          let r = Lfm_compile.Fmt.run project in
          changed := !changed @ r.changed;
          unchanged := !unchanged + r.unchanged;
          findings := !findings @ r.findings)
    targets;
  let changed = List.sort_uniq compare !changed in
  let body caps =
    String.concat ""
      (List.map
         (fun f ->
           "  " ^ T.styled caps T.Dim "formatted" ^ "  "
           ^ Render.printable (Render.relative f)
           ^ "\n")
         changed)
  in
  print_report ~json ~strict:false
    ?body:(if changed = [] then None else Some body)
    (Report.make "fmt" ~findings:!findings
       ~headline:
         (Printf.sprintf "formatted %s · %d already in form"
            (plural (List.length changed) "file")
            !unchanged)
       ~data:
         [
           ("formatted", `List (List.map (fun f -> `String f) changed));
           ("unchanged", `Int !unchanged);
         ]
       ~next:
         (if !findings <> [] then "fix the files above, then run lfm fmt again"
          else "run lfm compile"))
