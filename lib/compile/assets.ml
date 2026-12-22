(* The assemble stage's CSS, JS and referenced files (6.1, 6.2): templates rendered per page in
   parallel, one Lightning CSS call, one esbuild call, the media pass, then each page's CSS and JS
   placed inline or as files by the bundling mode. *)
open Lfm_base
module H = Lfm_html.Html
module V = Lfm_tmpl.Value
module N = Lfm_native

type page_in = {
  page : Lfm_site.Discover.page;
  config_dirs : string -> string list;
  html : H.node list;
  value : V.t;
  used : string list;
}

type result = {
  pages : (string * H.node list) list;
  files : Output.t list;
  shipped : (string * Lfm_check.Page.shipped) list;
  made : (string * Lfm_native.Provenance.t) list;
      (** Where each image says it comes from, by its path in the output or its [data:] URL. *)
  previews : (string * string) list;
  findings : Diagnostic.t list;
  images : Media.stats;
}

(* Every occurrence of each placeholder replaced, in one pass over the code. *)
let replace_all pairs code =
  if pairs = [] then code
  else
    let first = Array.make 256 false in
    List.iter (fun (p, _) -> if p <> "" then first.(Char.code p.[0]) <- true) pairs;
    let n = String.length code in
    let at i p =
      let m = String.length p in
      m > 0
      && i + m <= n
      &&
      let rec eq k = k = m || (code.[i + k] = p.[k] && eq (k + 1)) in
      eq 0
    in
    let b = Buffer.create (n + 256) in
    let rec go i last =
      if i >= n then Buffer.add_substring b code last (n - last)
      else if first.(Char.code code.[i]) then
        match List.find_opt (fun (p, _) -> at i p) pairs with
        | Some (p, r) ->
            Buffer.add_substring b code last (i - last);
            Buffer.add_string b r;
            go (i + String.length p) (i + String.length p)
        | None -> go (i + 1) last
      else go (i + 1) last
    in
    go 0 0;
    Buffer.contents b

let hash s = String.sub (Digest.to_hex (Digest.string s)) 0 10

(* A finding at an engine's position; a position it does not know (0) means the whole file. *)
let at_line rule (e : N.problem) message fix =
  let line = if e.line > 0 then Some e.line else None in
  Rule.at rule ?line ~column:e.column e.file message ~fix

let slug path =
  if path = "/" then "home"
  else String.concat "-" (List.filter (( <> ) "") (String.split_on_char '/' path))

(* Inlined code cannot end its element early: "</script" (any case) becomes "<\/script", which JS and
   CSS read the same. In a script, "<!--" also becomes "\x3C!--": it would put the HTML parser in a
   state where the closing tag lfm writes no longer closes the element. *)
let safe_inline ~tag s =
  let close = "</" ^ tag in
  let n = String.length s in
  let script = tag = "script" in
  if not (String.contains s '<') then s
  else
    let b = Buffer.create (n + 16) in
    let rec go i last =
      match String.index_from_opt s i '<' with
      | Some j when Lfm_base.Text.at_ci s j close ->
          Buffer.add_substring b s last (j - last);
          Buffer.add_string b "<\\/";
          go (j + 2) (j + 2)
      | Some j when script && Lfm_base.Text.at s j "<!--" ->
          Buffer.add_substring b s last (j - last);
          Buffer.add_string b "\\x3C";
          go (j + 1) (j + 1)
      | Some j -> go (j + 1) last
      | None -> Buffer.add_substring b s last (n - last)
    in
    go 0 0;
    Buffer.contents b

let%test "inlined code cannot close or confuse its element" =
  safe_inline ~tag:"script" "a='</SCRIPT>';b='<!--<script>'"
  = "a='<\\/SCRIPT>';b='\\x3C!--<script>'"
  && safe_inline ~tag:"style" "a{b:'</style>'}" = "a{b:'<\\/style>'}"
  && safe_inline ~tag:"style" "/*<!--*/" = "/*<!--*/"

let el name attrs children = H.el ~attrs name children

(* A CSS or JS template: structured, checked and rendered, telling [note] each config field it reads. *)
let template ~note ~file ~lang ~vars ~globals ~site src =
  match Result.bind (Lfm_tmpl.Parser.parse ~file src) (Lfm_tmpl.Structure.build_raw ~lang) with
  | Error d -> Error [ d ]
  | Ok parts -> (
      List.iter note (Lfm_tmpl.Check.fields_raw parts);
      match Lfm_tmpl.Check.raw ~file ~vars ~lang parts with
      | _ :: _ as ds -> Error ds
      | [] -> (
          let env = Lfm_tmpl.Render.make_env ~globals ~site () in
          match Lfm_tmpl.Render.raw env ~file ~lang parts with
          | Ok s -> Ok s
          | Error d -> Error [ d ]))

(* Whose a stylesheet is: a component's (shared by the pages that render it) or a page's own. *)
type owner = Component of string | Page of string

(* Something placed in a page: a stylesheet or the page's script with the chunks it imports. *)
type kind =
  | Style of string  (** its file name *)
  | Script of string * string list  (** output, the chunks and assets it loads *)

type item = { shared : bool; code : string; kind : kind }

(* One stage for the entire split bundle. The resolver asks Fs for directory
   entries, config files and transitive imports while actually resolving them. *)
let bundles = Stage.create ()

(* esbuild splits chunks across entries. Keep the whole answer together. Besides the files it
   loaded, a new sibling can win extension resolution, and a package manifest can redirect it. *)
let bundle ~splitting ~public ~outdir ~root ~modules entries =
  let keep = function Ok (r : N.Js.result) -> r.errors = [] | Error _ -> false in
  Stage.get ~keep bundles root (splitting, public, outdir, modules, entries) @@ fun () ->
  N.Js.bundle ~minify:true ~splitting ~public ~outdir ~root ~modules entries

(* ── Assembly, stage by stage: each stage returns its findings ── *)

(* Components' CSS or JS templates, rendered with [site]. *)
let component = Stage.create ()

let component_sources ~note ~site ~site_shape ~comp_dir used ext ~lang =
  List.fold_left
    (fun (ok, found) name ->
      let file = Filename.concat (comp_dir name) (name ^ ext) in
      let result, fields =
        Stage.get component file site @@ fun () ->
        let fields = ref [] in
        let note f = fields := f :: !fields in
        let result =
          Option.map
            (template ~note ~file ~lang
               ~vars:[ ("site", site_shape) ]
               ~globals:[ ("site", site) ]
               ~site)
            (Fs.read file)
        in
        (result, List.rev !fields)
      in
      List.iter note fields;
      match result with
      | None -> (ok, found)
      | Some answer -> (
          match answer with
          | Ok code -> (ok @ [ (name, file, code) ], found)
          | Error ds -> (ok, List.rev_append ds found)))
    ([], []) used

(* Each page's own page.css and script entry, rendered with [page] and [site]: (page, css, js, the
   fields read, findings). *)
let sources = Stage.create ()

let page_sources ~par ~site ~site_shape pages =
  Lfm_par.map par
    (fun p ->
      let css, js, fields, found =
        Stage.get sources p.page.dir (site, p.value) @@ fun () ->
        let fields = ref [] and found = ref [] in
        let render ~file ~lang src =
          match
            template
              ~note:(fun f -> fields := f :: !fields)
              ~file ~lang
              ~vars:[ ("page", Lfm_tmpl.Check.shape_of p.value); ("site", site_shape) ]
              ~globals:[ ("page", p.value); ("site", site) ]
              ~site src
          with
          | Ok code -> Some code
          | Error ds ->
              found := List.rev_append ds !found;
              None
        in
        let css =
          let file = Filename.concat p.page.dir "page.css" in
          Option.bind (Fs.read file) (fun src ->
              Option.map (fun code -> (file, code)) (render ~file ~lang:Css src))
        in
        let js =
          let scripts =
            List.filter_map
              (fun (f, loader) ->
                let file = Filename.concat p.page.dir f in
                Option.map (fun s -> (file, loader, s)) (Fs.read file))
              [
                ("page.js", N.Js.Js);
                ("page.jsx", N.Js.Jsx);
                ("page.ts", N.Js.Ts);
                ("page.tsx", N.Js.Tsx);
              ]
          in
          match scripts with
          | [] -> None
          | [ (file, loader, src) ] ->
              Option.map (fun code -> (file, loader, code)) (render ~file ~lang:Js src)
          | _ ->
              found :=
                Rule.at Compile_rules.js p.page.dir
                  "The page has more than one script entry (page.js, page.jsx, page.ts, page.tsx)."
                  ~fix:"Keep one; import the others from it."
                :: !found;
              None
        in
        (css, js, List.rev !fields, List.rev !found)
      in
      (p, css, js, fields, found))
    pages

(* One Lightning CSS call; each answer comes back under its sheet's owner. *)
let stylesheets = Stage.create ()

let css_batch ~bounds sheets =
  let boundary = try Fs.realpath bounds with Unix.Unix_error _ -> bounds in
  let make missing =
    Prof.count "sheets bundled" (List.length missing);
    Result.map (List.map snd) (N.Css.bundle ~minify:true ~root:bounds missing)
  in
  let record (r : N.Css.result) =
    List.iter
      (fun file ->
        match Fs.realpath file with
        | real when not (Fs.is_under ~dir:boundary real) -> ()
        | _ | (exception Unix.Unix_error _) -> ignore (Fs.stamp file))
      r.inputs
  in
  Stage.batch stylesheets ~make ~record
    ~key:(fun (_, (sheet : N.Css.sheet)) -> (sheet.path, (boundary, sheet.code)))
    sheets
  |> Result.map (List.combine (List.map fst sheets))

let bundle_css ~bounds comp_css per_page =
  let sheets =
    List.map (fun (n, file, code) -> (Component n, { N.Css.path = file; code })) comp_css
    @ List.filter_map
        (fun (p, css, _, _, _) ->
          Option.map (fun (file, code) -> (Page p.page.path, { N.Css.path = file; code })) css)
        per_page
  in
  match Prof.stage "  css" (fun () -> css_batch ~bounds sheets) with
  | Error e ->
      ( [],
        [
          Rule.report Compile_rules.engine e
            ~fix:"Report this to lfm with the stylesheet that caused it.";
        ] )
  | Ok css ->
      ( css,
        List.concat_map
          (fun (_, (r : N.Css.result)) ->
            List.map
              (fun e -> at_line Compile_rules.css e e.message "Fix the CSS at this line.")
              r.errors
            @ List.map
                (fun (e : N.problem) ->
                  at_line Compile_rules.css_dropped e
                    (e.message ^ "; browsers ignore this part of the stylesheet.")
                    "Fix the CSS here; the rules after a broken selector are lost too.")
                r.warnings)
          css )

(* An SVG template (5.5): a page's sees [page] and [site], any other [site] alone. *)
let svg_renderer ~note ~site ~site_shape pages =
  let page_by_path = Hashtbl.create 64 in
  List.iter (fun p -> Hashtbl.replace page_by_path p.page.path p) pages;
  fun ~owner ~file ->
    match Fs.read file with
    | None ->
        Error
          [ Rule.at Compile_rules.missing file "The SVG cannot be read." ~fix:"Check the file." ]
    | Some src -> (
        let page_v =
          Option.bind owner (Hashtbl.find_opt page_by_path)
          |> Option.fold ~none:(V.Map []) ~some:(fun p -> p.value)
        in
        match Result.bind (Lfm_tmpl.Parser.parse ~file src) Lfm_tmpl.Structure.build with
        | Error d -> Error [ d ]
        | Ok nodes -> (
            List.iter note (Lfm_tmpl.Check.fields nodes);
            match Lfm_tmpl.Check.page ~file ~page:page_v ~site:site_shape ~components:[] nodes with
            | _ :: _ as ds -> Error ds
            | [] -> (
                let globals =
                  match owner with
                  | Some _ -> [ ("page", page_v); ("site", site) ]
                  | None -> [ ("site", site) ]
                in
                let env = Lfm_tmpl.Render.make_env ~globals ~site () in
                match Lfm_tmpl.Render.render env ~file nodes with
                | Ok html -> Ok (H.to_string html)
                | Error d -> Error [ d ])))

(* Each sheet's final code, by owner: its url() placeholders replaced. A sheet with errors does not
   ship. *)
let sheets = Stage.create ()

let sheet_codes css (media_css : (string * string) list) =
  let urls = Hashtbl.create 64 in
  List.iter (fun (k, v) -> Hashtbl.replace urls k v) media_css;
  let sheet_code = Hashtbl.create 64 in
  List.iter
    (fun (owner, (r : N.Css.result)) ->
      if r.errors = [] then
        let mine =
          List.filter_map
            (fun (u : N.Css.url) ->
              Option.map (fun x -> (u.placeholder, x)) (Hashtbl.find_opt urls u.placeholder))
            r.urls
        in
        let key = match owner with Component name -> "component:" ^ name | Page path -> path in
        let code = Stage.get sheets key (mine, r.code) (fun () -> replace_all mine r.code) in
        Hashtbl.replace sheet_code owner code)
    css;
  sheet_code

let js_entries = Stage.create ()

(* One esbuild call: an entry per page importing its components' scripts and its own. *)
let bundle_js ~mode ~asset_url ~outdir ~bounds comp_js per_page =
  let entries =
    List.filter_map
      (fun (p, _, own, _, _) ->
        let path = p.page.path in
        let comps = List.filter (fun (n, _, _) -> List.mem n p.used) comp_js in
        if comps = [] && own = None then None
        else
          let files =
            List.map (fun (_, file, _) -> file) comps
            @ match own with Some (file, _, _) -> [ file ] | None -> []
          in
          Stage.get js_entries path (p.page.dir, files) @@ fun () ->
          (* A JSON string is a JS string literal for any path, non-ASCII included; OCaml's %S
             would write decimal escapes, which a module rejects. *)
          let import file = "import " ^ Json.to_string (`String file) ^ ";" in
          let imports = List.map import files in
          Some
            {
              N.Js.id = path;
              path = Filename.concat (Filename.concat p.page.dir "__lfm") (slug path ^ ".js");
              code = String.concat "\n" imports ^ "\n";
              loader = N.Js.Js;
            })
      per_page
  in
  let modules =
    List.map
      (fun (_, file, code) -> { N.Js.id = file; path = file; code; loader = N.Js.Js })
      comp_js
    @ List.filter_map
        (fun (_, _, js, _, _) ->
          Option.map (fun (file, loader, code) -> { N.Js.id = file; path = file; code; loader }) js)
        per_page
  in
  match
    Prof.stage "  js" (fun () ->
        bundle ~splitting:(mode <> Bundling.Compact)
          ~public:(if mode = Bundling.Compact then "" else asset_url "")
          ~outdir:(Filename.concat outdir Output.assets)
          ~root:bounds ~modules entries)
  with
  | Error e ->
      ( N.Js.empty,
        [
          Rule.report Compile_rules.engine e
            ~fix:"Report this to lfm with the script that caused it.";
        ] )
  | Ok js ->
      (* Each entry already has its page and component sources. The bundler
         reports additional imports for the split bundle as a whole. *)
      if js.inputs <> [] then (
        Stage.depend "js.imports" js.inputs;
        List.iter (fun (e : N.Js.entry) -> Stage.depend e.id [ "js.imports" ]) entries);
      ( js,
        List.map
          (fun e -> at_line Compile_rules.js e e.N.message "Fix the script at this line.")
          js.errors
        @ List.map
            (fun e ->
              at_line Compile_rules.js_warning e e.N.message "Check the script at this line.")
            js.warnings )

(* What placing a page reads, computed once for all of them. *)
type placing = {
  mode : Bundling.mode;
  asset_url : string -> string;
  used_comps : string list;
  comp_users : (string, int) Hashtbl.t;  (** How many pages use each component. *)
  sheet_code : (owner, string) Hashtbl.t;
  js_code : (string, string) Hashtbl.t;  (** Each output's code, by path. *)
  js_entries : (string, string) Hashtbl.t;  (** Each page's entry output, by page path. *)
  js_imports : (string, string list) Hashtbl.t;
  media_html : (string, H.node list) Hashtbl.t;
  site : Lfm_tmpl.Value.t;  (** Only its language is read here: x-default's version. *)
}

let placing ~mode ~asset_url ~used_comps ~sheet_code ~site (js : N.Js.result) (media : Media.result)
    pages =
  let comp_users = Hashtbl.create 16 in
  List.iter
    (fun p ->
      List.iter
        (fun n ->
          Hashtbl.replace comp_users n (1 + Option.value ~default:0 (Hashtbl.find_opt comp_users n)))
        (List.sort_uniq compare p.used))
    pages;
  let table l =
    let t = Hashtbl.create 64 in
    List.iter (fun (k, v) -> Hashtbl.replace t k v) l;
    t
  in
  {
    mode;
    asset_url;
    used_comps;
    comp_users;
    sheet_code;
    js_code = table (List.map (fun (o : N.Js.output) -> (o.path, o.code)) js.outputs);
    js_entries = table js.entries;
    js_imports = table js.imports;
    media_html = table media.pages;
    site =
      (match site with
      | Lfm_tmpl.Value.Map m -> Lfm_tmpl.Value.Map (List.filter (fun (k, _) -> k = "language") m)
      | v -> v);
  }

(* Every output an entry can load, statically or through import(): chunks import chunks, and a
   lazily loaded script is an output of its own. In first-seen order, each once. *)
let reachable pl out =
  let seen = Hashtbl.create 8 in
  let rec go acc o =
    List.fold_left
      (fun acc c ->
        if Hashtbl.mem seen c || c = out then acc
        else (
          Hashtbl.replace seen c ();
          go (c :: acc) c))
      acc
      (Option.value ~default:[] (Hashtbl.find_opt pl.js_imports o))
  in
  List.rev (go [] out)

(* One page placed: its stylesheets and scripts inlined or linked, its files, its findings. *)
let placed_pages = Stage.create ()

let place pl p =
  let files = ref [] and found = ref [] in
  let file name bytes =
    files := (Output.asset name, bytes) :: !files;
    pl.asset_url name
  in
  let styles =
    List.filter_map
      (fun n ->
        if not (List.mem n p.used) then None
        else
          Option.map
            (fun code ->
              {
                shared = Option.value ~default:0 (Hashtbl.find_opt pl.comp_users n) > 1;
                code;
                kind = Style (n ^ "-" ^ hash code ^ ".css");
              })
            (Hashtbl.find_opt pl.sheet_code (Component n)))
      pl.used_comps
    @ Option.to_list
        (Option.map
           (fun code ->
             { shared = false; code; kind = Style (slug p.page.path ^ "-" ^ hash code ^ ".css") })
           (Hashtbl.find_opt pl.sheet_code (Page p.page.path)))
  in
  let scripts =
    match Hashtbl.find_opt pl.js_entries p.page.path with
    | None -> []
    | Some out -> (
        let chunks = reachable pl out in
        match Hashtbl.find_opt pl.js_code out with
        | Some code ->
            (* An image or font a script imports is named by its URL, wherever the script is. *)
            let shared = List.exists (String.ends_with ~suffix:".js") chunks in
            [ { shared; code; kind = Script (out, chunks) } ]
        | None -> [])
  in
  (* A stylesheet or script that compiles to nothing (only comments) ships nothing. *)
  let items = List.filter (fun i -> String.trim i.code <> "") (styles @ scripts) in
  let html =
    Option.value ~default:p.html (Hashtbl.find_opt pl.media_html p.page.path)
    |> Share.fill ~page:p.value
    |> Alternates.fill ~site:pl.site ~page:p.value
    |> Feed.fill ~page:p.value
  in
  (* While the document is above its target, the largest inlined items move out. *)
  let rec settle size inlined =
    match inlined with
    | first :: _ when pl.mode = Dynamic && size > Bundling.document_target ->
        let largest =
          List.fold_left
            (fun m x -> if String.length x.code > String.length m.code then x else m)
            first inlined
        in
        settle (size - String.length largest.code) (List.filter (fun x -> x != largest) inlined)
    | _ -> inlined
  in
  let candidates =
    List.filter
      (fun i -> Bundling.inline pl.mode ~shared:i.shared ~bytes:(String.length i.code))
      items
  in
  let inlined =
    settle
      (H.size html + List.fold_left (fun a i -> a + String.length i.code) 0 candidates)
      candidates
  in
  let node i =
    let inline = List.memq i inlined in
    match i.kind with
    | Style name ->
        `Head
          (if inline then el "style" [] [ H.raw (safe_inline ~tag:"style" i.code) ]
           else H.element "link" [ ("rel", "stylesheet"); ("href", file name i.code) ])
    | Script (out, chunks) ->
        List.iter
          (fun c -> Option.iter (fun cc -> ignore (file c cc)) (Hashtbl.find_opt pl.js_code c))
          chunks;
        `Body
          (if inline then
             el "script" [ ("type", Some "module") ] [ H.raw (safe_inline ~tag:"script" i.code) ]
           else
             el "script"
               [ ("type", Some "module"); ("src", Some (H.escape_text (file out i.code))) ]
               [])
  in
  let nodes = List.map node items in
  let head = List.filter_map (function `Head n -> Some n | `Body _ -> None) nodes in
  let body = List.filter_map (function `Body n -> Some n | `Head _ -> None) nodes in
  let html, head_ok = if head = [] then (html, true) else Refs.append_to "head" head html in
  let html, body_ok = if body = [] then (html, true) else Refs.append_to "body" body html in
  let page_file = Lfm_site.Discover.template p.page in
  if not head_ok then
    found :=
      Rule.at Compile_rules.inject page_file "The page has CSS but no <head> to link it from."
        ~fix:"Give page.html a <head> element."
      :: !found;
  if not body_ok then
    found :=
      Rule.at Compile_rules.inject page_file "The page has JS but no <body> to load it in."
        ~fix:"Give page.html a <body> element."
      :: !found;
  (p.page.path, html, !files, List.rev !found)

let assemble ?(par = Lfm_par.sequential) ~(mode : Bundling.mode) ~root ~outdir ~base ~site
    ~site_shape ~read:note (pages : page_in list) =
  let root = Option.map (fun r -> Fs.absolute r) root and outdir = Fs.absolute outdir in
  let pages =
    List.map (fun p -> { p with page = { p.page with dir = Fs.absolute p.page.dir } }) pages
  in
  let findings = ref [] in
  let add ds = findings := List.rev_append ds !findings in
  let asset_url name = Lfm_site.Url.base_path base ^ Output.asset name in
  (* Nothing outside the site is read for its CSS and JS: the site's root, or a standalone page's
     own folder. *)
  let bounds =
    match (root, pages) with Some r, _ -> r | None, p :: _ -> p.page.dir | None, [] -> outdir
  in
  let comp_dir n = Filename.concat (Filename.concat (Option.value root ~default:"") "_shared") n in
  (* ── Templates: components' CSS and JS see [site]; a page's see [page] and [site] ── *)
  let used_comps = List.sort_uniq compare (List.concat_map (fun p -> p.used) pages) in
  let comp_src ext ~lang =
    if root = None then []
    else
      let ok, found = component_sources ~note ~site ~site_shape ~comp_dir used_comps ext ~lang in
      add (List.rev found);
      ok
  in
  let comp_css, comp_js =
    Prof.stage "  comp templates" (fun () -> (comp_src ".css" ~lang:Css, comp_src ".js" ~lang:Js))
  in
  let per_page =
    Prof.stage "  page templates" (fun () -> page_sources ~par ~site ~site_shape pages)
  in
  List.iter
    (fun (_, _, _, fields, found) ->
      List.iter note fields;
      add found)
    per_page;
  let css, css_found = bundle_css ~bounds comp_css per_page in
  add css_found;
  (* ── Files the pages and stylesheets reference: one probe and one encode call; the scripts'
     bundle, which reads none of them, beside it ── *)
  let media, (js, js_found) =
    Lfm_par.both par
      (fun () ->
        Prof.stage "  media" @@ fun () ->
        Media.run ~par ~mode
          ~root:
            (match (root, pages) with
            | Some r, _ -> r
            | None, p :: _ -> p.page.dir
            | None, [] -> Sys.getcwd ())
          ~outdir ~site:base ~model:site ~note
          ~render_svg:(fun ~note -> svg_renderer ~note ~site ~site_shape pages)
          ~comp_dir
          (List.map
             (fun p ->
               {
                 Media.path = p.page.path;
                 dir = p.page.dir;
                 html = p.html;
                 config_dirs = p.config_dirs;
               })
             pages)
          (List.concat_map (fun (_, (r : N.Css.result)) -> r.urls) css))
      (fun () -> bundle_js ~mode ~asset_url ~outdir ~bounds comp_js per_page)
  in
  add media.findings;
  let sheet_code = sheet_codes css media.css in
  add js_found;
  (* ── Placement: per page, in parallel; everything it reads is computed before ── *)
  let pl = placing ~mode ~asset_url ~used_comps ~sheet_code ~site js media pages in
  let placed =
    Prof.stage "  place" @@ fun () ->
    Lfm_par.map par
      (fun p ->
        let sheets =
          List.filter_map
            (fun name ->
              if List.mem name p.used then
                Some
                  ( name,
                    Hashtbl.find_opt pl.comp_users name,
                    Hashtbl.find_opt sheet_code (Component name) )
              else None)
            used_comps
        in
        let scripts =
          Option.map
            (fun path ->
              List.map (fun f -> (f, Hashtbl.find_opt pl.js_code f)) (path :: reachable pl path))
            (Hashtbl.find_opt pl.js_entries p.page.path)
        in
        let input =
          ( base,
            mode,
            Hashtbl.find_opt pl.media_html p.page.path,
            p.value,
            sheets,
            Hashtbl.find_opt sheet_code (Page p.page.path),
            scripts,
            pl.site )
        in
        Stage.get placed_pages p.page.path input (fun () -> place pl p))
      pages
  in
  let files = Hashtbl.create 64 in
  List.iter
    (fun (_, _, mine, found) ->
      List.iter (fun (k, v) -> Hashtbl.replace files k v) mine;
      add found)
    placed;
  {
    pages = List.map (fun (path, html, _, _) -> (path, html)) placed;
    files =
      Hashtbl.fold (fun k v acc -> { Output.path = k; body = Bytes v } :: acc) files media.files
      |> List.sort compare;
    findings = List.rev !findings;
    images = media.stats;
    shipped = media.shipped;
    made = media.made;
    previews = media.previews;
  }

let%test "inline code never closes its element, in any case" =
  safe_inline ~tag:"script" "a</script>b</SCRIPT >c<d" = "a<\\/script>b<\\/SCRIPT >c<d"
  && safe_inline ~tag:"style" "no tags" = "no tags"
