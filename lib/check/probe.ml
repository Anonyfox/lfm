(* Tests' way to run checks: a page from HTML through the real parser, findings as rule and
   message. Fixtures only: a release build strips them. *)

(* The page through the real parser and the real style engine, as a compile checks it. *)
(* A page as lfm check fetched it, at [asked]. *)
let%fixture served ?(status = 200) ?(cookies = []) ?(asked = "https://x.dev/p/") ?(final = asked)
    headers =
  { Page.asked; final; answer = { status; headers; cookies } }

let%fixture page ?url ?fetched ?answer ?(styled = false) ?(files = []) s =
  match Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = s; charset = Some "utf-8" }) ] with
  | Ok [ ((), Ok d) ] ->
      let styles =
        if not styled then None
        else
          match
            let base = Option.value url ~default:"https://x.dev/p/" in
            Lfm_native.Style.compute ~files
              ~paths:(base :: List.map (fun (f : Lfm_native.Style.file) -> f.url) files)
              ~props:Styles.names
              [
                ( (),
                  {
                    Lfm_native.Style.html = s;
                    base = Option.value url ~default:"https://x.dev/p/";
                    sheets = [];
                  } );
              ]
          with
          | Ok [ ((), Ok st) ] -> Some st
          | _ -> failwith "styles"
      in
      Page.v ?url ?fetched ?answer ?styles ~file:"p.html" ~bytes:s d.nodes
  | _ -> failwith "parse"

let%fixture found ?url ?fetched ?answer ?styled ?files checks s =
  Engine.run (Engine.plan checks) (page ?url ?fetched ?answer ?styled ?files s)
  |> List.map (fun (f : Lfm_base.Diagnostic.t) -> (Lfm_base.Rule_id.to_string f.rule, f.message))

let%fixture says ?url ?fetched ?answer ?styled checks s rule part =
  List.exists
    (fun (r, m) -> r = rule && Lfm_base.Text.contains m part)
    (found ?url ?fetched ?answer ?styled checks s)

(* Quiet means the rule ran and found nothing: a check that failed is never quiet. *)
let%fixture quiet ?url ?styled checks s rule =
  not (List.exists (fun (r, _) -> r = rule || r = "lfm.internal") (found ?url ?styled checks s))
