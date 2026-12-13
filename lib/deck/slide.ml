module M = Lfm_lang.Markdown

type layout = Cover | Content | Section | Two | Picture | Statement

type t = {
  n : int;
  line : int;
  layout : layout;
  title : M.inline list;
  title_level : int;
  sub : M.inline list;
  body : M.block list;
  notes : M.block list;
  quiz : M.block option;
}

let layouts = [ Cover; Content; Section; Two; Picture; Statement ]

let layout_key = function
  | Cover -> "cover"
  | Content -> "content"
  | Section -> "section"
  | Two -> "two"
  | Picture -> "picture"
  | Statement -> "statement"

let layout_name = function
  | Cover -> "Title Slide"
  | Content -> "Title and Content"
  | Section -> "Section Header"
  | Two -> "Two Content"
  | Picture -> "Picture"
  | Statement -> "Statement"

let layout_type = function
  | Cover -> "title"
  | Content -> "obj"
  | Section -> "secHead"
  | Two -> "twoObj"
  | Picture -> "picTx"
  | Statement -> "objOnly"

let is_quiz (b : M.block) =
  match b.kind with
  | List { items = _ :: _ as items; _ } ->
      List.for_all (fun (i : M.item) -> i.check) items
      && List.exists (fun (i : M.item) -> i.checked) items
      && List.exists (fun (i : M.item) -> not i.checked) items
  | _ -> false

let answer (b : M.block) =
  match b.kind with
  | List { items; _ } ->
      String.concat ", "
        (List.filter_map Fun.id
           (List.mapi
              (fun i (it : M.item) ->
                if it.checked then Some (String.make 1 (Char.chr (Char.code 'A' + i))) else None)
              items))
  | _ -> ""

let question s =
  let paras =
    List.filter_map (fun (b : M.block) -> match b.kind with Para r -> Some r | _ -> None) s.body
  in
  match paras with
  | [] -> s.title
  | first :: rest -> List.fold_left (fun acc r -> acc @ [ M.run " " ] @ r) first rest

let%test "a quiz needs a right and a wrong answer; the answer names the right ones by letter" =
  let quiz items =
    {
      M.kind =
        List
          {
            ordered = false;
            items =
              List.map
                (fun c -> { M.level = 0; check = true; checked = c; inlines = [ M.run "x" ] })
                items;
          };
      line = 1;
      center = false;
    }
  in
  is_quiz (quiz [ false; true; false ])
  && answer (quiz [ true; false; true ]) = "A, C"
  && (not (is_quiz (quiz [ true; true ])))
  && not (is_quiz (quiz [ false ]))
