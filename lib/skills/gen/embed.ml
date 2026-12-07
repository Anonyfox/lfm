(* Writes the skills into the binary: every files/<topic>/SKILL.md and the root SKILL.md as OCaml
   string literals, so a printed skill always matches the binary that prints it. *)
let read f = In_channel.with_open_bin f In_channel.input_all

let literal text =
  let delim = "lfm_skill" in
  if Option.is_some (String.index_opt text '\000') then failwith "a skill holds a NUL byte";
  let close = "|" ^ delim ^ "}" in
  let n = String.length text and m = String.length close in
  let rec clash i = i + m <= n && (String.sub text i m = close || clash (i + 1)) in
  if clash 0 then failwith ("a skill holds " ^ close);
  "{" ^ delim ^ "|" ^ text ^ close

let () =
  let dir = Sys.argv.(1) and root = Sys.argv.(2) in
  let topics = List.sort compare (Array.to_list (Sys.readdir dir)) in
  print_string
    "(* Generated from lib/skills/files and the root SKILL.md; edit those. *)\n\nlet skills = [\n";
  List.iter
    (fun t ->
      let f = Filename.concat (Filename.concat dir t) "SKILL.md" in
      if Sys.file_exists f then Printf.printf "  (%S, %s);\n" t (literal (read f)))
    topics;
  Printf.printf "]\n\nlet root = %s\n" (literal (read root))
