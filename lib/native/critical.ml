(* Critical CSS: the rules a page's first screen needs, split from its blocking stylesheet. *)
open Engine

type input = { html : string; base : string; sheets : string list }
type answer = Split of string | Kept of string

let split ?par:_ ~(files : Style.file list) docs =
  if docs = [] then Ok []
  else
    let size =
      List.fold_left (fun n (_, d) -> n + String.length d.html) 0 docs
      + List.fold_left (fun n (f : Style.file) -> n + String.length f.data) 0 files
    in
    let w = Frame.writer ~size () in
    let request =
      Frame.encode w
        (`Assoc
           [
             ("viewports", `List (List.map (fun (a, b) -> `List [ `Int a; `Int b ]) Style.viewports));
             ( "files",
               `List
                 (List.map
                    (fun (f : Style.file) ->
                      `Assoc [ ("url", `String f.url); ("data_blob", Frame.blob w f.data) ])
                    files) );
             ( "docs",
               `List
                 (List.map
                    (fun (_, d) ->
                      `Assoc
                        [
                          ("html_blob", Frame.blob w d.html);
                          ("base", `String d.base);
                          ("sheets", `List (List.map (fun u -> `String u) d.sheets));
                        ])
                    docs) );
           ])
    in
    call "the critical CSS pass" critical_split request (fun v blob ->
        paired "docs" docs (list "docs" v)
        |> List.map (fun ((k, _), x) ->
            ( k,
              match (opt_str "error" x, opt_str "kept" x) with
              | Some e, _ -> Error e
              | None, Some why -> Ok (Kept why)
              | None, None -> Ok (Split (blob x "css_blob")) )))

(* ── Tests: through the real archive ── *)

let%test "critical: the first screen's rules alone, verified; the rest stays out" =
  let css =
    "html{color:#111}body{margin:0}.hero{height:300px;background:#123}.hero \
     h1{font-size:40px}.hero a:hover{color:red}.far{color:green}.far p{margin:2rem}@media \
     (min-width:700px){.hero{height:400px}.far{padding:3rem}}@keyframes \
     in{from{opacity:0}}@keyframes out{to{opacity:0}}.hero h1{animation:in \
     1s}@font-face{font-family:X;src:url(x.woff2)}"
    ^ String.concat "" (List.init 200 (fun k -> Printf.sprintf ".unused-%d{color:#%03x}" k k))
  in
  let html =
    {|<!doctype html><html lang=en><head><link rel=stylesheet href=/s.css></head><body><div class=hero><h1>Offer</h1><a href=/>Go</a></div><div style="height:2000px"></div><div class=far><p>Later</p></div>|}
  in
  match
    split
      ~files:[ { Style.url = "https://x.dev/s.css"; data = css } ]
      [ ((), { html; base = "https://x.dev/"; sheets = [ "https://x.dev/s.css" ] }) ]
  with
  | Ok [ ((), Ok (Split c)) ] ->
      let has s = Lfm_base.Text.contains c s in
      has ".hero{height:300px"
      && has "@media (width>=700px){.hero{height:400px}}"
      && has ".hero a:hover" && has "@keyframes in"
      && (not (has "@keyframes out"))
      && (not (has ".far"))
      && (not (has "unused"))
      && has "@font-face"
  | _ -> false

let%test "critical: a split that would change the first screen keeps the stylesheet blocking" =
  (* The first screen's column is as wide as an element far below it lets it be. *)
  let css =
    "body{margin:0}.row{display:grid;grid-template-columns:1fr \
     auto}.wide{width:300px}.top{background:#123}"
    ^ String.concat "" (List.init 200 (fun k -> Printf.sprintf ".unused-%d{color:#%03x}" k k))
  in
  let html =
    {|<!doctype html><html lang=en><head><link rel=stylesheet href=/s.css></head><body><div class=row><div class=top>Top</div><div><div style="height:1200px"></div><div class=wide>x</div></div></div>|}
  in
  match
    split
      ~files:[ { Style.url = "https://x.dev/s.css"; data = css } ]
      [ ((), { html; base = "https://x.dev/"; sheets = [ "https://x.dev/s.css" ] }) ]
  with
  | Ok [ ((), Ok (Kept why)) ] ->
      Lfm_base.Text.contains why "<div>"
      && Lfm_base.Text.contains why "with only the critical rules"
  | _ -> false
