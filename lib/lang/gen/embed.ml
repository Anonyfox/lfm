(* Writes language data into the binary: each file named on the command line as an OCaml string
   literal, keyed by its base name without extension ("data/freq/de.txt" is "de"). Binary files
   (.bin) are written as base64, which OCaml's lexer accepts and {!Lfm_lang.Vectors} decodes. *)
let read f = In_channel.with_open_bin f In_channel.input_all

let literal text =
  let delim = "lfm_data" in
  let close = "|" ^ delim ^ "}" in
  let n = String.length text and m = String.length close in
  let rec clash i = i + m <= n && (String.sub text i m = close || clash (i + 1)) in
  if clash 0 then failwith ("a data file holds " ^ close);
  "{" ^ delim ^ "|" ^ text ^ close

let base64 s =
  let tbl = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/" in
  let n = String.length s in
  let b = Buffer.create ((n + 2) / 3 * 4) in
  let byte i = if i < n then Char.code s.[i] else 0 in
  let i = ref 0 in
  while !i < n do
    let v = (byte !i lsl 16) lor (byte (!i + 1) lsl 8) lor byte (!i + 2) in
    Buffer.add_char b tbl.[(v lsr 18) land 63];
    Buffer.add_char b tbl.[(v lsr 12) land 63];
    Buffer.add_char b (if !i + 1 < n then tbl.[(v lsr 6) land 63] else '=');
    Buffer.add_char b (if !i + 2 < n then tbl.[v land 63] else '=');
    i := !i + 3
  done;
  Buffer.contents b

let () =
  let files = List.sort compare (List.tl (Array.to_list Sys.argv)) in
  print_string "(* Generated from lib/lang/data; edit those files. *)\n\nlet files = [\n";
  List.iter
    (fun f ->
      let data = read f in
      let data = if Filename.check_suffix f ".bin" then base64 data else data in
      Printf.printf "  (%S, %s);\n" (Filename.remove_extension (Filename.basename f)) (literal data))
    files;
  print_string "]\n"
