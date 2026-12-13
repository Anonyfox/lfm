(* Runs the chapter checks on a folder of chapters with a plan made from the files themselves, to
   measure what the checks report on real books (rewrite/book.md §5.2): the names book.canon would
   report, every finding by rule, and the time.

     dune exec rewrite/train/book_probe.exe -- LANG fiction|nonfiction FOLDER [KNOWN,NAMES] *)
open Lfm_base

let () =
  let lang = Sys.argv.(1) and kind = Sys.argv.(2) and dir = Sys.argv.(3) in
  let known = if Array.length Sys.argv > 4 then String.split_on_char ',' Sys.argv.(4) else [] in
  let files =
    List.sort compare
      (List.filter (fun f -> Filename.check_suffix f ".md") (Array.to_list (Sys.readdir dir)))
  in
  let texts =
    List.mapi
      (fun i f ->
        let source = Option.value ~default:"" (Fs.read (Filename.concat dir f)) in
        let title =
          match Lfm_book.Chapters.first_heading source with Some (h, _) -> h | None -> f
        in
        let row : Lfm_book.Plan.row =
          {
            n = i + 1;
            title;
            change = "";
            resists = "";
            on_stage = [];
            words = Lfm_book.Chapters.words source;
            file = f;
            status = Lfm_book.Plan.Draft;
            line = 0;
          }
        in
        { Lfm_book.Chapters.row; path = f; source })
      files
  in
  let plan : Lfm_book.Plan.t =
    {
      kind = (if kind = "nonfiction" then Nonfiction else Fiction);
      language = None;
      author = "";
      trim = "5x8in";
      narrator = None;
      matter = [];
      title = "";
      subtitle = "";
      notice = "";
      cast = [];
      canon = [];
      arc = [];
      sample = None;
      chapters = List.map (fun (t : Lfm_book.Chapters.text) -> t.row) texts;
      sections = [];
      words = 0;
    }
  in
  let t0 = Unix.gettimeofday () in
  let r =
    Lfm_par.run @@ fun par -> Lfm_book.Chapters.check ~par ~lang ~plan ~concept:"" ~known texts
  in
  let ms = (Unix.gettimeofday () -. t0) *. 1000. in
  let by = Hashtbl.create 8 in
  List.iter
    (fun (d : Diagnostic.t) ->
      let k = Rule_id.to_string d.rule in
      Hashtbl.replace by k (1 + Option.value (Hashtbl.find_opt by k) ~default:0))
    r.findings;
  Printf.printf "%d chapters in %.0f ms; findings: %s\n" (List.length texts) ms
    (String.concat ", " (Hashtbl.fold (fun k v acc -> Printf.sprintf "%s %d" k v :: acc) by []));
  if Sys.getenv_opt "LIST_META" = Some "1" then
    List.iter
      (fun (d : Diagnostic.t) ->
        if Rule_id.to_string d.rule = "deliver.meta" then print_endline d.message)
      r.findings;
  Printf.printf "unknown names (%d): %s\n" (List.length r.unknown)
    (String.concat ", "
       (List.map
          (fun (w, n) -> Printf.sprintf "%s %d" w n)
          (List.filteri (fun i _ -> i < 40) r.unknown)))
