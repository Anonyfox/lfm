(* The rule catalogue over a built folder's pages, sequential and in process: the engine's cost
   without parsing, styles or parallelism. engine_loop <output folder> *)
let () =
  let dir = Sys.argv.(1) in
  let files =
    List.filter (fun f -> Filename.check_suffix f ".html") (Lfm_base.Fs.files_under dir)
  in
  let pages =
    List.filter_map
      (fun f ->
        let s = Option.get (Lfm_base.Fs.read (Filename.concat dir f)) in
        match
          Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = s; charset = Some "utf-8" }) ]
        with
        | Ok [ ((), Ok d) ] -> Some (Lfm_check.Page.v ~file:f ~bytes:s d.nodes)
        | _ -> None)
      files
  in
  let run () =
    List.iter (fun p -> ignore (Lfm_check.Engine.run Lfm_check.Catalogue.engine p)) pages
  in
  run ();
  let n = 20 in
  let t = Unix.gettimeofday () in
  for _ = 1 to n do
    run ()
  done;
  Printf.printf "%d pages, catalogue sequential: %.2f ms per pass\n" (List.length pages)
    ((Unix.gettimeofday () -. t) *. 1000. /. float n)
