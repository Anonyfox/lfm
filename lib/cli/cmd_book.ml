open Lfm_base
open Output

(* The page's language: its lfm.json, else the nearest lfm-root.json above it, else English. *)
let language dir =
  let from file =
    match Option.map Json.of_string (Fs.read file) with
    | Some (Ok (`Assoc l)) -> (
        match List.assoc_opt "language" l with Some (`String s) -> Some s | _ -> None)
    | _ -> None
  in
  let rec up d =
    match from (Filename.concat d "lfm-root.json") with
    | Some l -> Some l
    | None ->
        let parent = Filename.dirname d in
        if parent = d then None else up parent
  in
  let l =
    match from (Filename.concat dir "lfm.json") with
    | Some l -> l
    | None -> Option.value ~default:"en" (up (Fs.absolute dir))
  in
  if String.length l > 2 then String.sub l 0 2 else l

(* lfm book next [page] --show NAME: what the plan and the ledger hold on one name. *)
let show ~json ~dir name =
  match Lfm_book.Book.show ~dir name with
  | Error e ->
      print_report ~json ~strict:false
        (Report.make "book"
           ~findings:
             [
               Rule.report Lfm_book.Book_rules.canon e
                 ~fix:
                   "Check the spelling against Cast and Canon in concept.md, or add the name there \
                    first.";
             ]
           ~next:"lfm book next, for the whole packet")
  | Ok text ->
      if json then
        print_report ~json ~strict:false
          (Report.make "book" ~headline:"name"
             ~data:[ ("show", `String text) ]
             ~next:"write the chapter, then lfm compile")
      else (
        print_string text;
        0)

(* lfm book next [page] [--chapter N]: the context packet for the next chapter. *)
let run ~json (p : Args.parsed) =
  let page = match p.positionals with d :: _ -> d | [] -> "." in
  let row = Option.bind (Args.value p Spec.chapter) int_of_string_opt in
  let dir = Filename.concat page Lfm_book.Book.folder in
  match Args.value p Spec.show with
  | Some name -> show ~json ~dir name
  | None -> (
      match Lfm_book.Book.packet ~lang:(language page) ~dir ?row () with
      | Error e ->
          print_report ~json ~strict:false
            (Report.make "book"
               ~findings:
                 [
                   Rule.report Lfm_book.Book_rules.concept e
                     ~fix:"Write the concept from the lfm-book skill.";
                 ]
               ~next:"write deliverables/book/concept.md (lfm skills book)")
      | Ok packet ->
          if json then
            print_report ~json ~strict:false
              (Report.make "book" ~headline:"context packet"
                 ~data:[ ("packet", `String packet) ]
                 ~next:"write the chapter, then lfm compile")
          else (
            print_string packet;
            0))
