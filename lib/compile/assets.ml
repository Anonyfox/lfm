open Lfm_base
module H = Lfm_tmpl.Html
module V = Lfm_tmpl.Value

type mode = Dynamic | Compact | Efficient

let mode_of (c : Lfm_site.Config.t option) =
  match Option.bind c (fun c -> Lfm_site.Config.get c [ "assets" ]) with
  | Some { value = String "compact"; _ } -> Compact
  | Some { value = String "efficient"; _ } -> Efficient
  | _ -> Dynamic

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
  findings : Diagnostic.t list;
  cache : string * string list;
  encoded : int * float;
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

let inline_limit = 24 * 1024 (* per item, raw *)
let document_target = 256 * 1024
let read f = try Some (In_channel.with_open_bin f In_channel.input_all) with Sys_error _ -> None
let hash s = String.sub (Digest.to_hex (Digest.string s)) 0 10

let finding ?(severity = Severity.Error) rule file line column message fix : Diagnostic.t =
  let cwd = Sys.getcwd () ^ "/" in
  let file =
    if String.length file > String.length cwd && String.sub file 0 (String.length cwd) = cwd then
      String.sub file (String.length cwd) (String.length file - String.length cwd)
    else file
  in
  {
    rule = Rule_id.v rule;
    severity;
    location = Some { file; line = max 1 line; column = max 1 column };
    message;
    fix;
  }

let slug path =
  if path = "/" then "home"
  else String.concat "-" (List.filter (( <> ) "") (String.split_on_char '/' path))

(* A CSS or JS template, structured, checked and rendered; [None] with findings when it fails. *)
let template ~read:note ~file ~js ~vars ~globals ~site src =
  match Result.bind (Lfm_tmpl.Parser.parse ~file src) (Lfm_tmpl.Structure.build_raw ~js) with
  | Error d -> Error [ d ]
  | Ok parts -> (
      List.iter note (Lfm_tmpl.Check.fields_raw parts);
      match Lfm_tmpl.Check.raw ~file ~vars ~components:[] ~css:(not js) parts with
      | _ :: _ as ds -> Error ds
      | [] -> (
          let env =
            { Lfm_tmpl.Render.globals; components = []; site; record = ignore; origin = "" }
          in
          match Lfm_tmpl.Render.raw env ~file ~js parts with Ok s -> Ok s | Error d -> Error [ d ]))

(* Inline code can never close its own element. *)
let safe_inline ~tag s =
  let close = "</" ^ tag in
  let n = String.length s and m = String.length close in
  let b = Buffer.create n in
  let i = ref 0 in
  while !i < n do
    if !i + m <= n && String.lowercase_ascii (String.sub s !i m) = close then (
      Buffer.add_string b ("<\\/" ^ tag);
      i := !i + m)
    else (
      Buffer.add_char b s.[!i];
      incr i)
  done;
  Buffer.contents b

let el name attrs children = H.Element { name; attrs; children; self_closing = false }
let append_to = Refs.append_to

(* esbuild and Lightning CSS need absolute paths; findings show them relative again. *)
let absolute = Refs.absolute

let assemble ?(par = Lfm_par.sequential) ~mode ~root ~outdir ~base_path ~site_url ~site ~site_shape
    ~read:note (pages : page_in list) =
  let root = Option.map absolute root and outdir = absolute outdir in
  let pages =
    List.map (fun p -> { p with page = { p.page with dir = absolute p.page.dir } }) pages
  in
  let tpl = template ~read:note in
  let findings = ref [] in
  let add ds = findings := !findings @ ds in
  let asset_url name = base_path ^ "_assets/" ^ name in
  (* ── Sources ── *)
  let used_comps = List.sort_uniq compare (List.concat_map (fun p -> p.used) pages) in
  let comp_file name ext =
    Option.map
      (fun r -> Filename.concat (Filename.concat (Filename.concat r "_shared") name) (name ^ ext))
      root
  in
  let site_vars = [ ("site", site_shape) ] in
  let comp_src ext ~js =
    List.filter_map
      (fun name ->
        match comp_file name ext with
        | Some file -> (
            match read file with
            | None -> None
            | Some src -> (
                match tpl ~file ~js ~vars:site_vars ~globals:[ ("site", site) ] ~site src with
                | Ok code -> Some (name, file, code)
                | Error ds ->
                    add ds;
                    None))
        | None -> None)
      used_comps
  in
  let comp_css, comp_js =
    Prof.stage "  comp templates" (fun () -> (comp_src ".css" ~js:false, comp_src ".js" ~js:true))
  in
  let page_vars p = [ ("page", Lfm_tmpl.Check.shape_of p.value); ("site", site_shape) ] in
  (* A page's own CSS and JS templates, per page in parallel: each collects the fields it reads and
     its findings, merged after. *)
  let per_page =
    Prof.stage "  page templates" @@ fun () ->
    Lfm_par.map par
      (fun p ->
        let fields = ref [] and found = ref [] in
        let add ds = found := !found @ ds in
        let template = template ~read:(fun f -> fields := f :: !fields) in
        let css =
          let file = Filename.concat p.page.dir "page.css" in
          Option.bind (read file) (fun src ->
              match
                template ~file ~js:false ~vars:(page_vars p)
                  ~globals:[ ("page", p.value); ("site", site) ]
                  ~site src
              with
              | Ok code -> Some (p.page.path, file, code)
              | Error ds ->
                  add ds;
                  None)
        in
        let js =
          let found =
            List.filter_map
              (fun (f, l) ->
                let file = Filename.concat p.page.dir f in
                Option.map (fun s -> (file, l, s)) (read file))
              [ ("page.js", "js"); ("page.ts", "ts"); ("page.tsx", "tsx") ]
          in
          match found with
          | [] -> None
          | _ :: _ :: _ ->
              add
                [
                  finding "assets.js" p.page.dir 1 1
                    "The page has more than one script entry (page.js, page.ts, page.tsx)."
                    "Keep one; import the others from it.";
                ];
              None
          | [ (file, loader, src) ] -> (
              match
                template ~file ~js:true ~vars:(page_vars p)
                  ~globals:[ ("page", p.value); ("site", site) ]
                  ~site src
              with
              | Ok code -> Some (p.page.path, (file, loader, code))
              | Error ds ->
                  add ds;
                  None)
        in
        (css, js, !fields, !found))
      pages
  in
  List.iter
    (fun (_, _, fields, found) ->
      List.iter note (List.rev fields);
      add found)
    per_page;
  let page_css = List.filter_map (fun (c, _, _, _) -> c) per_page in
  let page_js = List.filter_map (fun (_, j, _, _) -> j) per_page in
  (* ── CSS: one Lightning CSS call ── *)
  let sheets =
    List.map (fun (n, file, code) -> { Lfm_native.Css.id = "c:" ^ n; path = file; code }) comp_css
    @ List.map
        (fun (path, file, code) -> { Lfm_native.Css.id = "p:" ^ path; path = file; code })
        page_css
  in
  let css = Prof.stage "  css" (fun () -> Lfm_native.Css.bundle ~minify:true sheets) in
  List.iter
    (fun (r : Lfm_native.Css.result) ->
      add
        (List.map
           (fun (e : Lfm_native.problem) ->
             finding "assets.css" e.file e.line e.column e.message "Fix the CSS at this line.")
           r.errors);
      add
        (List.map
           (fun (e : Lfm_native.problem) ->
             finding ~severity:Severity.Warning "assets.css-dropped" e.file e.line e.column
               (e.message ^ "; browsers ignore this part of the stylesheet.")
               "Fix the CSS here; the rules after a broken selector are lost too.")
           r.warnings))
    css;
  (* An SVG template (5.5): a page's sees [page] and [site], any other [site] alone. *)
  let render_svg ~owner ~file =
    match read file with
    | None ->
        Error [ finding "assets.missing" file 1 1 "The SVG cannot be read." "Check the file." ]
    | Some src -> (
        let page_v =
          match owner with
          | Some path -> (
              match List.find_opt (fun p -> p.page.path = path) pages with
              | Some p -> p.value
              | None -> V.Map [])
          | None -> V.Map []
        in
        match Result.bind (Lfm_tmpl.Parser.parse ~file src) Lfm_tmpl.Structure.build with
        | Error d -> Error [ d ]
        | Ok nodes -> (
            List.iter note (Lfm_tmpl.Check.fields nodes);
            match Lfm_tmpl.Check.page ~file ~page:page_v ~site:site_shape ~components:[] nodes with
            | _ :: _ as ds -> Error ds
            | [] -> (
                let env =
                  {
                    Lfm_tmpl.Render.globals =
                      (match owner with
                      | Some _ -> [ ("page", page_v); ("site", site) ]
                      | None -> [ ("site", site) ]);
                    components = [];
                    site;
                    record = ignore;
                    origin = "";
                  }
                in
                match Lfm_tmpl.Render.render env ~file nodes with
                | Ok html -> Ok (H.to_string html)
                | Error d -> Error [ d ])))
  in
  (* ── Files the pages and stylesheets reference: one probe and one encode call (6.2) ── *)
  let media =
    Prof.stage "  media" @@ fun () ->
    Media.run ~par
      ~mode:(match mode with Dynamic -> `Dynamic | Compact -> `Compact | Efficient -> `Efficient)
      ~root:
        (match (root, pages) with
        | Some r, _ -> r
        | None, p :: _ -> p.page.dir
        | None, [] -> Sys.getcwd ())
      ~outdir ~base_path ~site_url ~render_svg
      ~comp_dir:(fun n ->
        Filename.concat (Filename.concat (Option.value root ~default:"") "_shared") n)
      (List.map
         (fun p ->
           {
             Media.path = p.page.path;
             dir = p.page.dir;
             html = p.html;
             config_dirs = p.config_dirs;
           })
         pages)
      (List.concat_map
         (fun (r : Lfm_native.Css.result) -> List.map (fun u -> (r.id, u)) r.urls)
         css)
  in
  add media.findings;
  let css_of id =
    List.find_map
      (fun (r : Lfm_native.Css.result) ->
        if r.id = id && r.errors = [] then
          let mine =
            List.filter_map
              (fun (u : Lfm_native.Css.url) ->
                List.assoc_opt u.placeholder media.css |> Option.map (fun x -> (u.placeholder, x)))
              r.urls
          in
          Some (replace_all mine r.code)
        else None)
      css
  in
  (* ── JS: one esbuild call ── *)
  let comp_js_path n = Option.get (comp_file n ".js") in
  let entries =
    List.filter_map
      (fun p ->
        let comps =
          List.filter
            (fun n -> List.exists (fun (c, _, _) -> c = n) comp_js)
            (List.sort compare p.used)
        in
        let own = List.assoc_opt p.page.path page_js in
        if comps = [] && own = None then None
        else
          let imports =
            List.map (fun n -> Printf.sprintf "import %S;" (comp_js_path n)) comps
            @
            match own with
            | Some (file, _, _) -> [ Printf.sprintf "import %S;" file ]
            | None -> []
          in
          Some
            {
              Lfm_native.Js.id = p.page.path;
              path = Filename.concat (Filename.concat p.page.dir "__lfm") (slug p.page.path ^ ".js");
              code = String.concat "\n" imports ^ "\n";
              loader = "js";
            })
      pages
  in
  let modules =
    List.map
      (fun (n, file, code) ->
        ignore n;
        { Lfm_native.Js.id = file; path = file; code; loader = "js" })
      comp_js
    @ List.map
        (fun (_, (file, loader, code)) -> { Lfm_native.Js.id = file; path = file; code; loader })
        page_js
  in
  let js =
    Prof.stage "  js" @@ fun () ->
    Lfm_native.Js.bundle ~minify:true ~splitting:(mode <> Compact)
      ~outdir:(Filename.concat outdir "_assets")
      ~modules entries
  in
  add
    (List.map
       (fun (e : Lfm_native.problem) ->
         finding "assets.js" e.file e.line e.column e.message "Fix the script at this line.")
       js.errors);
  add
    (List.map
       (fun (e : Lfm_native.problem) ->
         finding ~severity:Severity.Warning "assets.warning" e.file e.line e.column e.message
           "Check the script at this line.")
       js.warnings);
  (* ── Placement: per page, in parallel; everything it reads is computed once before. ── *)
  let comp_users = Hashtbl.create 16 in
  List.iter
    (fun p ->
      List.iter
        (fun n ->
          Hashtbl.replace comp_users n (1 + Option.value ~default:0 (Hashtbl.find_opt comp_users n)))
        (List.sort_uniq compare p.used))
    pages;
  let comp_pages n = Option.value ~default:0 (Hashtbl.find_opt comp_users n) in
  let sheet_code = Hashtbl.create 64 in
  List.iter
    (fun (r : Lfm_native.Css.result) ->
      match css_of r.id with Some c -> Hashtbl.replace sheet_code r.id c | None -> ())
    css;
  let css_of id = Hashtbl.find_opt sheet_code id in
  let js_by_path = Hashtbl.create 64 in
  List.iter (fun (o : Lfm_native.Js.output) -> Hashtbl.replace js_by_path o.path o.code) js.outputs;
  let js_code path = Hashtbl.find_opt js_by_path path in
  let placed =
    Prof.stage "  place" @@ fun () ->
    Lfm_par.map par
      (fun p ->
        let mine = ref [] and found = ref [] in
        let file name bytes =
          mine := ("_assets/" ^ name, bytes) :: !mine;
          asset_url name
        in
        let add ds = found := !found @ ds in
        (* Items: (shared, size, as_inline, as_file). *)
        let css_items =
          List.filter_map
            (fun n ->
              Option.map
                (fun code -> (comp_pages n > 1, code, `Css (n ^ "-" ^ hash code ^ ".css")))
                (if List.mem n p.used then css_of ("c:" ^ n) else None))
            used_comps
          @ Option.to_list
              (Option.map
                 (fun code -> (false, code, `Css (slug p.page.path ^ "-" ^ hash code ^ ".css")))
                 (css_of ("p:" ^ p.page.path)))
        in
        let js_items =
          match List.assoc_opt p.page.path js.entries with
          | None -> []
          | Some out -> (
              let chunks = Option.value ~default:[] (List.assoc_opt out js.imports) in
              match js_code out with
              | Some code -> [ (chunks <> [], code, `Js (out, chunks)) ]
              | None -> [])
        in
        let items = css_items @ js_items in
        let inline_ok (shared, code, _) =
          match mode with
          | Compact -> true
          | Efficient -> false
          | Dynamic -> (not shared) && String.length code <= inline_limit
        in
        let page_html =
          Option.value ~default:p.html (List.assoc_opt p.page.path media.pages)
          |> Share.fill ~page:p.value
        in
        (* While the document is above its target, the largest inlined items move out. *)
        let base_size = H.size page_html in
        let rec settle inl =
          let size = base_size + List.fold_left (fun a (_, c, _) -> a + String.length c) 0 inl in
          if mode = Dynamic && size > document_target && inl <> [] then
            let largest =
              List.fold_left
                (fun m x ->
                  let _, c, _ = x and _, d, _ = m in
                  if String.length c > String.length d then x else m)
                (List.hd inl) inl
            in
            settle (List.filter (fun x -> x != largest) inl)
          else inl
        in
        let inline = settle (List.filter inline_ok items) in
        let head_nodes, body_nodes =
          List.fold_left
            (fun (h, b) ((_, code, kind) as item) ->
              let is_inline = List.memq item inline in
              match kind with
              | `Css name ->
                  if is_inline then
                    (h @ [ el "style" [] [ H.Raw (safe_inline ~tag:"style" code) ] ], b)
                  else
                    ( h
                      @ [
                          el "link"
                            [ ("rel", Some "stylesheet"); ("href", Some (file name code)) ]
                            [];
                        ],
                      b )
              | `Js (out, chunks) ->
                  List.iter
                    (fun c -> match js_code c with Some cc -> ignore (file c cc) | None -> ())
                    chunks;
                  if is_inline then
                    ( h,
                      b
                      @ [
                          el "script"
                            [ ("type", Some "module") ]
                            [ H.Raw (safe_inline ~tag:"script" code) ];
                        ] )
                  else
                    ( h,
                      b
                      @ [
                          el "script" [ ("type", Some "module"); ("src", Some (file out code)) ] [];
                        ] ))
            ([], []) items
        in
        let html, head_ok =
          if head_nodes = [] then (page_html, true) else append_to "head" head_nodes page_html
        in
        let html, body_ok =
          if body_nodes = [] then (html, true) else append_to "body" body_nodes html
        in
        let page_file = Filename.concat p.page.dir "page.html" in
        if not head_ok then
          add
            [
              finding "assets.inject" page_file 1 1
                "The page has CSS but no <head> to link it from." "Give page.html a <head> element.";
            ];
        if not body_ok then
          add
            [
              finding "assets.inject" page_file 1 1 "The page has JS but no <body> to load it in."
                "Give page.html a <body> element.";
            ];
        (p.page.path, html, !mine, !found))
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
    findings = !findings;
    cache = (media.cache, media.used);
    encoded = (media.encoded, media.seconds);
  }
