let find ?(from = 0) s sub =
  let from = max 0 from in
  let n = String.length s and m = String.length sub in
  if m = 0 then Some (min from n)
  else
    let c = sub.[0] in
    let rec go i =
      if i + m > n then None
      else
        match String.index_from_opt s i c with
        | None -> None
        | Some j when j + m > n -> None
        | Some j ->
            let rec eq k = k = m || (s.[j + k] = sub.[k] && eq (k + 1)) in
            if eq 1 then Some j else go (j + 1)
    in
    go from

let contains s sub = find s sub <> None

(* For messages: OCaml's %S escapes every non-ASCII byte (größe would print as gr\195\182…). *)
let quote s =
  let b = Buffer.create (String.length s + 2) in
  Buffer.add_char b '"';
  String.iter
    (function
      | '"' -> Buffer.add_string b "\\\""
      | '\\' -> Buffer.add_string b "\\\\"
      | '\n' -> Buffer.add_string b "\\n"
      | '\t' -> Buffer.add_string b "\\t"
      | c when Char.code c < 0x20 || c = '\x7f' -> Printf.bprintf b "\\x%02x" (Char.code c)
      | c -> Buffer.add_char b c)
    s;
  Buffer.add_char b '"';
  Buffer.contents b

(* HTML's ASCII whitespace: space, tab, LF, FF, CR. *)
let is_space = function ' ' | '\t' | '\n' | '\012' | '\r' -> true | _ -> false

let drop_prefix ~prefix s =
  if String.starts_with ~prefix s then
    let n = String.length prefix in
    Some (String.sub s n (String.length s - n))
  else None

let at s pos sub =
  let m = String.length sub in
  pos >= 0
  && pos + m <= String.length s
  &&
  let rec eq k = k = m || (s.[pos + k] = sub.[k] && eq (k + 1)) in
  eq 0

let at_ci s pos sub =
  let m = String.length sub in
  pos >= 0
  && pos + m <= String.length s
  &&
  let rec eq k =
    k = m || (Char.lowercase_ascii s.[pos + k] = Char.lowercase_ascii sub.[k] && eq (k + 1))
  in
  eq 0

let starts_with_ci ~prefix s =
  let m = String.length prefix in
  String.length s >= m
  &&
  let rec eq k =
    k = m || (Char.lowercase_ascii s.[k] = Char.lowercase_ascii prefix.[k] && eq (k + 1))
  in
  eq 0

(* A UTF-8 byte order mark is not content. *)
let strip_bom s =
  if String.starts_with ~prefix:"\xEF\xBB\xBF" s then String.sub s 3 (String.length s - 3) else s

let%test "find" =
  find "hello world" "o w" = Some 4
  && find "aaa" "aaaa" = None
  && find "abc" "" = Some 0
  && find "" "a" = None
  && contains "x<text y" "<text"
  && find ~from:(-5) "abc" "b" = Some 1
  && quote "gr\xc3\xb6\xc3\x9fe \"x\"\n" = "\"gr\xc3\xb6\xc3\x9fe \\\"x\\\"\\n\""
  && starts_with_ci ~prefix:"doctype" "DOCTYPE html"
  && starts_with_ci ~prefix:"on" "onclick"
  && (not (starts_with_ci ~prefix:"doctype" "doc"))
  && starts_with_ci ~prefix:"" "" && at "abcd" 1 "bc"
  && (not (at "abcd" 3 "de"))
  && (not (at "ab" (-1) "a"))
  && at "ab" 2 ""
  && drop_prefix ~prefix:"--" "--json" = Some "json"
  && at_ci "a URL(x)" 2 "url("
  && (not (at_ci "ur" 0 "url("))
  && drop_prefix ~prefix:"--" "-j" = None

let%prop "agrees with a naive search [budget 100ms: 100 random pairs]" =
 fun (s : string) (sub : string) ->
  let naive =
    let n = String.length s and m = String.length sub in
    let rec go i =
      if i + m > n then None else if String.sub s i m = sub then Some i else go (i + 1)
    in
    go 0
  in
  find s sub = naive
