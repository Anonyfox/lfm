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
<meta property="og:type" content="website">
<meta property="og:url" content="{{ page.url }}">
<meta property="og:title" content="{{ page.title }}">
<meta property="og:description" content="{{ page.description }}">
<meta property="og:image" content="{{ page.socialImage.src }}">
</head>
<body>
<main>
<h1>{{ page.title }}</h1>
<p>{{ page.description }}</p>
</main>
</body>
</html>
|}

(* A page's stylesheet and script: comments only, so they ship nothing until written, and plant no
   font, colour or layout for a generator to keep. *)
let page_css =
  {|/* The page's styles: type, palette, form and motion as concept.md decides them. lfm bundles and
   minifies this file; a page with no styles here ships none. */
|}

let page_js =
  {|// The page's script, for the interaction concept.md plans. lfm bundles it as a module; a page with
// no code here ships no script. Delete the file if the page needs none.
|}

(* The share card: an SVG template lfm renders per page as the 1200×630 image platforms show.
   Shapes only, so it needs no font; text on it needs a .ttf or .otf beside it. *)
let share_svg =
  {|<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="630" viewBox="0 0 1200 630">
<!-- The share card: replace it with one that shows the offer. It is a template, like page.html. -->
<rect width="1200" height="630" fill="#1d3557"/>
<rect x="80" y="420" width="560" height="28" rx="14" fill="#f1faee"/>
<rect x="80" y="476" width="360" height="28" rx="14" fill="#a8dadc"/>
</svg>
|}

let social_image src =
  ( "socialImage",
    `Assoc
      [
        ("src", `String src);
        ("alt", `String "Placeholder share card: replace it with an image that shows the offer.");
      ] )

let agents =
  {|# Working on this project with lfm

lfm compiles the pages here into static output and refuses broken, slow, inaccessible or generic ones.

- Start with `lfm skills install`: it puts the research, design, implementation and site skills, and
  one per kind of product (printable, book, spreadsheet, document, deck, paper), where your agent loads them, and hooks
  your agent. `lfm skills <topic>` prints one without installing.
- With hooks, every edit answers with what changed and the next step; without, run `lfm compile` after
  each change. Its `next` line names the phase and its skill: research, design, implementation, deploy.
- A page is a folder with `lfm.json` (its config and data), `page.html` (its template),
  `page.css` and `page.js` (ship nothing while empty), its `research/` and `concept.md`. A site root has `lfm-root.json`, which
  every page inherits.
- Never edit `output/` or `_output/`; deploy it as it is once the next step says deploy. 0 errors and
  0 warnings in an earlier phase is not done, and research and concept rules cannot be switched off.
- `lfm dev --open` previews with live reload, `lfm config <page>` shows what a page sees, and
  `lfm rules <id>` explains a finding.
|}

let research name =
  [
    ("research/human-voices.md", "# Human voices: " ^ name ^ "\n");
    ("research/competitor-analysis.md", "# Competitor analysis: " ^ name ^ "\n");
  ]

(* A config file: one key per line, as people write them. *)
let json fields =
  let rec value indent = function
    | `Assoc l ->
        "{\n"
        ^ String.concat ",\n"
            (List.map
               (fun (k, v) ->
                 indent ^ "  " ^ Json.to_string (`String k) ^ ": " ^ value (indent ^ "  ") v)
               l)
        ^ "\n" ^ indent ^ "}"
    | v -> Json.to_string v
  in
  value "" (`Assoc fields) ^ "\n"

let strings = List.map (fun (k, v) -> (k, `String v))
let finding file message fix = Rule.at Compile_rules.init file message ~fix

(* What lfm makes and git should not keep. *)
let ignored ~site =
  let out = if site then "_" else "" in
  List.map (fun d -> out ^ d) [ "output/"; "output.next/"; "output.old/"; "distribution/" ]
  @ [ ".lfm/" ]

let lines l = String.concat "" (List.map (fun s -> s ^ "\n") l)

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
          ( "lfm-root.json",
            json
              (strings [ ("url", "https://example.com/"); ("language", "en") ]
              @ [ social_image "_shared/share.svg" ]) );
          ("_shared/share.svg", share_svg);
          ("AGENTS.md", agents);
          ("CLAUDE.md", "@AGENTS.md\n");
          (".gitignore", lines (ignored ~site:true));
          ( "index/lfm.json",
            json
              (strings
                 [
                   ("title", title); ("description", "What " ^ title ^ " offers, in one sentence.");
                 ]) );
          ("index/page.html", page_html);
          ("index/page.css", page_css);
          ("index/page.js", page_js);
        ]
        @ List.map (fun (f, c) -> ("index/" ^ f, c)) (research title),
        `Site )
    else if in_site then
      ( [
          ( "lfm.json",
            json
              (strings
                 [
                   ("title", title); ("description", "What " ^ title ^ " offers, in one sentence.");
                 ]) );
          ("page.html", page_html);
          ("page.css", page_css);
          ("page.js", page_js);
        ]
        @ research title,
        `Site_page )
    else
      ( [
          ( "lfm.json",
            json
              (strings
                 [
                   ("url", "https://example.com/");
                   ("language", "en");
                   ("title", title);
                   ("description", "What " ^ title ^ " offers, in one sentence.");
                 ]
              @ [ social_image "share.svg" ]) );
          ("page.html", page_html);
          ("page.css", page_css);
          ("page.js", page_js);
          ("share.svg", share_svg);
          ("AGENTS.md", agents);
          ("CLAUDE.md", "@AGENTS.md\n");
          (".gitignore", lines (ignored ~site:false));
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
  (* plan discovers the parent. Keep it private so the test never scans unrelated
     projects in the system temp directory or inherits their site settings. *)
  Lfm_testkit.with_temp_dir "lfm-init" @@ fun parent ->
  let dir = Filename.concat parent "offer" in
  Fs.mkdir_p dir;
  match plan ~site:false dir with
  | Error _ -> false
  | Ok p ->
      let f = Filename.concat dir "page.html" in
      Lfm_base.Fs.write_atomic f "mine";
      p.kind = `Standalone && Result.is_error (apply p) && Lfm_base.Fs.read f = Some "mine"

let%test "titles from folder names" =
  title_of "my-offer" = "My offer"
  && title_of "Blog_Posts" = "Blog posts"
  && title_of "___" = "New page"

let%test "every page init makes has page.css and page.js, written as comments only" =
  Lfm_testkit.with_temp_dir "lfm-init" @@ fun dir ->
  let names p = List.map (fun (f, _) -> Filename.basename f) p.files in
  let has p =
    List.mem "page.css" (names p)
    && List.mem "page.js" (names p)
    && List.for_all
         (fun (f, c) ->
           match Filename.extension f with
           | ".css" -> String.starts_with ~prefix:"/*" c && String.ends_with ~suffix:"*/\n" c
           | ".js" ->
               List.for_all
                 (fun l -> l = "" || String.starts_with ~prefix:"//" l)
                 (String.split_on_char '\n' c)
           | _ -> true)
         p.files
  in
  match
    (plan ~site:false (Filename.concat dir "one"), plan ~site:true (Filename.concat dir "site"))
  with
  | Ok one, Ok site -> (
      has one && has site
      && Result.is_ok (apply site)
      &&
      match plan ~site:false (Filename.concat dir "site/pricing") with
      | Ok p -> has p
      | Error _ -> false)
  | _ -> false
