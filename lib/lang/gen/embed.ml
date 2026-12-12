(* Writes language data into the binary: each file named on the command line as an OCaml string
   literal, keyed by its base name without extension ("data/freq/de.txt" is "de"). *)
let read f = In_channel.with_open_bin f In_channel.input_all

let literal text =
  let delim = "lfm_data" in
  let close = "|" ^ delim ^ "}" in
  let n = String.length text and m = String.length close in
  let rec clash i = i + m <= n && (String.sub text i m = close || clash (i + 1)) in
  if clash 0 then failwith ("a data file holds " ^ close);
  "{" ^ delim ^ "|" ^ text ^ close

let () =
  let files = List.sort compare (List.tl (Array.to_list Sys.argv)) in
  print_string "(* Generated from lib/lang/data; edit those files. *)\n\nlet files = [\n";
  List.iter
    (fun f ->
      Printf.printf "  (%S, %s);\n"
        (Filename.remove_extension (Filename.basename f))
        (literal (read f)))
    files;
  print_string "]\n"
