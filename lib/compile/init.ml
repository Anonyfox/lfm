open Lfm_base

type plan = { files : (string * string) list; kind : [ `Standalone | `Site_page | `Site ] }

let title_of name =
  if not (String.exists (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' -> true | _ -> false) name)
  then "New page"
  else
    String.capitalize_ascii
      (String.concat " " (String.split_on_char '-' (Lfm_site.Discover.slugify name)))

let page_html =
  {|<!doctype html>
<html lang="{{ page.language }}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{{ page.title }}</title>
<meta name="description" content="{{ page.description }}">
<link rel="canonical" href="{{ page.url }}">
</head>
<body>
<main>
<h1>{{ page.title }}</h1>
<p>{{ page.description }}</p>
</main>
</body>
</html>
|}

let agents =
  {|# Working on this site with lfm

lfm compiles these pages and refuses broken, slow, inaccessible or generic ones.

- Run `lfm compile` after every change; it reports each problem with its fix and the next step.
- `lfm` prints the guide; `lfm skills` lists the process skills (research, design, implementation).
- A page is a folder with `lfm.json` (its config and data) and `page.html` (its template).
|}

let research name =
  [
    ("research/human-voices.md", "# Human voices: " ^ name ^ "\n");
    ("research/competitor-analysis.md", "# Competitor analysis: " ^ name ^ "\n");
  ]

let json fields =
  "{\n"
  ^ String.concat ",\n"
      (List.map
         (fun (k, v) -> "  " ^ Json.to_string (`String k) ^ ": " ^ Json.to_string (`String v))
         fields)
  ^ "\n}\n"

let finding file message fix = Rule.at Compile_rules.init file message ~fix

let plan ~site dir =
  let dir =
    if String.length dir > 1 && dir.[String.length dir - 1] = '/' then
      String.sub dir 0 (String.length dir - 1)
    else dir
  in
  let name = Filename.basename (Fs.absolute dir) in
  let title = title_of name in
  let in_site =
    (* A folder inside a site: the parent (or a group above it) holds lfm-root.json. *)
    let parent = Filename.dirname (Fs.absolute dir) in
    match Lfm_site.Discover.discover Project.fs parent with
    | Ok (Lfm_site.Discover.Site _) -> true
    | _ -> Sys.file_exists (Filename.concat parent "lfm-root.json")
  in
  let files, kind =
    if site then
      ( [
          ("lfm-root.json", json [ ("url", "https://example.com/"); ("language", "en") ]);
          ("AGENTS.md", agents);
          ("CLAUDE.md", "@AGENTS.md\n");
          (".gitignore", "_output/\n_output.next/\n_output.old/\n_distribution/\n.lfm/\n");
          ("_shared/.gitkeep", "");
          ( "index/lfm.json",
            json
              [ ("title", title); ("description", "What " ^ title ^ " offers, in one sentence.") ]
          );
          ("index/page.html", page_html);
        ]
        @ List.map (fun (f, c) -> ("index/" ^ f, c)) (research title),
        `Site )
    else if in_site then
      ( [
          ( "lfm.json",
            json
              [ ("title", title); ("description", "What " ^ title ^ " offers, in one sentence.") ]
          );
          ("page.html", page_html);
        ]
        @ research title,
        `Site_page )
    else
      ( [
          ( "lfm.json",
            json
              [
                ("url", "https://example.com/");
                ("language", "en");
                ("title", title);
                ("description", "What " ^ title ^ " offers, in one sentence.");
              ] );
          ("page.html", page_html);
          ("AGENTS.md", agents);
          ("CLAUDE.md", "@AGENTS.md\n");
          (".gitignore", "output/\noutput.next/\noutput.old/\ndistribution/\n.lfm/\n");
        ]
        @ research title,
        `Standalone )
  in
  let files = List.map (fun (f, c) -> (Filename.concat dir f, c)) files in
  let errors =
    (if kind = `Site_page && not (Lfm_site.Discover.is_slug name) then
       [
         finding dir
           (Printf.sprintf "%s is not a slug, and a page's folder name is its URL." name)
           (Printf.sprintf "Use lfm init %s."
              (Filename.concat (Filename.dirname dir) (Lfm_site.Discover.slugify name)));
       ]
     else [])
    @ List.filter_map
        (fun (f, _) ->
          if Sys.file_exists f then
            Some
              (finding f
                 (Filename.basename f ^ " exists already; init writes nothing over it.")
                 "Run lfm init in an empty folder, or edit the existing files.")
          else None)
        files
  in
  if errors <> [] then Error errors else Ok { files; kind }

(* Each file is created, never opened over an existing one: a file that appeared after [plan]
   checked stays as it is, and the run stops there. *)
let apply p =
  try
    List.iter
      (fun (f, c) ->
        Lfm_base.Fs.mkdir_p (Filename.dirname f);
        Out_channel.with_open_gen [ Open_wronly; Open_creat; Open_excl; Open_binary ] 0o644 f
          (fun oc -> Out_channel.output_string oc c))
      p.files;
    Ok ()
  with Sys_error e -> Error e

let%test "a file made between plan and apply is left as it is" =
  Lfm_testkit.with_temp_dir "lfm-init" @@ fun dir ->
  match plan ~site:false dir with
  | Error _ -> false
  | Ok p ->
      let f = Filename.concat dir "page.html" in
      Lfm_base.Fs.write_atomic f "mine";
      Result.is_error (apply p) && Lfm_base.Fs.read f = Some "mine"

let%test "titles from folder names" =
  title_of "my-offer" = "My offer"
  && title_of "Blog_Posts" = "Blog posts"
  && title_of "___" = "New page"
