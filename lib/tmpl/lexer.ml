type kind = Print | Stmt

type token =
  | Text of string * Ast.loc
  | Verbatim of string * Ast.loc  (** A {% raw %} block's text: in HTML, it ships as written. *)
  | Tag of { kind : kind; body : string; loc : Ast.loc; body_loc : Ast.loc }

(* Whitespace control applies to Unicode text outside tags. *)
let white s i =
  let cp, len = Lfm_base.Utf8.decode s i in
  if (cp >= 0x1c && cp <= 0x1f) || not (Lfm_base.Utf8.is_white cp) then 0 else len

let rtrim s =
  let rec go i =
    if i = 0 then ""
    else
      let j = Lfm_base.Utf8.prev s i in
      if white s j > 0 then go j else String.sub s 0 i
  in
  go (String.length s)

let ltrim s =
  let n = String.length s in
  let rec go i =
    if i = n then "" else match white s i with 0 -> String.sub s i (n - i) | len -> go (i + len)
  in
  go 0

(* Where an expression tag's closer is: past string literals and nested braces, so "}}" inside
   {{ "a}}b" }} or {{ {"a": {"b": 1}} }} does not end the tag. One pass, O(length). *)
let find_close src from close =
  let n = String.length src in
  let rec go i depth quote =
    if i + 1 >= n then None
    else
      let c = src.[i] in
      match quote with
      | Some q ->
          if c = '\\' then go (i + 2) depth quote
          else go (i + 1) depth (if c = q then None else quote)
      | None ->
          if depth = 0 && c = close.[0] && src.[i + 1] = close.[1] then Some i
          else if c = '"' || c = '\'' then go (i + 1) depth (Some c)
          else if c = '{' then go (i + 1) (depth + 1) None
          else if c = '}' then go (i + 1) (max 0 (depth - 1)) None
          else go (i + 1) depth None
  in
  go from 0 None

type span = {
  opener : char;
  start : int;
  stop : int;
  body_start : int;
  body_stop : int;
  trim_before : bool;
  trim_after : bool;
  raw : raw option;
}

and raw = { text_start : int; text_stop : int; trim_text : bool; trim_next : bool }

(* One scan for every tag, comment and raw block: the parser's tokens and the formatter's rewrite
   both read these, so the two can never disagree on where a tag ends. *)
let spans src =
  let loc = Ast.locator { line = 1; column = 1 } src in
  let n = String.length src in
  let out = ref [] in
  let rec go i =
    (* The next tag opener. *)
    let rec next j =
      if j + 1 >= n then None
      else if src.[j] = '{' && (src.[j + 1] = '{' || src.[j + 1] = '%' || src.[j + 1] = '#') then
        Some j
      else next (j + 1)
    in
    match next i with
    | None -> ()
    | Some j -> (
        let opener = src.[j + 1] in
        let close = match opener with '{' -> "}}" | '%' -> "%}" | _ -> "#}" in
        let inner = j + 2 in
        let trim_before = inner < n && src.[inner] = '-' in
        let inner = if trim_before then inner + 1 else inner in
        match
          if opener = '#' then Lfm_base.Text.find ~from:inner src close
          else find_close src inner close
        with
        | None when Lfm_base.Text.find ~from:inner src close <> None ->
            raise
              (Ast.Problem
                 ( loc j,
                   "A string or a { … } in the tag opened here is never closed, so its " ^ close
                   ^ " is not found.",
                   "Close every quote and brace inside the tag." ))
        | None ->
            raise
              (Ast.Problem
                 ( loc j,
                   Printf.sprintf "The tag opened here is never closed with %s." close,
                   "Close it with " ^ close ^ "." ))
        | Some k ->
            let trim_after = k > inner && src.[k - 1] = '-' in
            let body_stop = if trim_after then k - 1 else k in
            let after = k + 2 in
            let span =
              {
                opener;
                start = j;
                stop = after;
                body_start = inner;
                body_stop;
                trim_before;
                trim_after;
                raw = None;
              }
            in
            if opener = '%' && String.trim (String.sub src inner (body_stop - inner)) = "raw" then (
              (* Everything up to {% endraw %} is text; its trim markers apply as on any tag. The
                 next "%}" is remembered: a body full of "{%" scans forward once, not once per
                 opener. *)
              let close = ref None in
              let close_after from =
                match !close with
                | Some r when r >= from -> Some r
                | _ ->
                    let r = Lfm_base.Text.find ~from src "%}" in
                    close := r;
                    r
              in
              let rec find_end p =
                match Lfm_base.Text.find ~from:p src "{%" with
                | None ->
                    raise (Ast.Problem (loc j, "{% raw %} is never closed.", "Add {% endraw %}."))
                | Some q -> (
                    match close_after (q + 2) with
                    | Some r ->
                        let lo = q + 2 and hi = r in
                        let trim_l = lo < hi && src.[lo] = '-' in
                        let trim_r = hi > lo && src.[hi - 1] = '-' in
                        let lo = if trim_l then lo + 1 else lo in
                        let hi = if trim_r && hi > lo then hi - 1 else hi in
                        (* In place: "endraw" between spaces, nothing copied. *)
                        let rec skip i =
                          if i < hi && Lfm_base.Text.is_space src.[i] then skip (i + 1) else i
                        in
                        let a = skip lo in
                        let is_endraw = Lfm_base.Text.at src a "endraw" && skip (a + 6) = hi in
                        if is_endraw then (q, r + 2, trim_l, trim_r) else find_end (q + 2)
                    | None ->
                        raise (Ast.Problem (loc q, "A tag is never closed.", "Close it with %}.")))
              in
              let q, resume, trim_text, trim_next = find_end after in
              out :=
                {
                  span with
                  stop = resume;
                  raw = Some { text_start = after; text_stop = q; trim_text; trim_next };
                }
                :: !out;
              go resume)
            else (
              out := span :: !out;
              go after))
  in
  go 0;
  List.rev !out

let tokens src =
  let loc = Ast.locator { line = 1; column = 1 } src in
  let out = ref [] in
  let trim_next = ref false in
  (* Trimmed text is located where what remains starts, so findings inside it keep their lines. *)
  let push_text s off =
    let t = if !trim_next then ltrim s else s in
    trim_next := false;
    if t <> "" then out := Text (t, loc (off + String.length s - String.length t)) :: !out
  in
  let push_verbatim s off =
    let t = if !trim_next then ltrim s else s in
    trim_next := false;
    if t <> "" then out := Verbatim (t, loc (off + String.length s - String.length t)) :: !out
  in
  let trim_prev () =
    match !out with
    | Text (s, l) :: rest ->
        let s = rtrim s in
        out := if s = "" then rest else Text (s, l) :: rest
    | Verbatim (s, l) :: rest ->
        let s = rtrim s in
        out := if s = "" then rest else Verbatim (s, l) :: rest
    | _ -> ()
  in
  let from =
    List.fold_left
      (fun i sp ->
        push_text (String.sub src i (sp.start - i)) i;
        if sp.trim_before then trim_prev ();
        trim_next := sp.trim_after;
        (match (sp.opener, sp.raw) with
        | _, Some r ->
            let text = String.sub src r.text_start (r.text_stop - r.text_start) in
            push_verbatim (if r.trim_text then rtrim text else text) r.text_start;
            trim_next := r.trim_next
        | '#', None -> ()
        | opener, None ->
            (* In offset order: the locator walks forward. *)
            let tag_loc = loc sp.start in
            let body_loc = loc sp.body_start in
            out :=
              Tag
                {
                  kind = (if opener = '{' then Print else Stmt);
                  body = String.sub src sp.body_start (sp.body_stop - sp.body_start);
                  loc = tag_loc;
                  body_loc;
                }
              :: !out);
        sp.stop)
      0 (spans src)
  in
  push_text (String.sub src from (String.length src - from)) from;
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

let%test "raw blocks are their own text, trimmed by the markers beside them" =
  (match tokens "{% raw %}{{ x }}{% endraw %}" with
    | [ Verbatim ("{{ x }}", _) ] -> true
    | _ -> false)
  &&
  match tokens "a {% raw %} b {% endraw %}{%- if c %}" with
  | [ Text ("a ", _); Verbatim (" b", _); Tag _ ] -> true
  | _ -> false

let%test "locations count lines and characters" =
  match tokens "é\n  {{ x }}" with
  | [ Text _; Tag { loc; _ } ] -> loc = { line = 2; column = 3 }
  | _ -> false

let%test "an unclosed tag is an error" =
  match tokens "a {{ x" with
  | exception Ast.Problem ({ line = 1; column = 3 }, _, _) -> true
  | _ -> false

let%test "a closer inside a string or a nested map does not end the tag" =
  (match tokens {|{{ "a}}b" }}c|} with
    | [ Tag { body = {| "a}}b" |}; _ }; Text ("c", _) ] -> true
    | _ -> false)
  && (match tokens {|{{ {"a": {"b": 1}} }}|} with
    | [ Tag { body = {| {"a": {"b": 1}} |}; _ } ] -> true
    | _ -> false)
  &&
  match tokens {|{% set x = "%}" %}y|} with
  | [ Tag { body = {| set x = "%}" |}; _ }; Text ("y", _) ] -> true
  | _ -> false

let%test "trim markers on endraw apply" =
  match tokens "{% raw %}x  {%- endraw -%}  y" with
  | [ Verbatim ("x", _); Text ("y", _) ] -> true
  | _ -> false

let%test "{% raw %} with a lone {%} inside is text, not a crash" =
  match tokens "{% raw %}{%}{% endraw %}" with [ Verbatim ("{%}", _) ] -> true | _ -> false

let%test "text after a trim marker keeps its own line" =
  match tokens "{% if x -%}\n\n<div>{% endif %}" with
  | [ _; Text ("<div>", { line = 3; column = 1 }); _ ] -> true
  | _ -> false

let%test "a raw body full of openers is read in linear time [budget 50ms: 100 000 openers]" =
  let body = String.concat "" (List.init 100_000 (fun _ -> "{%x")) in
  match tokens ("{% raw %}" ^ body ^ " %}{% endraw %}") with
  | [ Verbatim (t, _) ] -> String.length t = String.length body + 3
  | _ -> false
