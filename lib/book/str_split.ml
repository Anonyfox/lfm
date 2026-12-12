(* Paragraphs: text between blank lines. *)
let paragraphs s =
  let lines = String.split_on_char '\n' s in
  let flush acc cur = if cur = [] then acc else String.concat "\n" (List.rev cur) :: acc in
  let acc, cur =
    List.fold_left
      (fun (acc, cur) l -> if String.trim l = "" then (flush acc cur, []) else (acc, l :: cur))
      ([], []) lines
  in
  List.rev (flush acc cur)
