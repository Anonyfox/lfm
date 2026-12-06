type kind = Print | Stmt

type token =
  | Text of string * Ast.loc
  | Tag of { kind : kind; body : string; loc : Ast.loc; body_loc : Ast.loc }

(* Line and column (in characters) of byte offsets. Tokens are located in increasing order, so a
   cursor walks forward from the last answer: the whole source is scanned once, however long its
   lines. An offset behind the cursor starts again from the beginning. *)
let locator s =
  let off = ref 0 and line = ref 1 and col = ref 1 in
  fun target : Ast.loc ->
    if target < !off then (
      off := 0;
      line := 1;
      col := 1);
    while !off < target do
      (match s.[!off] with
      | '\n' ->
          incr line;
          col := 1
      | c -> if Char.code c land 0xC0 <> 0x80 then incr col);
      incr off
    done;
    { line = !line; column = !col }

let is_ws = function ' ' | '\t' | '\n' | '\r' -> true | _ -> false

let rtrim s =
  let n = ref (String.length s) in
  while !n > 0 && is_ws s.[!n - 1] do
    decr n
  done;
  String.sub s 0 !n

let ltrim s =
  let i = ref 0 in
  while !i < String.length s && is_ws s.[!i] do
    incr i
  done;
  String.sub s !i (String.length s - !i)

let tokens src =
  let loc = locator src in
  let n = String.length src in
  let out = ref [] in
  let trim_next = ref false in
  let push_text s off =
    let s = if !trim_next then ltrim s else s in
    trim_next := false;
    if s <> "" then out := Text (s, loc off) :: !out
  in
  let trim_prev () =
    match !out with
    | Text (s, l) :: rest ->
        let s = rtrim s in
        out := if s = "" then rest else Text (s, l) :: rest
    | _ -> ()
  in
  let rec go i =
    (* The next tag opener. *)
    let rec next j =
      if j + 1 >= n then None
      else if src.[j] = '{' && (src.[j + 1] = '{' || src.[j + 1] = '%' || src.[j + 1] = '#') then
        Some j
      else next (j + 1)
    in
    match next i with
    | None -> push_text (String.sub src i (n - i)) i
    | Some j -> (
        push_text (String.sub src i (j - i)) i;
        let opener = src.[j + 1] in
        let close = match opener with '{' -> "}}" | '%' -> "%}" | _ -> "#}" in
        let inner = j + 2 in
        let trim_before = inner < n && src.[inner] = '-' in
        let inner = if trim_before then inner + 1 else inner in
        match Lfm_base.Text.find ~from:inner src close with
        | None ->
            raise
              (Ast.Problem
                 ( loc j,
                   Printf.sprintf "The tag opened here is never closed with %s." close,
                   "Close it with " ^ close ^ "." ))
        | Some k ->
            let trim_after = k > inner && src.[k - 1] = '-' in
            let body_end = if trim_after then k - 1 else k in
            let body = String.sub src inner (body_end - inner) in
            if trim_before then trim_prev ();
            let after = k + 2 in
            if opener = '#' then (
              trim_next := trim_after;
              go after)
            else if opener = '%' && String.trim body = "raw" then (
              (* Everything up to {% endraw %} is text. *)
              let rec find_end p =
                match Lfm_base.Text.find ~from:p src "{%" with
                | None ->
                    raise (Ast.Problem (loc j, "{% raw %} is never closed.", "Add {% endraw %}."))
                | Some q -> (
                    match Lfm_base.Text.find ~from:q src "%}" with
                    | Some r ->
                        let b = String.sub src (q + 2) (r - q - 2) in
                        let b' =
                          String.trim
                            (if String.length b > 0 && b.[0] = '-' then
                               String.sub b 1 (String.length b - 1)
                             else b)
                        in
                        let b' =
                          if String.length b' > 0 && b'.[String.length b' - 1] = '-' then
                            String.trim (String.sub b' 0 (String.length b' - 1))
                          else b'
                        in
                        if b' = "endraw" then (q, r + 2) else find_end (q + 2)
                    | None ->
                        raise (Ast.Problem (loc q, "A tag is never closed.", "Close it with %}.")))
              in
              let q, resume = find_end after in
              trim_next := trim_after;
              push_text (String.sub src after (q - after)) after;
              go resume)
            else
              (* In offset order: record fields are evaluated right to left. *)
              let tag_loc = loc j in
              let body_loc = loc inner in
              out :=
                Tag { kind = (if opener = '{' then Print else Stmt); body; loc = tag_loc; body_loc }
                :: !out;
              trim_next := trim_after;
              go after)
  in
  go 0;
  List.rev !out

let%test "text, prints, statements and comments" =
  match tokens "a {{ x }}{% if y %}b{# c #}{% endif %}" with
  | [
   Text ("a ", _);
   Tag { kind = Print; body = " x "; _ };
   Tag { kind = Stmt; body = " if y "; _ };
   Text ("b", _);
   Tag { kind = Stmt; body = " endif "; _ };
  ] ->
      true
  | _ -> false

let%test "trim markers remove whitespace on their side" =
  match tokens "a  \n {%- if x -%}  \n b" with
  | [ Text ("a", _); Tag _; Text ("b", _) ] -> true
  | _ -> false

let%test "raw blocks are text" =
  match tokens "{% raw %}{{ x }}{% endraw %}" with [ Text ("{{ x }}", _) ] -> true | _ -> false

let%test "locations count lines and characters" =
  match tokens "é\n  {{ x }}" with
  | [ Text _; Tag { loc; _ } ] -> loc = { line = 2; column = 3 }
  | _ -> false

let%test "an unclosed tag is an error" =
  match tokens "a {{ x" with
  | exception Ast.Problem ({ line = 1; column = 3 }, _, _) -> true
  | _ -> false
