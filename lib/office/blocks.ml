module M = Lfm_lang.Markdown

type role = Head | Body

let rec walk f (blocks : M.block list) =
  List.iter
    (fun (b : M.block) ->
      f b;
      match b.kind with
      | Box bs -> walk f bs
      | Columns { cols; _ } -> List.iter (walk f) cols
      | _ -> ())
    blocks

let texts ?(alt = true) put (b : M.block) =
  let l = b.line in
  match b.kind with
  | Heading (_, r) | Title r | Subtitle r -> put l Head r
  | Para r -> put l Body r
  | List { items; _ } -> List.iter (fun (i : M.item) -> put l Body i.inlines) items
  | Table t ->
      List.iter (put l Head) t.head;
      List.iter (List.iter (put l Body)) t.rows
  | Form fs | Signature fs ->
      List.iter
        (fun (f : M.field) ->
          put l Body f.label;
          put l Body f.value)
        fs
  | Image { alt = a; _ } -> if alt && String.trim a <> "" then put l Body [ M.run a ]
  | Page_break | Ornament | Box _ | Columns _ -> ()
