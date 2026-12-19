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
let oracle exe requests =
  let ic, oc = Unix.open_process_args exe [| exe |] in
  let writer =
    Domain.spawn (fun () ->
        List.iter (fun r -> output_string oc (r ^ "\n")) requests;
        close_out oc)
  in
  let answers =
    Fun.protect ~finally:(fun () -> Domain.join writer) @@ fun () ->
    List.map (fun _ -> input_line ic) requests
  in
  if Unix.close_process (ic, oc) <> Unix.WEXITED 0 then failwith (exe ^ " exited unsuccessfully");
  answers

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

let template_blocks =
  [
    "{{ page.x }}";
    "{{ page.title | trim | upper }}";
    "{{ page.tags | reverse | join(',') }}";
    "{{ page.tags | sort | join }}";
    "{{ page.tags | first }}{{ page.tags | last }}";
    "{{ page.x | lower | replace('a','Å') }}";
    "{{ page.x[-3:] | reverse }}";
    "{{ page.x | length }}";
    "{{ page.x | tojson }}";
    "{{ page.tags | tojson }}";
    "{{ page.price ~ ' €' }}";
    "{{ page.zero }} {{ page.ratio }}";
    "{{ (page.price - 3) * 2 + 1 }}";
    "{{ 'n' if page.optional is none else 's' }}";
    "{{ 'yes' if page.flag and not page.other is defined else 'no' }}";
    "{% if 'a' in page.tags %}a{% elif page.flag %}b{% else %}c{% endif %}";
    "{% for x in xs %}{{ loop.index }}:{{ x }}{% if not loop.last %},{% endif %}{% else %}empty{% \
     endfor %}";
    "{% for k,v in page.labels | items %}{{ k }}={{ v }}{% endfor %}";
    "{% set a = 1 %}{% for x in xs %}{% set a = x %}{{ a }}{% endfor %}{{ a }}";
    "{% set a = 'outer' %}{% if page.flag %}{% set a = 'inner' %}{% endif %}{{ a }}";
    "{{ page.posts | selectattr('draft','eq',false) | map(attribute='t') | join }}";
    "{{ page.posts | rejectattr('draft') | sort(attribute='t') | map(attribute='t') | join }}";
    "  {#- trimmed -#}  ";
    "{% raw %}{{ no }}{% endraw %}";
    "{{ pill(label=page.title) }}";
    "{% call card(title=page.title) %}{{ page.price }}{% endcall %}";
  ]

let template_gen =
  let open QCheck2.Gen in
  (* Keep the broken fragments for parser recovery. Whole expressions and
     blocks also reach evaluation, with combinations of scopes and values. *)
  let fragments = list_size (int_range 0 40) (oneof_array pieces) in
  let blocks = list_size (int_range 1 6) (oneof_list template_blocks) in
  map (String.concat "") (oneof [ fragments; blocks ])
