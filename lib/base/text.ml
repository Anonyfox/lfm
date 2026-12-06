let find ?(from = 0) s sub =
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

(* A UTF-8 byte order mark is not content. *)
let strip_bom s =
  if String.starts_with ~prefix:"\xEF\xBB\xBF" s then String.sub s 3 (String.length s - 3) else s

let%test "find" =
  find "hello world" "o w" = Some 4
  && find "aaa" "aaaa" = None
  && find "abc" "" = Some 0
  && find "" "a" = None
  && contains "x<text y" "<text"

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
