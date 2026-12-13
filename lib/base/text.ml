(* Knuth–Morris–Pratt: how far a partial match of [sub] falls back on a mismatch, so a search never
   steps back in [s] and takes O(|s| + |sub|) whatever the text ("aaa…ab" in "aaa…a" included). *)
let fallback sub =
  let m = String.length sub in
  let f = Array.make m 0 in
  let k = ref 0 in
  for i = 1 to m - 1 do
    while !k > 0 && sub.[i] <> sub.[!k] do
      k := f.(!k - 1)
    done;
    if sub.[i] = sub.[!k] then incr k;
    f.(i) <- !k
  done;
  f

(* Every non-overlapping match of a non-empty [sub] from [from] on, left to right: [on j] for each
   start [j]; stops when [on] answers false. Between partial matches it skips straight to the next
   occurrence of [sub]'s first byte, so ordinary text costs a byte comparison per byte; nothing is
   allocated per byte. *)
let scan ~from s sub on =
  let n = String.length s and m = String.length sub in
  let f = fallback sub in
  let first = String.unsafe_get sub 0 in
  let i = ref (max 0 from) and k = ref 0 and go = ref true in
  while !go && !i < n do
    if !k = 0 then
      while !i < n && String.unsafe_get s !i <> first do
        incr i
      done;
    if !i < n then begin
      let c = String.unsafe_get s !i in
      while !k > 0 && c <> String.unsafe_get sub !k do
        k := Array.unsafe_get f (!k - 1)
      done;
      if c = String.unsafe_get sub !k then incr k;
      if !k = m then if on (!i - m + 1) then k := 0 else go := false;
      incr i
    end
  done

let find ?(from = 0) s sub =
  let from = max 0 from in
  let n = String.length s in
  if sub = "" then Some (min from n)
  else
    let found = ref None in
    scan ~from s sub (fun j ->
        found := Some j;
        false);
    !found

let replace_all s ~sub ~by =
  if sub = "" then invalid_arg "Text.replace_all: empty pattern";
  let b = Buffer.create (String.length s) in
  let last = ref 0 in
  scan ~from:0 s sub (fun j ->
      Buffer.add_substring b s !last (j - !last);
      Buffer.add_string b by;
      last := j + String.length sub;
      true);
  Buffer.add_substring b s !last (String.length s - !last);
  Buffer.contents b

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

let words s =
  List.filter (( <> ) "")
    (String.split_on_char ' ' (String.map (fun c -> if is_space c then ' ' else c) s))

(* Most texts are already squashed: then the string itself, not a copy. *)
let squash s =
  let n = String.length s in
  let rec clean i =
    i >= n - 1
    || (((not (is_space s.[i])) || (s.[i] = ' ' && not (is_space s.[i + 1]))) && clean (i + 1))
  in
  if n = 0 || ((not (is_space s.[0])) && (not (is_space s.[n - 1])) && clean 0) then s
  else String.concat " " (words s)

let drop_prefix ~prefix s =
  if String.starts_with ~prefix s then
    let n = String.length prefix in
    Some (String.sub s n (String.length s - n))
  else None

(* No closure: parsers call [at] for every token. *)
let rec at_from s pos sub k =
  k = String.length sub || (s.[pos + k] = sub.[k] && at_from s pos sub (k + 1))

let at s pos sub = pos >= 0 && pos + String.length sub <= String.length s && at_from s pos sub 0

(* [sub] from [k] on equals [s] from [pos + k] on, ASCII case aside; the caller checks bounds. *)
let rec same_ci s pos sub k =
  k = String.length sub
  || Char.lowercase_ascii (String.unsafe_get s (pos + k))
     = Char.lowercase_ascii (String.unsafe_get sub k)
     && same_ci s pos sub (k + 1)

let at_ci s pos sub = pos >= 0 && pos + String.length sub <= String.length s && same_ci s pos sub 0
let equal_ci a b = String.length a = String.length b && same_ci a 0 b 0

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

let shell s =
  let safe = function
    | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '.' | '/' | '-' | '_' | ':' | '=' | ',' | '+' | '@' ->
        true
    | _ -> false
  in
  if s <> "" && String.for_all safe s then s
  else "'" ^ String.concat "'\\''" (String.split_on_char '\'' s) ^ "'"

let%test "a word for the shell: quoted only when it must be" =
  shell "page.html" = "page.html"
  && shell ".cta" = ".cta"
  && shell "main > p" = "'main > p'"
  && shell "#signup" = "'#signup'"
  && shell "it's" = "'it'\\''s'"
  && shell "" = "''"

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
  && (not (at_ci "a" (-1) "a"))
  && equal_ci "foreignObject" "FOREIGNOBJECT"
  && (not (equal_ci "svg" "svgs"))
  && equal_ci "" ""
  && drop_prefix ~prefix:"--" "-j" = None

(* Over "a" and "b" only, so matches, near misses and overlaps are common: every fallback of the
   search is reached, and replace_all is checked against a naive left-to-right replace. *)
let%prop "find and replace_all agree with naive versions [budget 200ms: 300 pairs over a, b]" =
  let ab = Fennec_hunt_prop.Gen.(string_size ~gen:(oneof_list [ 'a'; 'b' ]) (int_range 0 30)) in
  Fennec_hunt_prop.forall ~count:300
    Fennec_hunt_prop.Gen.(pair ab (string_size ~gen:(oneof_list [ 'a'; 'b' ]) (int_range 1 4)))
    (fun (s, sub) ->
      let n = String.length s and m = String.length sub in
      let at i = i + m <= n && String.sub s i m = sub in
      let rec naive_find i =
        if i + m > n then None else if at i then Some i else naive_find (i + 1)
      in
      let naive_replace =
        let b = Buffer.create n in
        let rec go i =
          if i >= n then ()
          else if at i then (
            Buffer.add_string b "X";
            go (i + m))
          else (
            Buffer.add_char b s.[i];
            go (i + 1))
        in
        go 0;
        Buffer.contents b
      in
      find s sub = naive_find 0 && replace_all s ~sub ~by:"X" = naive_replace)

let%test "search and replace stay linear on repetitive text, and match as before" =
  let a = String.make 200_000 'a' in
  find (a ^ "b") (String.make 1000 'a' ^ "b") = Some (200_000 - 1000)
  && find a (String.make 1000 'a' ^ "b") = None
  && find ~from:3 "abcabc" "abc" = Some 3
  && find "abc" "" = Some 0
  && replace_all "aaaa" ~sub:"aa" ~by:"b" = "bb"
  && replace_all "abcab" ~sub:"ab" ~by:"" = "c"
  && replace_all "xyz" ~sub:"q" ~by:"r" = "xyz"
  && String.length (replace_all a ~sub:(String.make 999 'a' ^ "b") ~by:"") = 200_000

let natural s =
  let t = String.trim s in
  if
    t <> "" && String.length t <= 9 && String.for_all (function '0' .. '9' -> true | _ -> false) t
  then Some (int_of_string t)
  else None

let%test "a natural number is digits only" =
  natural " 64 " = Some 64
  && natural "0" = Some 0
  && List.for_all (fun s -> natural s = None) [ "0x40"; "+5"; "1_0"; "-1"; ""; "1e3"; "1234567890" ]

let%prop
    "squash equals joining the words, and returns a clean string itself [budget 100ms: 500 strings]"
    =
  Fennec_hunt_prop.forall ~count:500
    Fennec_hunt_prop.Gen.(
      map
        (String.map (fun c ->
             if Char.code c mod 3 = 0 then ' ' else if Char.code c mod 7 = 0 then '\n' else c))
        string)
    (fun s ->
      let r = squash s in
      let joined = String.concat " " (words s) in
      r = joined && if joined = s then r == s else true)

let%test "a clean name is returned without a copy" =
  let s = "Buy the kit" in
  squash s == s && squash " a  b\n" = "a b" && squash "" = ""

let one_of s l = List.exists (String.equal s) l

let list_with word = function
  | [] -> ""
  | [ a ] -> a
  | l -> (
      match List.rev l with
      | last :: rest -> String.concat ", " (List.rev rest) ^ " " ^ word ^ " " ^ last
      | [] -> "")

let list_and = list_with "and"
let list_or = list_with "or"

let%test "one of: membership by string equality" =
  one_of "nav" [ "main"; "nav" ] && (not (one_of "Nav" [ "nav" ])) && not (one_of "" [])

let%test "a list as a sentence names it" =
  list_or [ "a"; "b"; "c" ] = "a, b or c"
  && list_and [] = ""
  && list_and [ "A4" ] = "A4"
  && list_and [ "A4"; "Letter" ] = "A4 and Letter"
  && list_and [ "a"; "b"; "c" ] = "a, b and c"
