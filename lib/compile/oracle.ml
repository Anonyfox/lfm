(* The oracle (6.1): every page's shipped bytes parsed as a browser parses them, in one call, and
   compared with the tree lfm checked. Where they part, the page has markup the browser repairs:
   html.syntax, at the page's template. *)
open Lfm_base
module H = Lfm_html.Html

type page = { file : string; tree : H.node list; bytes : string }

let check ?(par = Lfm_par.sequential) (pages : page list) =
  let engine e =
    [ Rule.report Compile_rules.engine e ~fix:"Report this to lfm with the page that caused it." ]
  in
  (* lfm writes UTF-8: said, so nothing is sniffed. *)
  match
    Prof.stage "  parse" @@ fun () ->
    Lfm_native.Html5.parse ~par
      (List.map (fun p -> (p, { Lfm_native.Html5.bytes = p.bytes; charset = Some "utf-8" })) pages)
  with
  | Error e -> engine e
  | Ok parsed ->
      Prof.stage "  compare" @@ fun () ->
      Lfm_par.map par
        (fun (p, r) ->
          match r with
          | Error e -> engine e
          | Ok (d : Lfm_native.Html5.doc) -> (
              match Lfm_html.Repair.first ~ours:p.tree ~browser:d.nodes with
              | None -> []
              | Some r ->
                  let what, fix = Lfm_html.Repair.message r in
                  [ Rule.at Compile_rules.html_syntax p.file what ~fix ]))
        parsed
      |> List.concat

(* ── Tests: the real parser on what lfm's renderer would ship ── *)

let%fixture repairs html =
  let tree =
    match Lfm_tmpl.Parser.parse ~file:"page.html" html with
    | Error d -> failwith d.message
    | Ok t -> (
        match Lfm_tmpl.Structure.build t with
        | Error d -> failwith d.message
        | Ok nodes -> (
            let env =
              Lfm_tmpl.Render.make_env
                ~globals:[ ("page", Lfm_tmpl.Value.Map []) ]
                ~site:(Lfm_tmpl.Value.Map []) ()
            in
            match Lfm_tmpl.Render.render env ~file:"page.html" nodes with
            | Ok t -> t
            | Error d -> failwith d.message))
  in
  check [ { file = "page.html"; tree; bytes = H.to_string tree } ]
  |> List.map (fun (d : Diagnostic.t) -> d.message)

let%test "a well-formed page, and what HTML lets a page leave out, is no repair" =
  List.for_all
    (fun page -> repairs page = [])
    [
      {|<!doctype html><html lang="en"><head><meta charset="utf-8"><title>T</title><link rel="icon" href="a.svg"></head>
<body><main><h1>T</h1><p>a <b>b</b> c</p><ul><li>x</li></ul><table><tr><td>1</td></tr></table>
<svg viewbox="0 0 1 1"><foreignobject><p>x</p></foreignobject></svg><template><li>t</li></template>
<noscript><img src="a.png" alt=""></noscript><!-- c --></main></body></html>|};
      "<title>No wrappers</title><p>Text</p>";
      "<table><colgroup><col></colgroup><thead><tr><th>h</th></tr></thead></table>";
    ]

let%test "each repair a browser makes is found, and named" =
  let says page part =
    match repairs page with [ m ] -> Lfm_base.Text.contains m part | _ -> false
  in
  says "<body><p>a<div>b</div></p></body>" "ends the paragraph where the <div> starts"
  && says "<body><table>loose text<tr><td>1</td></tr></table></body>" "Text directly inside <table>"
  && says "<body><table><div>x</div></table></body>" "<div> directly inside <table>"
  && says "<head><title>T</title><div>x</div></head><body></body>" "<div> cannot be in <head>"
  && says "<body><a href=\"/a\">x<a href=\"/b\">y</a></a></body>"
       "A link cannot contain another link"
  && says "<body><form><form></form></form></body>" "A form cannot contain another form"
  && says "<body><ul><li>a<li>b</li></li></ul></body>" "(at body > ul > li)"
