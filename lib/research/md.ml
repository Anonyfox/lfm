(* The Markdown the research files and concept.md are written in, read line by line: structure lives
   in whole lines, so a reader needs only lines, table cells and a short way to quote what it found. *)
open Lfm_base

type problem = { line : int; message : string; hint : string }

let lines text =
  let text = Text.replace_all text ~sub:"\r\n" ~by:"\n" in
  let text =
    if String.ends_with ~suffix:"\n" text then String.sub text 0 (String.length text - 1) else text
  in
  Array.of_list (String.split_on_char '\n' text)

let preview s =
  let s = String.trim s in
  if Utf8.length s > 60 then Utf8.sub s 0 60 ^ "\xe2\x80\xa6" else s

let quote s = "\"" ^ preview s ^ "\""

let cells line =
  let s = line in
  let s = if String.starts_with ~prefix:"|" s then String.sub s 1 (String.length s - 1) else s in
  let s = if String.ends_with ~suffix:"|" s then String.sub s 0 (String.length s - 1) else s in
  List.map String.trim (String.split_on_char '|' s)

let%test "lines without endings, CRLF read as LF; at least one line" =
  lines "a\r\nb\n" = [| "a"; "b" |] && lines "" = [| "" |] && lines "a\n\n" = [| "a"; "" |]

let%test "a preview stops at 60 code points; cells are trimmed" =
  preview (String.make 70 'x') = String.make 60 'x' ^ "\xe2\x80\xa6"
  && quote " a " = "\"a\""
  && cells "| a | b |c|" = [ "a"; "b"; "c" ]
  && cells "a | b" = [ "a"; "b" ]
