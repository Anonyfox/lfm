let counter = Atomic.make 0

let rec remove p =
  match Unix.lstat p with
  | { st_kind = S_DIR; _ } ->
      (* A test may leave a folder read-only: its entries can only go once it is writable. *)
      (try Unix.chmod p 0o755 with Unix.Unix_error _ -> ());
      Array.iter (fun n -> remove (Filename.concat p n)) (Sys.readdir p);
      Unix.rmdir p
  | _ -> Unix.unlink p
  | exception Unix.Unix_error (ENOENT, _, _) -> ()

let with_temp_dir prefix f =
  let d =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "%s-%d-%d" prefix (Unix.getpid ()) (Atomic.fetch_and_add counter 1))
  in
  remove d;
  Unix.mkdir d 0o755;
  Fun.protect ~finally:(fun () -> remove d) (fun () -> f d)

let unzip archive =
  with_temp_dir "unzip" (fun d ->
      let z = Filename.concat d "a.zip" and out = Filename.concat d "x" in
      Out_channel.with_open_bin z (fun oc -> output_string oc archive);
      let extracted =
        try
          let args = [| "unzip"; "-qq"; z; "-d"; out |] in
          Unix.close_process_in (Unix.open_process_args_in "unzip" args) = Unix.WEXITED 0
        with Unix.Unix_error _ -> false
      in
      if not extracted then None
      else
        let rec walk rel =
          let p = if rel = "" then out else Filename.concat out rel in
          if Sys.is_directory p then
            List.concat_map
              (fun n -> walk (if rel = "" then n else rel ^ "/" ^ n))
              (List.sort compare (Array.to_list (Sys.readdir p)))
          else [ (rel, In_channel.with_open_bin p In_channel.input_all) ]
        in
        Some (walk ""))

(* Pieces that make template syntax, HTML, JS and CSS likely to meet: random bytes almost never
   form "{%", "<script>" or a nested block. *)
let pieces =
  [|
    "{{ ";
    " }}";
    "{%";
    "%}";
    "{%-";
    "-%}";
    "{# ";
    " #}";
    "{{-";
    "-}}";
    " if ";
    " endif ";
    " elif ";
    " else ";
    " for ";
    " endfor ";
    " x in xs ";
    " raw ";
    " endraw ";
    " set ";
    " = ";
    " call ";
    " endcall ";
    "card(";
    "caller()";
    "page.x";
    "page.tags[0]";
    " | ";
    "upper";
    "items";
    "replace(\"a\", ";
    "join(\", \")";
    "selectattr(\"t\")";
    ")";
    "(";
    "[";
    "]";
    "{";
    "}";
    ",";
    ":";
    "\"";
    "'";
    "`";
    "${";
    "/";
    "*";
    "\\";
    "<script>";
    "</script>";
    "<style>";
    "</style>";
    "</style ";
    "</script/";
    "</sty";
    "<";
    ">";
    "++";
    "--";
    ".in";
    "<p>";
    "</p>";
    "<svg>";
    "</svg>";
    "<path/>";
    "<a href=\"";
    "\">";
    "</a>";
    "<!--";
    "-->";
    "<!doctype html>";
    "&amp;";
    "&#x41;";
    "é";
    "\n";
    " ";
    "\t";
    "1";
    "-1";
    "0.5";
    "true";
    "none";
    "not ";
    " and ";
    " or ";
    " ~ ";
    " + ";
    " % ";
    "is defined";
    "<img src=\"a.png\">";
  |]

let template_gen =
  QCheck2.Gen.(
    map (String.concat "")
      (list_size (int_range 0 40) (map (Array.get pieces) (int_bound (Array.length pieces - 1)))))
