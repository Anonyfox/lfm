(* Tests' way to run checks: a page from HTML through the real parser, findings as rule and
   message. Fixtures only: a release build strips them. *)

let%fixture found ?url ?robots_header checks s =
  match Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = s; charset = Some "utf-8" }) ] with
  | Ok [ ((), Ok d) ] ->
      Engine.run (Engine.plan checks) (Page.v ?url ?robots_header ~file:"p.html" ~bytes:s d.nodes)
      |> List.map (fun (f : Lfm_base.Diagnostic.t) ->
          (Lfm_base.Rule_id.to_string f.rule, f.message))
  | _ -> failwith "parse"

let%fixture says ?url ?robots_header checks s rule part =
  List.exists
    (fun (r, m) -> r = rule && Lfm_base.Text.contains m part)
    (found ?url ?robots_header checks s)

let%fixture quiet ?url checks s rule =
  not (List.exists (fun (r, _) -> r = rule) (found ?url checks s))
