module H = Lfm_html.Html

let never_shown name attrs =
  H.Attr.mem attrs "hidden"
  || (match H.Attr.get attrs "aria-hidden" with
    | Some v -> Lfm_base.Text.equal_ci v "true"
    | None -> false)
  || List.mem name [ "script"; "style"; "template"; "noscript" ]

let not_text name = List.mem name [ "svg"; "canvas"; "iframe"; "object"; "textarea"; "select" ]

let initial ?(skip = fun _ _ -> false) f nodes =
  let rec go = function
    | [] -> ()
    | H.Text t :: rest ->
        f t;
        go rest
    | H.Origin (_, kids) :: rest ->
        go kids;
        go rest
    | H.Element { name; attrs; children; _ } :: rest ->
        let open_ = H.Attr.mem attrs "open" in
        if
          never_shown name attrs || not_text name
          || (name = "dialog" && not open_)
          || skip name attrs
        then ()
        else if name = "details" && not open_ then
          (* Closed, a details shows its summary only. *)
          match
            List.find_opt
              (function H.Element { name = "summary"; _ } -> true | _ -> false)
              children
          with
          | Some s -> go [ s ]
          | None -> ()
        else go children;
        go rest
    | _ :: rest -> go rest
  in
  go nodes

let has_initial ?skip nodes =
  match
    initial ?skip (fun t -> if not (String.for_all Lfm_base.Text.is_space t) then raise Exit) nodes
  with
  | () -> false
  | exception Exit -> true

let%test "a reader's initial text: hidden, scripts, media and closed parts left out" =
  let el ?(attrs = []) name children = H.el ~attrs:(attrs) (name) (children) in
  let texts nodes =
    let l = ref [] in
    initial (fun t -> l := t :: !l) nodes;
    List.rev !l
  in
  texts
    [
      el "p" [ H.source_text "a" ];
      el ~attrs:[ ("aria-hidden", Some "TRUE") ] "p" [ H.source_text "b" ];
      el "script" [ H.raw "c" ];
      el "details" [ el "summary" [ H.source_text "d" ]; el "p" [ H.source_text "e" ] ];
      el ~attrs:[ ("open", None) ] "details" [ el "p" [ H.source_text "f" ] ];
      el "dialog" [ H.source_text "g" ];
      el "svg" [ H.source_text "h" ];
    ]
  = [ "a"; "d"; "f" ]
  && has_initial [ el "p" [ H.source_text "x" ] ]
  && not (has_initial [ el "p" [ H.source_text "  " ]; el "template" [ H.source_text "y" ] ])
[@@ocamlformat "disable"]
