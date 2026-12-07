(* Generated Markdown, read as the blocks a page shows. *)

let strip_marks line =
  let s = String.trim line in
  let drop_prefix s =
    let n = String.length s in
    let rec hashes i = if i < n && s.[i] = '#' then hashes (i + 1) else i in
    let h = hashes 0 in
    if h > 0 && h <= 6 && h < n && s.[h] = ' ' then String.sub s (h + 1) (n - h - 1)
    else if n >= 2 && (s.[0] = '-' || s.[0] = '*' || s.[0] = '+') && s.[1] = ' ' then
      String.sub s 2 (n - 2)
    else if n >= 2 && s.[0] = '>' then String.trim (String.sub s 1 (n - 1))
    else
      let rec digits i = if i < n && s.[i] >= '0' && s.[i] <= '9' then digits (i + 1) else i in
      let d = digits 0 in
      if d > 0 && d + 1 < n && (s.[d] = '.' || s.[d] = ')') && s.[d + 1] = ' ' then
        String.sub s (d + 2) (n - d - 2)
      else s
  in
  drop_prefix s

let list_item line =
  let s = String.trim line in
  let n = String.length s in
  (n >= 2 && (s.[0] = '-' || s.[0] = '*' || s.[0] = '+') && s.[1] = ' ')
  ||
  let rec digits i = if i < n && s.[i] >= '0' && s.[i] <= '9' then digits (i + 1) else i in
  let d = digits 0 in
  d > 0 && d + 1 < n && (s.[d] = '.' || s.[d] = ')') && s.[d + 1] = ' '

(* Emphasis and code marks go; the words stay. *)
let unmark s =
  let b = Buffer.create (String.length s) in
  String.iter (fun c -> if c <> '*' && c <> '`' then Buffer.add_char b c) s;
  Buffer.contents b

let rule s =
  String.for_all
    (fun c -> c = '-' || c = '*' || c = '_' || c = '=' || c = ' ' || c = '|' || c = ':')
    s

let paragraphs markdown =
  let lines = String.split_on_char '\n' markdown in
  let blocks = ref [] and cur = ref [] in
  let flush () =
    if !cur <> [] then blocks := List.rev !cur :: !blocks;
    cur := []
  in
  List.iter (fun l -> if String.trim l = "" then flush () else cur := l :: !cur) lines;
  flush ();
  List.rev !blocks
  |> List.concat_map (fun block ->
      (* A list's items are blocks of their own, as a page's <li> are. *)
      let groups =
        if List.for_all list_item block then List.map (fun l -> [ l ]) block else [ block ]
      in
      List.filter_map
        (fun g ->
          let text = unmark (String.concat " " (List.map strip_marks g)) |> String.trim in
          if text = "" || rule text then None else Some text)
        groups)

let%test "markdown becomes the paragraphs a page would show" =
  paragraphs "# Title\n\nSome **bold** text\nwrapped.\n\n- item one\n- item two\n\n---\n\n1. First"
  = [ "Title"; "Some bold text wrapped."; "item one"; "item two"; "First" ]
