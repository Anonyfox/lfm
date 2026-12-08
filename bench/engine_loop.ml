(* The rule catalogue over a built folder's pages, sequential and in process: the engine's cost
   without parsing or parallelism, for profiling.

     engine_loop <output folder> [--styled]

   With --styled the pages are styled first (the folder's stylesheets and fonts as their files, at
   https://x.dev/), the style model's own pass is timed too, and the catalogue runs on styled pages:
   what lfm compile spends per page past the template. *)
let () =
  let dir, styled =
    match Array.to_list Sys.argv with
    | [ _; dir ] -> (dir, false)
    | [ _; dir; "--styled" ] -> (dir, true)
    | _ ->
        prerr_endline "usage: engine_loop <output folder> [--styled]";
        exit 2
  in
  let all = Lfm_base.Fs.files_under dir in
  let read f = Option.get (Lfm_base.Fs.read (Filename.concat dir f)) in
  let html = List.filter (fun f -> Filename.check_suffix f ".html") all in
  let base = "https://x.dev/" in
  let files =
    if not styled then []
    else
      List.filter_map
        (fun f ->
          if List.exists (Filename.check_suffix f) [ ".css"; ".woff2"; ".woff"; ".ttf"; ".otf" ]
          then Some { Lfm_native.Style.url = base ^ f; data = read f }
          else None)
        all
  in
  let sources = List.map (fun f -> (f, read f)) html in
  let style () =
    match
      Lfm_native.Style.compute ~files ~props:Lfm_check.Styles.names
        (List.map
           (fun (f, s) -> (f, { Lfm_native.Style.html = s; base = base ^ f; sheets = [] }))
           sources)
    with
    | Ok l -> l
    | Error e -> failwith e
  in
  let time label n f =
    let t = Unix.gettimeofday () in
    for _ = 1 to n do
      f ()
    done;
    Printf.printf "%d pages, %s: %.2f ms per pass\n%!" (List.length sources) label
      ((Unix.gettimeofday () -. t) *. 1000. /. float n)
  in
  let styles = if styled then style () else [] in
  if styled then time "styles, sequential" 5 (fun () -> ignore (style ()));
  let pages =
    List.filter_map
      (fun (f, s) ->
        match
          Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = s; charset = Some "utf-8" }) ]
        with
        | Ok [ ((), Ok d) ] ->
            let styles = match List.assoc_opt f styles with Some (Ok st) -> Some st | _ -> None in
            Some (Lfm_check.Page.v ?styles ~file:f ~bytes:s d.nodes)
        | _ -> None)
      sources
  in
  let run () =
    List.iter (fun p -> ignore (Lfm_check.Engine.run Lfm_check.Catalogue.engine p)) pages
  in
  run ();
  time "catalogue sequential" 20 run
