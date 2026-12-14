(* What a tool reads (rewrite/tools.md, section 4): one argument, a file, a folder, a URL or "-" for
   stdin, resolved once here so every tool reads inputs the same way. *)
open Lfm_base
module F = Lfm_compile.Foreign
module I = Lfm_compile.Inspect

let fail message fix = Error [ Rule.report Tool_rules.input message ~fix ]
let is_url s = String.starts_with ~prefix:"http://" s || String.starts_with ~prefix:"https://" s
let ext f = String.lowercase_ascii (Filename.extension f)
let is_page f = List.mem (ext f) [ ".html"; ".htm"; ".xhtml" ]

(* Stdin, within the 8 MiB lfm reads of any file. A terminal is no input: "-" there would wait for
   typing nobody intends. *)
let stdin_text () =
  if Unix.isatty Unix.stdin then
    fail "- reads stdin, and nothing is piped in."
      "Pipe the input in (cat page.html | lfm tools …), or name a file."
  else
    let b = Buffer.create 65536 and chunk = Bytes.create 65536 in
    let rec go () =
      if Buffer.length b > F.limits.per_file then
        fail "stdin holds more than the 8 MiB lfm reads per input." "Pipe in a smaller input."
      else
        match input stdin chunk 0 (Bytes.length chunk) with
        | 0 when String.trim (Buffer.contents b) = "" ->
            fail "stdin is empty."
              "Pipe the input in (cat page.html | lfm tools …), or name a file."
        | 0 -> Ok (Buffer.contents b)
        | n ->
            Buffer.add_subbytes b chunk 0 n;
            go ()
        | exception Sys_error e -> fail ("stdin cannot be read: " ^ e ^ ".") "Pipe the input again."
    in
    set_binary_mode_in stdin true;
    go ()

(* ── Sitemaps: a list of pages ── *)

(* Every <loc> of a sitemap or a sitemap index, in order. *)
let locs xml =
  let rec go k acc =
    match Text.find ~from:k xml "<loc>" with
    | None -> List.rev acc
    | Some i -> (
        match Text.find ~from:(i + 5) xml "</loc>" with
        | None -> List.rev acc
        | Some j ->
            let u = Lfm_html.Html.unescape (String.trim (String.sub xml (i + 5) (j - i - 5))) in
            (* CDATA, as some generators write it. *)
            let u =
              if String.starts_with ~prefix:"<![CDATA[" u && String.ends_with ~suffix:"]]>" u then
                String.sub u 9 (String.length u - 12)
              else u
            in
            go (j + 6) (if u = "" then acc else u :: acc))
  in
  go 0 []

let is_index xml = Text.contains xml "<sitemapindex"

let sitemap_like s =
  ext (match String.index_opt s '?' with Some k -> String.sub s 0 k | None -> s) = ".xml"

(* Several sites as one: each page with what it loads. *)
let merge (sites : F.site list) =
  match sites with
  | [ s ] -> s
  | _ ->
      let first f = fun u -> List.find_map (fun s -> f s u) sites in
      {
        F.pages = List.concat_map (fun (s : F.site) -> s.pages) sites;
        file = first (fun (s : F.site) -> s.file);
        shipped = first (fun (s : F.site) -> s.shipped);
        made =
          (fun u ->
            Option.value ~default:Lfm_native.Provenance.Unknown
              (List.find_map
                 (fun (s : F.site) ->
                   match s.made u with Lfm_native.Provenance.Unknown -> None | p -> Some p)
                 sites));
        styles =
          (let seen = Hashtbl.create 64 in
           List.concat_map
             (fun (s : F.site) ->
               List.filter
                 (fun (f : Lfm_native.Style.file) ->
                   if Hashtbl.mem seen f.url then false
                   else (
                     Hashtbl.replace seen f.url ();
                     true))
                 s.styles)
             sites);
        paths = List.sort_uniq compare (List.concat_map (fun (s : F.site) -> s.paths) sites);
        sitemap = None;
      }

(* The pages a sitemap lists (an index's sitemaps followed once), each fetched with what it loads.
   At most 512, as lfm check reads. *)
let sitemap_pages ?origin ~fetch_text xml =
  let urls =
    if is_index xml then
      List.concat_map (fun u -> match fetch_text u with Ok x -> locs x | Error _ -> []) (locs xml)
    else locs xml
  in
  let urls = List.sort_uniq compare (List.filter is_url urls) in
  let total = List.length urls in
  let urls = List.filteri (fun k _ -> k < F.limits.files) urls in
  match urls with
  | [] -> fail "The sitemap lists no page." "Name a sitemap with <loc> entries, or a page."
  | _ ->
      let sites, failed =
        List.fold_left
          (fun (ok, bad) u ->
            match I.url_site ?origin u with Ok s -> (s :: ok, bad) | Error ds -> (ok, ds @ bad))
          ([], []) urls
      in
      if sites = [] then Error (List.rev failed)
      else
        let notes =
          List.map (fun (d : Diagnostic.t) -> d.message) (List.rev failed)
          @
          if total > F.limits.files then
            [
              Printf.sprintf "The sitemap lists %d pages; the first %d were read." total
                F.limits.files;
            ]
          else []
        in
        Ok (merge (List.rev sites), notes)

let fetch_text url =
  match I.with_io (fun io -> Lfm_net.Http.get io [ url ]) with
  | [ { body = Ok b; status; _ } ] when status >= 200 && status < 300 -> Ok b
  | [ { body = Error e; _ } ] -> Error e
  | [ { status; _ } ] -> Error (Printf.sprintf "HTTP %d" status)
  | _ -> Error "no answer"

(* ── Pages ── *)

(* What a stdin page with no --base is: alone, its relative references unresolved rather than
   guessed. *)
let alone bytes =
  {
    F.pages =
      [
        {
          file = "stdin";
          served = "https://lfm.invalid/";
          bytes;
          charset = None;
          robots_header = [];
        };
      ];
    file = (fun _ -> None);
    shipped = (fun _ -> None);
    made = Lfm_native.Provenance.of_data_url;
    styles = [];
    paths = [];
    sitemap = None;
  }

(* What the pages reference that did not load: a page judged without its stylesheets or scripts is
   judged as nobody sees it, so the summary says so. *)
let missing ~stdin_alone (site : F.site) =
  let wanted (p : F.page) =
    let written = match Href.parse p.served with Ok h -> F.references p.bytes h | Error _ -> [] in
    List.filter
      (fun u ->
        let path = match String.index_opt u '?' with Some k -> String.sub u 0 k | None -> u in
        List.mem (ext path) [ ".css"; ".js"; ".mjs" ])
      written
  in
  let lost =
    List.sort_uniq compare
      (List.concat_map
         (fun (p : F.page) -> List.filter (fun u -> site.file u = None) (wanted p))
         site.pages)
  in
  match lost with
  | [] -> []
  | first :: _ ->
      let n = List.length lost in
      [
        (if stdin_alone then
           Printf.sprintf
             "stdin has no --base, so the %s it links did not load (%s%s): give --base with the \
              URL or folder it belongs to."
             (if n = 1 then "stylesheet or script"
              else Printf.sprintf "%d stylesheets and scripts" n)
             (Filename.basename first)
             (if n > 1 then " and more" else "")
         else
           Printf.sprintf "%s did not load%s: the page is judged without %s." first
             (if n > 1 then Printf.sprintf " (and %d more)" (n - 1) else "")
             (if n > 1 then "them" else "it"));
      ]

(* An lfm page's page.html is its template: braces unrendered, styles and scripts not bundled. *)
let template input =
  if
    Filename.basename input = "page.html"
    && Sys.file_exists (Filename.concat (Filename.dirname input) "lfm.json")
  then
    [
      Printf.sprintf
        "%s is the page's template, not what ships: run lfm compile, then point lfm tools at %s."
        input
        (match Filename.dirname input with
        | "." -> "output/index.html"
        | dir -> Filename.concat dir "output/index.html");
    ]
  else []

let pages ?origin ?base input =
  let with_missing ~stdin_alone = function
    | Ok (s, notes) -> Ok (s, template input @ notes @ missing ~stdin_alone s)
    | Error e -> Error e
  in
  with_missing ~stdin_alone:(input = "-" && base = None)
  @@
  let ok s = Ok (s, []) in
  if input = "-" then
    match stdin_text () with
    | Error ds -> Error ds
    | Ok bytes -> (
        match base with
        | None -> ok (alone bytes)
        | Some b when is_url b -> Result.map (fun s -> (s, [])) (I.url_site ?origin ~bytes b)
        | Some dir when Sys.file_exists dir && Sys.is_directory dir ->
            Result.map
              (fun s -> (s, []))
              (F.page_bytes ?origin ~name:"stdin" ~path:(Filename.concat dir "index.html") bytes)
        | Some b ->
            fail
              (b ^ " is neither a URL nor a folder.")
              "Give --base the URL the page is served at, or the folder its files are in.")
  else if base <> None then
    fail "--base only applies to - (stdin)." "Remove --base; a file or URL resolves its own links."
  else if is_url input then
    if sitemap_like input then
      match fetch_text input with
      | Ok xml when Text.contains xml "<urlset" || is_index xml ->
          sitemap_pages ?origin ~fetch_text xml
      | Ok _ -> Result.map (fun s -> (s, [])) (I.url_site ?origin input)
      | Error e -> fail (Printf.sprintf "%s did not answer: %s." input e) "Check the URL."
    else Result.map (fun s -> (s, [])) (I.url_site ?origin input)
  else if not (Sys.file_exists input) then
    fail (input ^ " does not exist.") "Name an .html file, a folder of them, a URL, or - for stdin."
  else if Sys.is_directory input then Result.map (fun s -> (s, [])) (F.folder ?origin input)
  else if is_page input then Result.map (fun s -> (s, [])) (F.page_file ?origin input)
  else if ext input = ".xml" then
    match Fs.read input with
    | Some xml when Text.contains xml "<urlset" || is_index xml ->
        sitemap_pages ?origin ~fetch_text xml
    | _ -> fail (input ^ " is not a sitemap.") "Name a sitemap.xml, an .html file or a folder."
  else
    fail (input ^ " is not an HTML page.")
      "Name an .html file, a folder of them, a URL, or - for stdin."

(* ── Texts ── *)

type kind = Markdown | Plain | Html
type text = { name : string; kind : kind; body : string }

let kind_of name body =
  match ext name with
  | ".md" | ".markdown" | ".mdx" -> Markdown
  | ".html" | ".htm" | ".xhtml" -> Html
  | ".txt" | "" ->
      if name = "stdin" && Text.contains (String.lowercase_ascii body) "<html" then Html else Plain
  | _ -> Plain

let text_file name =
  if not (Sys.file_exists name) then
    fail (name ^ " does not exist.") "Name a Markdown, text or HTML file, a URL, or - for stdin."
  else if Sys.is_directory name then
    fail (name ^ " is a folder.") "Name the files in it (lfm tools slop docs/*.md)."
  else if F.size name > F.limits.per_file then
    fail (name ^ " is larger than the 8 MiB lfm reads per file.") "Split it into smaller files."
  else
    match Fs.read name with
    | Some body -> Ok { name; kind = kind_of name body; body }
    | None -> fail (name ^ " cannot be read.") "Check its permissions."

let texts inputs =
  let one input =
    if input = "-" then
      Result.map (fun body -> { name = "stdin"; kind = kind_of "stdin" body; body }) (stdin_text ())
    else if is_url input then
      match fetch_text input with
      | Ok body -> Ok { name = input; kind = Html; body }
      | Error e -> fail (Printf.sprintf "%s did not answer: %s." input e) "Check the URL."
    else text_file input
  in
  let results = List.map one inputs in
  let errors = List.concat_map (function Error ds -> ds | Ok _ -> []) results in
  (List.filter_map Result.to_option results, errors)

(* ── Tests ── *)

let%test "sitemaps: every loc, unescaped, CDATA unwrapped; an index is told apart" =
  locs
    "<urlset><url><loc> https://x.dev/a?b=1&amp;c=2 \
     </loc></url><url><loc><![CDATA[https://x.dev/b]]></loc></url><url><loc></loc></url></urlset>"
  = [ "https://x.dev/a?b=1&c=2"; "https://x.dev/b" ]
  && is_index "<sitemapindex><sitemap><loc>https://x.dev/s1.xml</loc></sitemap></sitemapindex>"
  && not (is_index "<urlset></urlset>")

let%test "a page is read with what it loads, and what did not load is said" =
  Lfm_testkit.with_temp_dir "lfm-tools-input" (fun dir ->
      let write f s =
        Fs.mkdir_p (Filename.dirname (Filename.concat dir f));
        Out_channel.with_open_bin (Filename.concat dir f) (fun oc -> output_string oc s)
      in
      write "site/assets/a.css" "p{color:red}";
      write "site/blog/post/index.html"
        "<!doctype html><link rel=stylesheet href=/assets/a.css><link rel=stylesheet \
         href=/assets/gone.css><script src=app.js></script><p>x";
      match pages (Filename.concat dir "site/blog/post/index.html") with
      | Ok (site, notes) -> (
          (* The root is found where the root-relative links resolve: site/, not site/blog/post/. *)
          List.exists
            (fun (f : Lfm_native.Style.file) -> String.ends_with ~suffix:"/assets/a.css" f.url)
            site.styles
          &&
          match notes with
          | [ n ] -> Text.contains n "gone.css did not load (and 1 more)"
          | _ -> false)
      | Error _ -> false)

let%test "wrong inputs say what to give instead" =
  let says input part =
    match pages input with Error [ d ] -> Text.contains d.message part | _ -> false
  in
  says "no-such-page.html" "does not exist"
  && Lfm_testkit.with_temp_dir "lfm-tools-input" (fun dir ->
      let f = Filename.concat dir "notes.md" in
      Out_channel.with_open_bin f (fun oc -> output_string oc "# Notes");
      says f "is not an HTML page")

let%test "a page's template is named as one, with where its built page is" =
  let dir = Filename.temp_dir "lfm-input" "" in
  let f = Filename.concat dir "page.html" in
  Out_channel.with_open_bin (Filename.concat dir "lfm.json") (fun oc -> output_string oc "{}");
  Out_channel.with_open_bin f (fun oc -> output_string oc "<p>x");
  let ok =
    match template f with
    | [ n ] -> Text.contains n "the page's template" && Text.contains n "output/index.html"
    | _ -> false
  in
  Fs.rm_rf dir;
  ok && template "elsewhere/index.html" = []
