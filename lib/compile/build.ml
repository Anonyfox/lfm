(* A compile in memory (section 6): config and model, every page rendered, the assemble stage, links,
   the schema, and the files that would ship. Nothing touches the output folder here. *)
open Lfm_base
open Lfm_site

type output = Output.t

type config = {
  level : Lfm_base.Rule_id.t -> Lfm_check.Page.level option;
  budget : string -> int option;
  offers : Lfm_check.Page.offer list;
  copy : Lfm_check.Page.copy;
}

type result = {
  pages : int;
  outputs : output list;
  findings : Diagnostic.t list;
  partial : bool;
  configs : (string * config) list;
  briefs : Brief.page list;
  verified : int;
  images : Media.stats;
}

let output_dir : Discover.project -> string = function
  | Standalone p -> Filename.concat p.dir "output"
  | Site { root; _ } -> Filename.concat root "_output"

(* ── Components: each named as a template identifier, parsed, structured, its inputs inferred ── *)

let components root names =
  List.fold_left
    (fun (acc, errs) name ->
      let dir = Filename.concat (Filename.concat root "_shared") name in
      let file = Filename.concat dir (name ^ ".html") in
      match Lfm_tmpl.Check.component_name name with
      | Error (what, fix) -> (acc, Rule.at Compile_rules.component_name dir what ~fix :: errs)
      | Ok () -> (
          match Fs.read file with
          | None ->
              ( acc,
                Rule.at Compile_rules.component_missing file
                  (Printf.sprintf "_shared/%s/ has no %s.html." name name)
                  ~fix:(Printf.sprintf "Add %s.html, or remove the folder." name)
                :: errs )
          | Some src -> (
              match Result.bind (Lfm_tmpl.Parser.parse ~file src) Lfm_tmpl.Structure.build with
              | Error d -> (acc, d :: errs)
              | Ok nodes -> (
                  match Lfm_tmpl.Check.infer ~name ~file nodes with
                  | Ok c -> (c :: acc, errs)
                  | Error ds -> (acc, List.rev_append ds errs)))))
    ([], []) names

(* ── Config strings: where each was written, and the set an external link must come from ── *)

(* Per page, each config string and the folders of the files that supplied it (5.4); and every string
   in the site's config, the only external links a page may print (section 4). *)
let config_strings (loaded : Model.page_in list) =
  let per_page = Hashtbl.create 64 and declared = Hashtbl.create 256 in
  List.iter
    (fun (l : Model.page_in) ->
      let strings = Hashtbl.create 32 in
      let rec walk (c : Config.t) =
        match c.value with
        | String s ->
            Hashtbl.replace declared s ();
            let d = Filename.dirname c.origin.file in
            let prev = Option.value ~default:[] (Hashtbl.find_opt strings s) in
            if not (List.mem d prev) then Hashtbl.replace strings s (prev @ [ d ])
        | Array l -> List.iter walk l
        | Object l -> List.iter (fun (_, (m : Config.member)) -> walk m.v) l
        | _ -> ()
      in
      walk l.config;
      Hashtbl.replace per_page l.page.path strings)
    loaded;
  let dirs path s =
    match Hashtbl.find_opt per_page path with
    | Some strings -> Option.value ~default:[] (Hashtbl.find_opt strings s)
    | None -> []
  in
  (dirs, Hashtbl.mem declared)

(* ── Rendering one page: the fields it reads, the components it used, its tree or findings ── *)

let render_page ~site ~site_shape ~comps (p : Discover.page) page_v =
  let warnings = ref [] in
  let used = ref [] and fields = ref [] and calls = ref None and empty = ref [] in
  let file = Filename.concat p.dir "page.html" in
  let result =
    match Fs.read file with
    | None ->
        Error
          [
            (if Sys.file_exists file then
               Rule.at Compile_rules.page_missing file "page.html cannot be read."
                 ~fix:"Check the file's permissions."
             else
               Rule.at Compile_rules.page_missing file "The page has no page.html."
                 ~fix:"Add page.html, the page's template.");
          ]
    | Some src -> (
        match Result.bind (Lfm_tmpl.Parser.parse ~file src) Lfm_tmpl.Structure.build with
        | Error d -> Error [ d ]
        | Ok nodes -> (
            fields := Lfm_tmpl.Check.fields nodes;
            calls := Some (Lfm_tmpl.Check.calls nodes);
            match
              Lfm_tmpl.Check.page ~file ~page:page_v ~site:site_shape ~components:comps nodes
            with
            | _ :: _ as ds -> Error ds
            | [] -> (
                let env =
                  Lfm_tmpl.Render.make_env
                    ~globals:[ ("page", page_v); ("site", site) ]
                    ~site ~components:comps
                    ~record:(fun n -> if not (List.mem n !used) then used := n :: !used)
                    ~warn:(fun d -> empty := d :: !empty)
                    ()
                in
                match Lfm_tmpl.Render.render env ~file nodes with
                | Ok html -> (
                    (* Structured data from config, into the head (5.7). *)
                    match Jsonld.place env ~file:(Filename.concat p.dir "lfm.json") page_v html with
                    | Ok (html, w) ->
                        (* A component rendered many times warns as often: each once. *)
                        warnings := w @ List.sort_uniq compare !empty;
                        Ok (html, !used)
                    | Error ds -> Error ds)
                | Error d -> Error [ d ])))
  in
  (!fields, !calls, result, !warnings)

(* public/ in each page and _public/ at a site's root, with the folder each ships to. *)
let public_folders : Discover.project -> (string * string) list = function
  | Standalone p -> [ (Filename.concat p.dir "public", "") ]
  | Site { root; pages; _ } ->
      (Filename.concat root "_public", "")
      :: List.map
           (fun (p : Discover.page) ->
             ( Filename.concat p.dir "public",
               if p.path = "/" then "" else String.sub p.path 1 (String.length p.path - 1) ^ "/" ))
           pages

let compile ?(par = Lfm_par.sequential) (project : Discover.project) =
  let pages, comp_names, root, scope =
    match project with
    | Standalone p -> ([ p ], [], None, [ p.path ])
    | Site { pages; components; root; scope } -> (pages, components, Some root, scope)
  in
  let in_scope =
    let t = Hashtbl.create 64 in
    List.iter (fun s -> Hashtbl.replace t s ()) scope;
    fun (p : Discover.page) -> Hashtbl.mem t p.path
  in
  let whole_site = List.length scope = List.length pages in
  let comps, comp_errs = match root with Some r -> components r comp_names | None -> ([], []) in
  let root_cfg, root_errs =
    match Project.root_config project with Ok c -> (c, []) | Error ds -> (None, ds)
  in
  (* ── Config and the page model: every page's, in scope or not (site.pages and links need all) ── *)
  let configs =
    Prof.stage "configs" @@ fun () ->
    Lfm_par.map par
      (fun p ->
        match (root_errs, Project.page_config ~root:root_cfg p) with
        | [], r -> (p, r)
        (* Without its root no page has an effective config: each reports only its own file's
           errors, and the root's are reported once. *)
        | _, Ok _ -> (p, Error [])
        | _, (Error _ as e) -> (p, e))
      pages
  in
  let cfg_errs =
    List.concat_map (fun (_, r) -> match r with Error ds -> ds | Ok _ -> []) configs
  in
  let loaded =
    List.filter_map
      (fun ((page : Discover.page), r) ->
        Result.to_option
          (Result.map (fun (l : Project.loaded) -> ({ Model.page; config = l.effective }, l.own)) r))
      configs
  in
  (* What each page's lfm.json says itself, by path: limits are judged on it. *)
  let own = Hashtbl.create 64 in
  List.iter (fun ((l : Model.page_in), o) -> Hashtbl.replace own l.page.path o) loaded;
  let loaded = List.map fst loaded in
  let model = Prof.stage "model" (fun () -> Model.build ~root:root_cfg loaded) in
  let site_cfg = model.settings and slash = model.slash and base_url = model.base_url in
  let site_shape = Lfm_tmpl.Check.shape_of model.site in
  let config_dirs, declared = config_strings loaded in
  (* ── The brief: the research and concept each page in scope stands on ── *)
  let brief_findings, briefs =
    Prof.stage "brief" (fun () ->
        Brief.check ~today:(Lfm_research.Day.today ()) ~root
          (List.filter_map
             (fun (l : Model.page_in) ->
               if not (in_scope l.page) then None
               else
                 let intensity =
                   match Config.get l.config [ "intensity" ] with
                   | Some { value = String s; _ } -> s
                   | _ -> "restrained"
                 in
                 Some
                   ( l.page,
                     intensity,
                     Lfm_check.Catalogue.levels
                       (Option.map Config.to_json (Config.get l.config [ "rules" ])) ))
             loaded))
  in
  (* ── Render: every page, in parallel; only the scope reports and ships ── *)
  let rendered =
    Prof.stage "render" (fun () ->
        if root_errs <> [] || model.findings <> [] then []
        else
          Lfm_par.map par
            (fun ((p : Discover.page), v) ->
              let fields, calls, r, w = render_page ~site:model.site ~site_shape ~comps p v in
              (p, v, (fields, calls), r, w))
            model.pages)
  in
  let read_fields = Hashtbl.create 128 in
  let note f = Hashtbl.replace read_fields f () in
  List.iter
    (fun (c : Lfm_tmpl.Check.component) -> List.iter note (Lfm_tmpl.Check.fields c.nodes))
    comps;
  List.iter (fun (_, _, (fields, _), _, _) -> List.iter note fields) rendered;
  (* template.unused: when the whole site compiles and every page parsed, a component no page and no
     component calls, in any branch. *)
  let unused_components =
    let calls = List.map (fun (_, _, (_, c), _, _) -> c) rendered in
    if
      rendered = []
      (* Every page of the site rendered, none lost to its config: only then is a component that
         no call reaches unused. *)
      || List.length rendered <> List.length pages
      || (not (List.for_all (fun ((p : Discover.page), _) -> in_scope p) model.pages))
      || List.exists Option.is_none calls
    then []
    else
      let called = Hashtbl.create 32 in
      List.iter (List.iter (fun n -> Hashtbl.replace called n ())) (List.filter_map Fun.id calls);
      List.iter
        (fun (c : Lfm_tmpl.Check.component) ->
          List.iter
            (fun n -> if n <> c.name then Hashtbl.replace called n ())
            (Lfm_tmpl.Check.calls c.nodes))
        comps;
      List.filter_map
        (fun (c : Lfm_tmpl.Check.component) ->
          if Hashtbl.mem called c.name then None
          else
            Some
              (Rule.at Lfm_tmpl.Tmpl_rules.unused c.file
                 (Printf.sprintf "No page or component calls %s." c.name)
                 ~fix:
                   (Printf.sprintf "Call %s(…) where it belongs, or delete _shared/%s/." c.name
                      c.name)))
        comps
  in
  let render_warnings =
    unused_components
    @ List.concat_map
        (fun ((p : Discover.page), _, _, _, w) -> if in_scope p then w else [])
        rendered
  in
  (* ── Assemble: CSS, JS and every referenced file ── *)
  let assets =
    Prof.stage "assets" (fun () ->
        Assets.assemble ~par ~mode:(Bundling.of_config site_cfg) ~root ~outdir:(output_dir project)
          ~base_path:(Url.base_path base_url) ~site_url:base_url ~site:model.site ~site_shape
          ~read:note
          (List.filter_map
             (fun ((p : Discover.page), v, _, r, _) ->
               match r with
               | Ok (html, used) ->
                   Some { Assets.page = p; config_dirs = config_dirs p.path; html; value = v; used }
               | Error _ -> None)
             rendered))
  in
  let assembled = Hashtbl.create 64 in
  List.iter (fun (path, html) -> Hashtbl.replace assembled path html) assets.pages;
  let rendered =
    List.map
      (fun ((p : Discover.page), _, _, r, _) ->
        (p, Result.map (fun _ -> Option.value ~default:[] (Hashtbl.find_opt assembled p.path)) r))
      rendered
  in
  (* ── Links against the page graph ── *)
  let link_pages =
    List.filter_map
      (fun ((p : Discover.page), r) ->
        Result.to_option
          (Result.map
             (fun html ->
               {
                 Links.path = Model.served ~base_url ~slash p.path;
                 file = Filename.concat p.dir "page.html";
                 html;
               })
             r))
      rendered
  in
  let scope_files = Hashtbl.create 64 in
  List.iter
    (fun (p : Discover.page) ->
      if in_scope p then Hashtbl.replace scope_files (Filename.concat p.dir "page.html") ())
    pages;
  let link_findings =
    Prof.stage "links" (fun () ->
        Links.check ~par ~base:base_url ~slash ~declared
          ~unread:
            (* Pages that exist and did not render: a template error, or a config that did not
               load. Their own findings say why. *)
            (let ok = Hashtbl.create 64 in
             List.iter
               (fun ((p : Discover.page), r) -> if Result.is_ok r then Hashtbl.replace ok p.path ())
               rendered;
             List.filter_map
               (fun (p : Discover.page) ->
                 if Hashtbl.mem ok p.path then None else Some (Model.served ~base_url ~slash p.path))
               pages)
          link_pages
        |> List.filter (fun (d : Diagnostic.t) ->
            (* Orphans are a whole-site question; a targeted run reports only its own pages' links. *)
            match d.location with
            | Some l ->
                Hashtbl.mem scope_files l.file
                && (whole_site || d.rule <> Rule.id Compile_rules.links_orphan)
            | None -> true))
  in
  let generated =
    List.filter_map
      (fun (path, body) -> Option.map (fun s -> { Output.path; body = Bytes s }) body)
      [
        ("sitemap.xml", Links.sitemap ~base:base_url link_pages);
        ("robots.txt", Links.robots ~base:base_url);
      ]
  in
  (* ── The schema: types and required keys, limits that only tighten, keys nothing reads ── *)
  let schema =
    Prof.stage "schema" (fun () ->
        let seen = Hashtbl.create 64 in
        List.concat_map
          (fun (l : Model.page_in) ->
            if not (in_scope l.page) then []
            else
              Schema.validate ~site:(root <> None) l.config
              @ (match (root_cfg, Hashtbl.find_opt own l.page.path) with
                | Some r, Some o -> Schema.tighten ~root:r ~own:o ~page:l.config
                | _ -> [])
              @ Schema.unused ~read:(Hashtbl.mem read_fields) l.config)
          loaded
        (* A value shared through lfm-root.json is reported once. *)
        |> List.filter (fun d ->
            let fresh = not (Hashtbl.mem seen d) in
            Hashtbl.replace seen d ();
            fresh))
  in
  let empty =
    match project with
    | Site { root; scope = []; _ } ->
        [
          Rule.at Compile_rules.site_empty root "There are no pages under this folder."
            ~fix:"Create one with lfm init <name> inside the site.";
        ]
    | _ -> []
  in
  (* ── What would ship ── *)
  let shipped =
    Prof.stage "serialise" (fun () ->
        List.filter_map
          (fun ((p : Discover.page), r) ->
            match r with Ok html when in_scope p -> Some (p, html) | _ -> None)
          rendered
        |> Lfm_par.map par (fun ((p : Discover.page), html) ->
            (* Comments never ship; the rules check the tree as it ships. *)
            let html = Lfm_html.Html.without_comments html in
            (p, html, Lfm_html.Html.compact html)))
  in
  (* ── What each page's config sets for the checks, by its template ── *)
  let template (p : Discover.page) = Filename.concat p.dir "page.html" in
  let per_page f =
    let t = Hashtbl.create 64 in
    List.iter
      (fun (l : Model.page_in) -> Option.iter (Hashtbl.replace t (template l.page)) (f l))
      loaded;
    Hashtbl.find_opt t
  in
  let levels =
    per_page (fun l ->
        Some
          (Lfm_check.Catalogue.levels (Option.map Config.to_json (Config.get l.config [ "rules" ]))))
  in
  (* Each page's budgets: counts and sizes the checks hold it to. *)
  let budgets =
    per_page (fun l ->
        match Config.get l.config [ "budgets" ] with
        | Some { value = Object members; _ } ->
            let t = Hashtbl.create 8 in
            List.iter
              (fun (k, (m : Config.member)) ->
                match m.v.value with Int v -> Hashtbl.replace t k v | _ -> ())
              members;
            Some (Hashtbl.find_opt t)
        | _ -> None)
  in
  (* Offers and copy config, read as config: what the root declares is reported once. *)
  let read_all read =
    let found = ref [] in
    let get =
      per_page (fun l ->
          let v, ds = read l.config in
          found := List.rev_append ds !found;
          Some v)
    in
    (get, List.sort_uniq compare !found)
  in
  let offers, offer_findings = read_all Offers.read in
  let copies, copy_findings = read_all Copy_config.read in
  (* Each built page's concept: what concept.fidelity holds it to. The starter page lfm init wrote has
     nothing to hold yet. *)
  let concepts =
    let t = Hashtbl.create 16 in
    List.iter
      (fun (b : Brief.page) ->
        match b.concept with
        | Some s when not b.starter ->
            Hashtbl.replace t
              (Filename.concat b.dir "page.html")
              {
                Lfm_check.Page.colors = s.colors;
                families = s.families;
                imagery = s.imagery;
                use = s.use;
                avoid = s.avoid;
              }
        | _ -> ())
      briefs;
    Hashtbl.find_opt t
  in
  (* Each page's own URL, when the site has one: what its canonical must say. *)
  let urls =
    let t = Hashtbl.create 64 in
    List.iter
      (fun ((p : Discover.page), v) ->
        match v with
        | Lfm_tmpl.Value.Map fields -> (
            match List.assoc_opt "url" fields with
            | Some (Lfm_tmpl.Value.Str u) when String.starts_with ~prefix:"http" u ->
                Hashtbl.replace t (template p) u
            | _ -> ())
        | _ -> ())
      model.pages;
    Hashtbl.find_opt t
  in
  (* What each output page's config sets, for lfm check of this site's output. *)
  let configs =
    List.map
      (fun (l : Model.page_in) ->
        let f = template l.page in
        ( Model.output_file ~slash l.page.path,
          {
            level = Option.value ~default:(fun _ -> None) (levels f);
            budget = Option.value ~default:(fun _ -> None) (budgets f);
            offers = Option.value ~default:[] (offers f);
            copy = Option.value ~default:Lfm_check.Page.no_copy (copies f);
          } ))
      loaded
  in
  (* ── Every file that ships besides the pages: the generated ones, the assets, and public/ and
     _public/ verbatim (a file there may replace a generated default; any other collision is an
     error). Pages are known by their paths here; their bytes come from verify. ── *)
  let files, public_findings =
    let pages = Hashtbl.create 64 in
    List.iter
      (fun ((p : Discover.page), _, _) ->
        Hashtbl.replace pages (Model.output_file ~slash p.path) ())
      shipped;
    let all, findings =
      Public.collect
        ~root:(match project with Standalone p -> p.dir | Site { root; _ } -> root)
        ~folders:(public_folders project)
        (List.map
           (fun path -> { Output.path; body = Bytes "" })
           (List.of_seq (Hashtbl.to_seq_keys pages))
        @ generated @ assets.files)
    in
    (List.filter (fun (o : Output.t) -> not (Hashtbl.mem pages o.path)) all, findings)
  in
  (* ── What pages load, by the absolute URL they load it at; a site without a URL gets a stand-in
     origin, the same for pages and files, so references resolve as they will on the real one ── *)
  let base = if base_url = "" then "https://lfm.invalid" else base_url in
  let served =
    let t = Hashtbl.create 64 in
    List.iter
      (fun ((p : Discover.page), _) ->
        Hashtbl.replace t (template p) (Url.absolute base (Model.served ~base_url ~slash p.path)))
      model.pages;
    Hashtbl.find_opt t
  in
  (* Every text file that ships besides the pages, read once in parallel: the style engine, the
     checks and the secrets scan read the same bytes. Read-only from here, so any domain may ask. *)
  let body =
    let t = Hashtbl.create 64 in
    List.iter
      (fun (path, c) -> Option.iter (Hashtbl.replace t path) c)
      (Lfm_par.map ~light:true par
         (fun (o : Output.t) ->
           (o.path, if Ext.styling o.path || Ext.text o.path then Output.read o.body else None))
         files);
    fun (o : Output.t) ->
      match o.body with
      | Bytes b -> Some b
      | Copy _ | Link _ -> (
          match Hashtbl.find_opt t o.path with Some c -> Some c | None -> Output.read o.body)
  in
  let style_files =
    List.filter_map
      (fun (o : Output.t) ->
        if not (Ext.styling o.path) then None
        else Option.map (fun data -> { Lfm_native.Style.url = base ^ "/" ^ o.path; data }) (body o))
      files
  in
  (* Rules read scripts and stylesheets; stylesheets and fonts are in memory already. *)
  let asset =
    let t = Hashtbl.create 64 in
    List.iter (fun (o : Output.t) -> Hashtbl.replace t (base ^ "/" ^ o.path) o) files;
    List.iter
      (fun (f : Lfm_native.Style.file) ->
        Hashtbl.replace t f.url { Output.path = ""; body = Bytes f.data })
      style_files;
    fun url -> Option.bind (Hashtbl.find_opt t url) body
  in
  (* Every file the pages load, as it ships: its size, and a raster's pixels (from the media stage,
     which probed and encoded them). *)
  let shipped_file =
    let known = Hashtbl.create 64 in
    List.iter (fun (path, f) -> Hashtbl.replace known path f) assets.shipped;
    let t = Hashtbl.create 64 in
    List.iter
      (fun (o : Output.t) ->
        let f =
          match Hashtbl.find_opt known o.path with
          | Some f -> Some f
          | None -> (
              match o.body with
              | Bytes b -> Some { Lfm_check.Page.bytes = String.length b; pixels = None }
              (* Its size when the compile took it: what publish ships, or refuses. *)
              | Copy f | Link f ->
                  Option.map
                    (fun (st : Fs.stamp) -> { Lfm_check.Page.bytes = st.size; pixels = None })
                    f.stamp)
        in
        Option.iter (Hashtbl.replace t (base ^ "/" ^ o.path)) f)
      files;
    Hashtbl.find_opt t
  in
  (* ── Verify: each page's shipped bytes as a browser parses them (the oracle), styled by Blitz at
     every viewport, and checked by the rule catalogue at its config's levels. A page whose inputs are
     unchanged since the last compile in this process answers from memory (Verified) ── *)
  let key =
    (* Files under _assets/ are named by their content, so a page's bytes pin them; any other file a
       stylesheet can load (a public font) joins every key. *)
    let assets_url = base ^ "/" ^ Output.assets ^ "/" in
    let loose =
      Digest.string
        (String.concat "\000"
           (List.concat_map
              (fun (f : Lfm_native.Style.file) ->
                if String.starts_with ~prefix:assets_url f.url then []
                else [ f.url; Digest.string f.data ])
              style_files))
    in
    let config = per_page (fun l -> Some (Json.to_string (Config.to_json l.config))) in
    let today = Lfm_research.Day.to_string (Lfm_research.Day.today ()) in
    fun ((p : Discover.page), tree, _) ->
      let f = template p in
      Digest.to_hex
        (Digest.string
           (String.concat "\000"
              [
                f;
                Option.value ~default:"" (served f);
                Option.value ~default:"" (config f);
                Marshal.to_string (concepts f) [];
                today;
                loose;
                Marshal.to_string tree [];
              ]))
  in
  let keyed = Prof.stage "keys" (fun () -> Lfm_par.map par (fun s -> (s, key s)) shipped) in
  (* The memo's scope: this site, so compiling another in between drops nothing of it. *)
  let site_root = match project with Standalone p -> p.dir | Site { root; _ } -> root in
  let known =
    List.map
      (fun (s, k) ->
        (s, k, Verified.find ~scope:site_root k ~valid:(Verified.valid ~asset ~shipped:shipped_file)))
      keyed
  in
  let fresh =
    Prof.stage "verify" (fun () ->
        Verified.run ~par ~scope:site_root ~base ~files:style_files ~asset ~shipped:shipped_file
          ~page:(fun (r : Oracle.read) styles ~asset ~shipped ->
            let f = r.page.file in
            Lfm_check.Page.v ?at:r.at ?level:(levels f) ?url:(urls f) ?budget:(budgets f)
              ?offers:(offers f) ?copy:(copies f) ?concept:(concepts f) ?styles ~asset ~shipped
              ~file:f ~bytes:r.page.bytes r.browser)
          ~served
          (List.filter_map
             (fun (((p : Discover.page), tree, bytes), k, v) ->
               match v with
               | Some _ -> None
               | None -> Some (k, { Oracle.file = template p; tree; bytes }))
             known))
  in
  Verified.advance ~scope:site_root;
  (* Verified.run answers every page it was given, by its key. *)
  let fresh_by = Hashtbl.create 64 in
  List.iter (fun (k, v) -> Hashtbl.replace fresh_by k v) fresh.pages;
  let verified =
    List.map
      (fun (s, k, v) -> (s, match v with Some v -> v | None -> Hashtbl.find fresh_by k))
      known
  in
  let shipped = List.map (fun ((p, tree, _), (v : Verified.t)) -> (p, tree, v.bytes)) verified in
  let each f = List.concat_map (fun (_, v) -> f v) verified in
  let repairs = each (fun v -> v.repairs) and compaction = each (fun v -> v.compaction) in
  let checked =
    offer_findings @ copy_findings
    @ each (fun v -> v.findings)
    @ Prof.stage "site rules" (fun () ->
        Lfm_check.Catalogue.site (List.map (fun (_, (v : Verified.t)) -> v.summary) verified))
  in
  let style_errors = fresh.engine @ each (fun v -> v.style_error) in
  let outputs =
    List.map
      (fun ((p : Discover.page), _, bytes) ->
        { Output.path = Model.output_file ~slash p.path; body = Bytes bytes })
      shipped
    @ files
  in
  (* ── commerce.secrets: in every config value and every text file that ships ── *)
  let secrets =
    Prof.stage "secrets" @@ fun () ->
    let found = Hashtbl.create 4 in
    let report (at : Diagnostic.location) =
      if not (Hashtbl.mem found at) then begin
        Hashtbl.replace found at ();
        Some
          (Rule.report Lfm_check.Commerce_rules.secrets ~at Lfm_check.Commerce_rules.secret_message
             ~fix:Lfm_check.Commerce_rules.secret_fix)
      end
      else None
    in
    let in_config =
      List.concat_map
        (fun (l : Model.page_in) ->
          List.filter_map
            (fun (_, (v : Config.t)) ->
              match v.value with
              | String s when Lfm_check.Commerce_rules.secret_at s <> None ->
                  report (Config.location v.origin)
              | _ -> None)
            (Config.flatten l.config))
        loaded
    in
    let page_files = Hashtbl.create 64 in
    List.iter
      (fun ((p : Discover.page), _, _) ->
        Hashtbl.replace page_files (Model.output_file ~slash p.path)
          (Filename.concat p.dir "page.html"))
      shipped;
    (* Files are scanned on [par]; findings are made in order, each place once. *)
    let places =
      Lfm_par.map ~light:true par
        (fun (o : Output.t) ->
          if not (Ext.text o.path) then None
          else
            let content = body o in
            match
              Option.bind content (fun b ->
                  Option.map (fun at -> (b, at)) (Lfm_check.Commerce_rules.secret_at b))
            with
            | None -> None
            | Some (b, at) -> (
                match Hashtbl.find_opt page_files o.path with
                | Some template -> Some (Diagnostic.file template)
                | None ->
                    let line = ref 1 in
                    String.iteri (fun k ch -> if k < at && ch = '\n' then incr line) b;
                    Some (Diagnostic.file ~line:!line o.path)))
        outputs
    in
    in_config @ List.filter_map (fun p -> Option.bind p report) places
  in
  {
    pages = List.length scope;
    outputs;
    findings =
      List.concat
        [
          empty;
          root_errs;
          comp_errs;
          cfg_errs;
          model.findings;
          schema;
          List.concat_map
            (fun ((p : Discover.page), r) ->
              match r with Error ds when in_scope p -> ds | _ -> [])
            rendered;
          render_warnings;
          link_findings;
          repairs;
          compaction;
          checked;
          style_errors;
          secrets;
          assets.findings;
          public_findings;
          Prof.stage "formatting" (fun () -> Fmt.unformatted ~par project);
          brief_findings;
        ];
    briefs;
    partial = not whole_site;
    configs;
    verified = List.length fresh.pages;
    images = assets.images;
  }

(* ── The result never depends on scheduling ── *)

let%test
    "a compile on every core equals a compile on one, findings included [budget 800ms: two \
     compiles with esbuild]" =
  Lfm_testkit.with_temp_dir "lfm-par" @@ fun root ->
  let write rel s = Fs.write_atomic (Filename.concat root rel) s in
  write "lfm-root.json" {|{"url":"https://par.test","language":"en","description":"A test page."}|};
  write "_shared/card/card.html"
    {|<article class="card"><a href="{{ href }}">{{ title }}</a>{{ caller() }}<img src="dot.svg" alt=""></article>|};
  write "_shared/card/card.css" ".card{padding:1rem}";
  write "_shared/card/card.js" "document.body.dataset.cards = '1';";
  write "_shared/card/dot.svg"
    {|<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2 2"><circle cx="1" cy="1" r="1"/></svg>|};
  write "_shared/nav/nav.html"
    {|<nav>{% for n in site.pages %}<a href="{{ n.path }}">{{ n.title }}</a>{% endfor %}</nav>|};
  for i = 1 to 24 do
    let d = Printf.sprintf "p%02d/" i in
    write (d ^ "lfm.json") (Printf.sprintf {|{"title":"Page %d"}|} i);
    write (d ^ "page.css") (Printf.sprintf "h1{color:#%06x}" (i * 4099));
    write (d ^ "page.js") (Printf.sprintf "console.log(%d);" i);
    write (d ^ "page.html")
      (if i = 7 then
         "<!doctype html><html><head><title>x</title></head><body>{{ page.nope }}</body></html>"
       else
         {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body>{{ nav() }}{% call card(title=page.title, href=page.path) %}<p>{{ page.description }}</p>{% endcall %}</body></html>|})
  done;
  let run par =
    match Lfm_site.Discover.discover Project.fs root with
    | Ok p ->
        let r = compile ~par p in
        ( List.map
            (fun (o : Output.t) ->
              ( o.path,
                match o.body with
                | Bytes b -> b
                | Link f | Copy f -> "file:" ^ Filename.basename f.src ))
            r.outputs,
          r.findings )
    | Error _ -> ([], [])
  in
  let one = run Lfm_par.sequential in
  (* A real pool, whatever the machine's core count. *)
  let all = Lfm_par.run ~domains:4 run in
  fst one <> [] && snd one <> [] && one = all

let%test "a page whose lfm.json does not load is still a page: no false links or unused parts" =
  Lfm_testkit.with_temp_dir "lfm-page-err" @@ fun root ->
  let write rel s = Fs.write_atomic (Filename.concat root rel) s in
  write "lfm-root.json" {|{"url":"https://x.test","language":"en","description":"A test page."}|};
  write "_shared/badge/badge.html" "<b>badge</b>";
  write "a/lfm.json" {|{"title":"A"}|};
  write "a/page.html"
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><title>{{ page.title }}</title></head><body><a href="/b/">B</a></body></html>|};
  write "b/lfm.json" {|{"title": }|};
  write "b/page.html" "<!doctype html><html><body>{{ badge() }}</body></html>";
  match Lfm_site.Discover.discover Project.fs root with
  | Ok p ->
      let rules = List.map (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule) (compile p).findings in
      List.mem "config.invalid" rules
      && (not (List.mem "links.unknown" rules))
      && not (List.mem "template.unused" rules)
  | Error _ -> false
[@@ocamlformat "disable"]

let%test "a broken lfm-root.json is reported once, not once per page" =
  Lfm_testkit.with_temp_dir "lfm-root-err" @@ fun root ->
  let write rel s = Fs.write_atomic (Filename.concat root rel) s in
  write "lfm-root.json" {|{"url": }|};
  List.iter
    (fun d ->
      write (d ^ "/lfm.json") {|{"title":"T"}|};
      write (d ^ "/page.html") "<!doctype html><html><head><title>t</title></head></html>")
    [ "a"; "b"; "c" ];
  match Lfm_site.Discover.discover Project.fs root with
  | Ok p ->
      let r = compile p in
      List.length
        (List.filter
           (fun (d : Lfm_base.Diagnostic.t) ->
             match d.location with
             | Some l -> Filename.basename l.file = "lfm-root.json"
             | None -> false)
           r.findings)
      = 1
      && r.outputs = []
  | Error _ -> false

let%test
    "a project under a non-ASCII folder bundles its JS [budget 400ms: one compile with esbuild]" =
  Lfm_testkit.with_temp_dir "lfm-b\xc3\xa4ckerei" @@ fun root ->
  let write rel s = Fs.write_atomic (Filename.concat root rel) s in
  write "lfm.json"
    {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev"}|};
  write "page.js" "document.body.dataset.ok = '1';";
  write "page.html"
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>T</h1><p>x</p></main></body></html>|};
  match Lfm_site.Discover.discover Project.fs root with
  | Ok p ->
      let r = compile p in
      (not
         (List.exists
            (fun (d : Lfm_base.Diagnostic.t) -> d.severity = Lfm_base.Severity.Error)
            r.findings))
      && List.exists
           (fun (o : Output.t) ->
             match o.body with
             | Bytes b -> o.path = "index.html" && Lfm_base.Text.contains b "dataset.ok"
             | Link _ | Copy _ -> false)
           r.outputs
  | Error _ -> false

let%test
    "copy config reaches every page; a bad entry is one finding at its key [budget 400ms: a \
     compile]" =
  Lfm_testkit.with_temp_dir "lfm-copy" @@ fun root ->
  let write rel s =
    Fs.mkdir_p (Filename.dirname (Filename.concat root rel));
    Fs.write_atomic (Filename.concat root rel) s
  in
  write "lfm-root.json"
    {|{"url":"https://copy.test","language":"en","description":"A test page.",
       "copyBans":[{"phrase":"hidden gem","severity":"error","hint":"Name the place."},{"phrase":"x","severity":"fatal"}],
       "copyRequires":[{"snippet":"beacon.js","scope":"html","before":"</body>","exactly":1,"severity":"error"}]}|};
  let page body =
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1>|}
    ^ body ^ {|</main></body></html>|}
  in
  let beacon = {|<script src="https://stats.copy.test/beacon.js" defer></script>|} in
  write "a/lfm.json" {|{"title":"Alpha"}|};
  write "a/page.html" (page ("<p>A hidden gem by the sea.</p>" ^ beacon));
  write "b/lfm.json" {|{"title":"Beta"}|};
  write "b/page.html" (page "<p>No beacon here.</p>");
  write "c/lfm.json" {|{"title":"Gamma","copyBans":[{"phrase":"sea","severity":"warning"}]}|};
  write "c/page.html" (page ("<p>By the sea.</p>" ^ beacon));
  match Lfm_site.Discover.discover Project.fs root with
  | Ok p ->
      let r = compile p in
      let found rule file =
        List.filter
          (fun (d : Diagnostic.t) ->
            Rule_id.to_string d.rule = rule
            && match d.location with Some l -> Text.contains l.file file | None -> false)
          r.findings
      in
      List.length (found "copy.banned" "a/") = 1
      && found "copy.banned" "b/" = []
      && List.length (found "copy.required" "b/") = 1
      && found "copy.required" "a/" = []
      && List.length (found "copy.config" "lfm-root.json") = 1
      && List.length (found "config.loosened" "c/lfm.json") = 1
      && List.length (found "copy.avoided" "c/") = 1
  | Error _ -> false

let%test "a shared component's copy repeats freely; a page's own does not [budget 400ms: a compile]"
    =
  Lfm_testkit.with_temp_dir "lfm-cross" @@ fun root ->
  let write rel s =
    Fs.mkdir_p (Filename.dirname (Filename.concat root rel));
    Fs.write_atomic (Filename.concat root rel) s
  in
  write "lfm-root.json"
    {|{"url":"https://cross.test","language":"en","description":"A test page."}|};
  write "_shared/promise/promise.html"
    "<aside><p>Every order ships within two working days from our bakery in Kiel.</p></aside>";
  List.iter
    (fun d ->
      write (d ^ "/lfm.json") (Printf.sprintf {|{"title":"%s"}|} d);
      write (d ^ "/page.html")
        {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1><p>We bake every loaf by hand in our small shop in Kiel.</p>{{ promise() }}</main></body></html>|})
    [ "a"; "b" ];
  match Lfm_site.Discover.discover Project.fs root with
  | Ok p ->
      let cross =
        List.filter
          (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "copy.cross-page")
          (compile p).findings
      in
      List.length cross = 1
      && List.for_all (fun (d : Diagnostic.t) -> Text.contains d.message "We bake") cross
  | Error _ -> false

let%test "template.unused and template.empty in a whole-site compile [budget 400ms: a compile]" =
  Lfm_testkit.with_temp_dir "lfm-tmpl" @@ fun root ->
  let write rel s =
    Fs.mkdir_p (Filename.dirname (Filename.concat root rel));
    Fs.write_atomic (Filename.concat root rel) s
  in
  write "lfm-root.json" {|{"url":"https://t.test","language":"en","description":"A test page."}|};
  write "_shared/card/card.html" "<article>{{ title }}</article>";
  write "_shared/badge/badge.html" "<span>{{ label }}</span>";
  write "a/lfm.json" {|{"title":"Alpha","note":"","items":[]}|};
  write "a/page.html"
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1><p>{{ page.note }}</p><ul>{% for i in page.items %}<li>{{ i }}</li>{% endfor %}</ul>{% if false %}{{ card(title="x") }}{% endif %}</main></body></html>|};
  match Lfm_site.Discover.discover Project.fs root with
  | Ok p ->
      let found rule =
        List.filter (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = rule) (compile p).findings
      in
      let unused = found "template.unused" in
      List.length unused = 1
      && List.for_all (fun (d : Diagnostic.t) -> Text.contains d.message "badge") unused
      && List.length (found "template.empty") = 2
  | Error _ -> false

(* Config as lfm fmt writes it, so a clean page has no findings at all. *)
let%fixture canonical rel s =
  if Filename.check_suffix rel ".json" then
    match Json_src.canonical ~file:rel s with Ok c -> c | Error _ -> s
  else s

let%fixture compile_page ~files =
  Lfm_testkit.with_temp_dir "lfm-js" @@ fun root ->
  List.iter (fun (rel, s) -> Fs.write_atomic (Filename.concat root rel) (canonical rel s)) files;
  match Lfm_site.Discover.discover Project.fs root with Ok p -> Some (compile p) | Error _ -> None

let%test "a lazily imported script ships with the page [budget 400ms: one compile with esbuild]" =
  match
    compile_page
      ~files:
        [
          ( "lfm.json",
            {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev","assets":"efficient"}|}
          );
          ("page.js", "import('./lazy.js').then((m) => m.run());");
          ("lazy.js", "export function run() { document.body.dataset.lazyRan = '1'; }");
          ( "page.html",
            {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>T</h1><p>x</p></main></body></html>|}
          );
        ]
  with
  | Some r ->
      List.exists
        (fun (o : Output.t) ->
          match o.body with
          | Bytes b -> Filename.check_suffix o.path ".js" && Lfm_base.Text.contains b "lazyRan"
          | Link _ | Copy _ -> false)
        r.outputs
  | None -> false

let%test "CSS imported from JS is an error at the import [budget 400ms: one compile with esbuild]" =
  match
    compile_page
      ~files:
        [
          ( "lfm.json",
            {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev"}|} );
          ("page.js", "import './x.css';");
          ("x.css", "p{color:red}");
          ( "page.html",
            {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>T</h1><p>x</p></main></body></html>|}
          );
        ]
  with
  | Some r ->
      List.exists
        (fun (d : Lfm_base.Diagnostic.t) ->
          Lfm_base.Text.contains d.message "CSS cannot be imported from JavaScript")
        r.findings
  | None -> false

let%test
    "pages whose slugs coincide (/a-b, /a/b) keep their own script, and share a stylesheet only \
     when it is the same; under a base path every link checks [budget 400ms: one compile with \
     esbuild]" =
  (* esbuild's entry hash covers the entry's path, so equal code under one name stays two files;
     equal CSS under one name is one file both pages load. *)
  Lfm_testkit.with_temp_dir "lfm-slugs" @@ fun root ->
  let write rel s = Fs.write_atomic (Filename.concat root rel) (canonical rel s) in
  write "lfm-root.json"
    {|{"url":"https://x.dev/docs/","language":"en","description":"A test page.","assets":"efficient","socialImage":{"src":"_shared/share.svg","alt":"A card."}}|};
  write "_shared/share.svg"
    {|<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="630"><rect width="1200" height="630" fill="#123"/></svg>|};
  write "_shared/w/w.html" "<i>w</i>";
  write "_shared/w/w.js" "document.body.dataset.w = '1';";
  let page =
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"><meta property="og:type" content="website"><meta property="og:url" content="{{ page.url }}"><meta property="og:title" content="{{ page.title }}"><meta property="og:image" content="{{ page.socialImage.src }}"></head><body><main><h1>{{ page.title }}</h1>{% for n in site.pages %}<a href="{{ n.path }}">{{ n.title }}</a>{% endfor %}{{ w() }}</main></body></html>|}
  in
  List.iter
    (fun (d, t) ->
      write (d ^ "/lfm.json") (Printf.sprintf {|{"title":"%s","description":"About %s."}|} t t);
      write (d ^ "/page.css") "i{color:red}";
      write (d ^ "/page.html") page)
    [ ("index", "Home"); ("a-b", "AB"); ("a/b", "A B") ];
  match Lfm_site.Discover.discover Project.fs root with
  | Ok p ->
      let r = compile p in
      let html path =
        List.find_map
          (fun (o : Output.t) ->
            match o.body with Bytes b when o.path = path -> Some b | _ -> None)
          r.outputs
      in
      let scripted path =
        match html path with
        | Some b ->
            Lfm_base.Text.contains b "<script"
            && Lfm_base.Text.contains b {|href=/docs/a/b/|}
            && Lfm_base.Text.contains b {|href=/docs/a-b/|}
        | None -> false
      in
      let paths = List.map (fun (o : Output.t) -> o.path) r.outputs in
      let script path =
        Option.bind (html path) (fun b ->
            Option.map
              (fun i ->
                match String.index_from_opt b i '>' with
                | Some j -> String.sub b i (j - i)
                | None -> "")
              (Lfm_base.Text.find b {|<script type=module src=|}))
      in
      r.findings = []
      && List.length (List.sort_uniq compare paths) = List.length paths
      && scripted "a-b/index.html" && scripted "a/b/index.html"
      && script "a-b/index.html" <> script "a/b/index.html"
  | Error _ -> false

let%test "page.jsx is a script entry [budget 400ms: one compile with esbuild]" =
  match
    compile_page
      ~files:
        [
          ( "lfm.json",
            {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev","socialImage":{"src":"share.svg","alt":"A card."}}|}
          );
          ( "share.svg",
            {|<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="630"><rect width="1200" height="630" fill="#123"/></svg>|}
          );
          ("page.jsx", "/** @jsx h */\nconst h = (t) => t;\ndocument.body.dataset.jsx = <b />;");
          ( "page.html",
            {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"><meta property="og:type" content="website"><meta property="og:url" content="{{ page.url }}"><meta property="og:title" content="{{ page.title }}"><meta property="og:image" content="{{ page.socialImage.src }}"></head><body><main><h1>T</h1><p>x</p></main></body></html>|}
          );
        ]
  with
  | Some r ->
      r.findings = []
      && List.exists
           (fun (o : Output.t) ->
             match o.body with
             | Bytes b -> Lfm_base.Text.contains b "dataset.jsx"
             | Link _ | Copy _ -> false)
           r.outputs
  | None -> false

let%test
    "checks run on the browser's tree and point at the author's line, in pages and components; \
     config levels apply [budget 400ms: one compile]" =
  Lfm_testkit.with_temp_dir "lfm-checks" @@ fun root ->
  let write rel s = Fs.write_atomic (Filename.concat root rel) s in
  write "lfm-root.json"
    {|{"url":"https://x.dev/","language":"en","description":"A test page.","title":"T"}|};
  write "_shared/w/w.html" "<b>w</b>\n<li>stray</li>";
  (* No <head> or <body>: the browser implies them, and the checks see them. *)
  write "index/lfm.json" "{}";
  write "index/page.html"
    "<!doctype html><meta charset=\"utf-8\"><title>T</title>\n<p id=a>a</p>\n<p id=a>b</p>{{ w() }}";
  write "off/lfm.json" {|{"rules":{"html.ids":"off","html.content-model":"warn"}}|};
  write "off/page.html"
    "<!doctype html><meta charset=\"utf-8\"><title>T</title>\n<p id=a>a</p>\n<p id=a>b</p>{{ w() }}";
  match Lfm_site.Discover.discover Project.fs root with
  | Ok p ->
      let r = compile p in
      let at (d : Diagnostic.t) =
        match d.location with
        | Some { file; at = Some { line; _ } } ->
            Printf.sprintf "%s %s:%d %s" (Rule_id.to_string d.rule)
              (Filename.concat (Filename.basename (Filename.dirname file)) (Filename.basename file))
              line (Severity.to_string d.severity)
        | _ -> "elsewhere"
      in
      let html (d : Diagnostic.t) = String.starts_with ~prefix:"html." (Rule_id.to_string d.rule) in
      List.sort compare (List.map at (List.filter html r.findings))
      = [
          "html.content-model w/w.html:2 error";
          "html.content-model w/w.html:2 warn";
          "html.ids index/page.html:3 error";
        ]
  | Error _ -> false

let%test
    "a secret key is found in config, pages and shipped scripts, located and never printed [budget \
     400ms: one compile with esbuild]" =
  let key = "sk_live_" ^ String.make 24 'Q' in
  match
    compile_page
      ~files:
        [
          ( "lfm.json",
            Printf.sprintf
              {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev","assets":"efficient","stripe":"%s"}|}
              key );
          ("page.js", Printf.sprintf "\n\nconsole.log(%S);" key);
          ( "page.html",
            Printf.sprintf
              {|<!doctype html><html lang="en"><head><meta charset="utf-8"><title>T</title></head><body><p>%s {{ page.stripe }}</p></body></html>|}
              key );
        ]
  with
  | Some r ->
      let secrets =
        List.filter
          (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "commerce.secrets")
          r.findings
      in
      let where (d : Diagnostic.t) =
        let line = function
          | Some ({ line; _ } : Diagnostic.position) -> ":" ^ string_of_int line
          | None -> ""
        in
        match d.location with Some { file; at } -> Filename.extension file ^ line at | None -> "-"
      in
      List.sort compare (List.map where secrets) = [ ".html"; ".js:1"; ".json:7" ]
      && not
           (List.exists
              (fun (d : Diagnostic.t) -> Text.contains (d.message ^ d.fix) key)
              r.findings)
  | None -> false

let%test
    "a resource hint follows its file to where it ships, or goes with a warning [budget 400ms: a \
     compile with esbuild]" =
  match
    compile_page
      ~files:
        [
          ( "lfm.json",
            {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev"}|} );
          ("page.css", "p{color:#123}");
          ("guide.pdf", "%PDF-1.4");
          ( "page.html",
            {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"><link rel="preload" href="page.css" as="style"><link rel="prefetch" href="guide.pdf"><link rel="preload" href="https://cdn.example.com/x.css" as="style"></head><body><main><h1>T</h1><p>x <a href="guide.pdf">Guide</a></p></main></body></html>|}
          );
        ]
  with
  | Some r ->
      let page =
        List.find_map
          (fun (o : Output.t) ->
            match o.body with Bytes b when o.path = "index.html" -> Some b | _ -> None)
          r.outputs
        |> Option.value ~default:""
      in
      let hints =
        List.filter (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "assets.hint") r.findings
      in
      List.length hints = 1
      && Lfm_base.Text.contains (List.hd hints).message "\"page.css\""
      && (not (Lfm_base.Text.contains page "href=page.css"))
      && Lfm_base.Text.contains page "rel=prefetch href=/_assets/guide-"
      && Lfm_base.Text.contains page "https://cdn.example.com/x.css"
  | None -> false

(* ── Compiles again in one process (lfm dev, the agent service) ── *)

let%test
    "a compile again answers from memory, equal to a fresh one; what a page read is verified again \
     when it changes [budget 1500ms: seven compiles]" =
  Lfm_testkit.with_temp_dir "lfm-again" @@ fun root ->
  let write rel s = Fs.write_atomic (Filename.concat root rel) s in
  write "lfm-root.json" {|{"url":"https://again.test","language":"en","description":"A test page."}|};
  write "_public/site.css" "p{color:#123456}";
  write "_public/app.js" "document.body.dataset.ready = '1';";
  let page head = {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}">|} ^ head ^ {|</head><body><main><h1>{{ page.title }}</h1><p>Text.</p></main></body></html>|} in
  List.iter
    (fun d ->
      write (d ^ "/lfm.json") (Printf.sprintf {|{"title":"Page %s"}|} d);
      write (d ^ "/page.html")
        (page
           (match d with
           | "a" -> {|<link rel="stylesheet" href="/site.css">|}
           | "c" -> {|<script type="module" src="/app.js"></script>|}
           | _ -> "")))
    [ "a"; "b"; "c" ];
  let compile () =
    match Discover.discover Project.fs root with Ok p -> compile p | Error _ -> failwith "no site"
  in
  let same (x : result) (y : result) = x.findings = y.findings && x.outputs = y.outputs in
  let forget () = Verified.advance ~scope:root; Verified.advance ~scope:root in
  let first = compile () in
  let again = compile () in
  write "b/page.html" (page {|<meta name="robots" content="noindex">|});
  let edited = compile () in
  forget ();
  let edited_fresh = compile () in
  write "_public/site.css" "p{color:#654321}";
  let loaded = compile () in
  let loaded_again = compile () in
  write "_public/app.js" "document.body.dataset.ready = '2';";
  let script = compile () in
  write "c/lfm.json" {|{"title":"Page C, renamed"}|};
  let config = compile () in
  first.verified = 3 && again.verified = 0 && same first again
  && edited.verified = 1 && edited_fresh.verified = 3 && same edited edited_fresh
  (* A stylesheet not named by its content may be loaded by any page or stylesheet: all again. *)
  && loaded.verified = 3 && loaded_again.verified = 0
  (* A script is read by the checks, recorded, and compared again: only the page that loads it. *)
  && script.verified = 1 && config.verified = 1
[@@ocamlformat "disable"]
