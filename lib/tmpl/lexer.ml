type kind = Print | Stmt

type token =
  | Text of string * Ast.loc
  | Tag of { kind : kind; body : string; loc : Ast.loc; body_loc : Ast.loc }

exception Error of Ast.loc * string * string

(* Line and column (in characters) of every byte offset are computed on demand from a line table. *)
let line_table s =
  let l = ref [ 0 ] in
  String.iteri (fun i c -> if c = '\n' then l := (i + 1) :: !l) s;
  Array.of_list (List.rev !l)

let loc_of tbl s off : Ast.loc =
  let lo = ref 0 and hi = ref (Array.length tbl - 1) in
  while !lo < !hi do
    let mid = (!lo + !hi + 1) / 2 in
    if tbl.(mid) <= off then lo := mid else hi := mid - 1
  done;
  let start = tbl.(!lo) in
  let col = ref 1 in
  for i = start to off - 1 do
    if Char.code s.[i] land 0xC0 <> 0x80 then incr col
  done;
  { line = !lo + 1; column = !col }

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

let find_from s sub i =
  let n = String.length s and m = String.length sub in
  let rec go i =
    if i + m > n then None else if String.sub s i m = sub then Some i else go (i + 1)
  in
  go i

let tokens src =
  let tbl = line_table src in
  let loc = loc_of tbl src in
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
        match find_from src close inner with
        | None ->
            raise
              (Error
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
                match find_from src "{%" p with
                | None -> raise (Error (loc j, "{% raw %} is never closed.", "Add {% endraw %}."))
                | Some q -> (
                    match find_from src "%}" q with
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
                    | None -> raise (Error (loc q, "A tag is never closed.", "Close it with %}.")))
              in
              let q, resume = find_end after in
              trim_next := trim_after;
              push_text (String.sub src after (q - after)) after;
              go resume)
            else (
              out :=
                Tag
                  {
                    kind = (if opener = '{' then Print else Stmt);
                    body;
                    loc = loc j;
                    body_loc = loc inner;
                  }
                :: !out;
              trim_next := trim_after;
              go after))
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
  match tokens "a {{ x" with exception Error ({ line = 1; column = 3 }, _, _) -> true | _ -> false
