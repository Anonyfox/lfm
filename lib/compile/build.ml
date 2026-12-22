(* A compile in memory (section 6): config and model, every page rendered, the assemble stage, links,
   the schema, and the files that would ship. Nothing touches the output folder here. *)
open Lfm_base
open Lfm_site

type frame = { path : string; output : string; url : string; html : string; reads : string list }
(** A page as verified, with its output name and the base URL for painting. *)

type preview = {
  frames : frame list;
  files : Lfm_native.Style.file list;
  paths : string list;
  assets : Output.t list;
  downloads : Output.t list;
  packages : Output.t list;
  previews : Output.t list;
}
(** A live build's browser and paint inputs, including pages with errors. No documents. *)

type output = Output.t
type config = Settings.t

type deliverable = {
  kind : Lfm_deliver.Kind.t;
  name : string;
  page : string;
  editions : (string * int) list;
  folder : string option;
  public : string option;
  step : string option;
  stores : bool;
  owner : string list;
}

type scored = { path : string; intensity : Intensity.t; scores : Lfm_check.Lighthouse.scores }

type result = {
  pages : int;
  deliverables : deliverable list;
  outputs : output list;
  distribution : output list;
  previews : output list;
  findings : Diagnostic.t list;
  partial : bool;
  configs : (string * config) list;
  mounted : string list;
  briefs : Brief.page list;
  dated : (string * Updated.entry option) list;
  verified : int;
  hinted : int;
  sized : int;
  critical : int;
  tagged : int;
  feeds : int;
  pages_seen : Lfm_check.Site.page list;
  scored : scored list;
  images : Media.stats;
}

let frame_dir path = if path = "/" then "index" else String.sub path 1 (String.length path - 1)

(* A profile's folders sit beside the plain build's, its name appended: _output-preview/. *)
let named ?profile base = match profile with None -> base | Some p -> base ^ "-" ^ p

let output_dir ?profile : Discover.project -> string = function
  | Standalone p -> Filename.concat p.dir (named ?profile "output")
  | Site { root; _ } -> Filename.concat root (named ?profile "_output")

let distribution_dir ?profile : Discover.project -> string = function
  | Standalone p -> Filename.concat p.dir (named ?profile "distribution")
  | Site { root; _ } -> Filename.concat root (named ?profile "_distribution")

let preview_dir ?profile : Discover.project -> string = function
  | Standalone p -> Filename.concat p.dir (named ?profile ".lfm/preview")
  | Site { root; _ } -> Filename.concat root (named ?profile ".lfm/preview")

open Build_inputs
open Build_graph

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

(* Every file that ships besides the pages: [generated] (sitemap, robots, assets) and public/ and
   _public/ verbatim (a file there may replace a generated default; any other collision is an
   error). Pages are known by their paths here; their bytes come from verify. *)
let other_files project ~mounts ~slash (pages : Discover.page list) generated =
  let paths = Hashtbl.create 64 in
  List.iter
    (fun (p : Discover.page) -> Hashtbl.replace paths (Model.output_file ~slash p.path) ())
    pages;
  let all, findings =
    Public.collect
      ~root:
        (match (project : Discover.project) with Standalone p -> p.dir | Site { root; _ } -> root)
      ~folders:(public_folders project @ Mounts.folders mounts)
      (List.map
         (fun path -> { Output.path; body = Bytes "" })
         (List.of_seq (Hashtbl.to_seq_keys paths))
      @ generated)
  in
  (List.filter (fun (o : Output.t) -> not (Hashtbl.mem paths o.path)) all, findings)

let forget root =
  Stage.forget root;
  let dir = Filename.concat root ".lfm" in
  List.iter
    (fun name ->
      if String.starts_with ~prefix:"pages" name then Fs.rm_rf (Filename.concat dir name))
    (Fs.observing_with None (fun () -> Fs.entries dir))

let schema_stage = Stage.create ()
let public = Stage.create ()
let model_stage = Stage.create ()
let serialization = Stage.create ()

let ambient ?profile today =
  Stage.ambient ~date:(Lfm_base.Day.to_string today) ~options:(Option.to_list profile)

let pipeline ?schedule ?preview ?profile ~par ~today (project : Discover.project) =
  let pages, comp_names, root, scope =
    match project with
    | Standalone p -> ([ p ], [], None, [ p.path ])
    | Site { pages; components; root; scope } -> (pages, components, Some root, scope)
  in
  let selected =
    let t = Hashtbl.create 64 in
    List.iter (fun s -> Hashtbl.replace t s ()) scope;
    fun (p : Discover.page) -> Hashtbl.mem t p.path
  in
  let in_scope (p : Discover.page) = selected p && p.products = [] in
  let page_count = List.length (List.filter in_scope pages) in
  let whole_site = page_count = List.length pages in
  let products_only = page_count = 0 && scope <> [] in
  let components, comp_errs =
    match root with Some r -> Rendering.components r comp_names | None -> ([], [])
  in
  let comps = List.map Rendering.definition components in
  let root_cfg, root_errs =
    match Project.root_config ?profile project with
    | Error ds -> (None, ds)
    | Ok c -> (
        match profile with
        | Some p when not (Project.has_profile ~profile:p project) ->
            ( c,
              [
                Rule.at Base_rules.config_invalid
                  (match project with
                  | Standalone p -> Filename.concat p.dir "lfm.json"
                  | Site { root; _ } -> Filename.concat root "lfm-root.json")
                  (Printf.sprintf "No config of this project has a %s profile." (Text.quote p))
                  ~fix:
                    (Printf.sprintf
                       "Add lfm-root.%s.json or a page's lfm.%s.json with what differs, or check \
                        the name."
                       p p);
              ] )
        | _ -> (c, []))
  in
  (* ── Config and the page model: every page's, in scope or not (site.pages and links need all) ── *)
  let cfg_errs, loaded, own =
    Prof.stage "configs" (fun () -> load_configs ?profile ~selected ~par ~root_errs ~root_cfg pages)
  in
  let model, site_shape, settings, settings_findings, config_dirs, declared =
    Prof.stage "model" (fun () ->
        Stage.get model_stage "" (root_cfg, loaded, scope) @@ fun () ->
        let model = Model.build ~check:selected ~root:root_cfg loaded in
        let settings, findings = settings_of ~in_scope loaded in
        let config_dirs, declared = config_strings loaded in
        (model, Lfm_tmpl.Check.shape_of model.site, settings, findings, config_dirs, declared))
  in
  let template = Discover.template in
  let site_cfg = model.settings and slash = model.slash and base_url = model.base_url in
  (* Paths of the host lfm does not build: mounted folders ship as they are, routes are answered
     elsewhere. *)
  let mounts = Mounts.of_config site_cfg in
  let mount_findings =
    Mounts.check ~pages:(List.map (fun (p : Discover.page) -> p.path) pages) mounts
  in
  let under_base path = Url.path base_url ^ path in
  (* ── Dates: each page's own updated is its sitemap lastmod; pages in scope get the reminder ── *)
  let days = Hashtbl.create 16 in
  Hashtbl.iter
    (fun path c ->
      Option.iter (Hashtbl.replace days (Model.served ~base_url ~slash path)) (Updated.day c))
    own;
  (* What the build itself says of a page, at the level its config gives the rule. An error of the
     build (a template or script that does not compile) has nothing to ship and keeps its own. *)
  let leveled ds =
    List.concat_map
      (fun (d : Diagnostic.t) ->
        match d.location with
        | Some l -> Lfm_check.Page.leveled (settings l.file).Settings.level [ d ]
        | None -> [ d ])
      ds
  in
  let translation_findings =
    leveled
    @@ Alternates.check ~report:in_scope loaded
    @ Feed.check ~base:base_url ~report:in_scope ~loaded model.pages
  in
  let updated_findings, dated =
    Prof.stage "updated" (fun () ->
        Updated.assess ~remind:(profile = None)
          ~root:(match project with Standalone p -> p.dir | Site { root; _ } -> root)
          ~today
          (List.filter_map
             (fun (p : Discover.page) ->
               if not (in_scope p) then None
               else
                 Option.map
                   (fun own -> { Updated.path = p.path; template = template p; own })
                   (Hashtbl.find_opt own p.path))
             pages))
  in
  (* ── The brief: the research and concept each page in scope stands on ── *)
  let brief_findings, briefs =
    if products_only then ([], [])
    else
      Prof.stage "brief" (fun () ->
          Brief.check ~par ~today ~root
            (List.filter_map
               (fun (l : Model.page_in) ->
                 if not (in_scope l.page) then None
                 else
                   let s = settings (template l.page) in
                   Some (l.page, s.intensity, s.level, l.config))
               loaded))
  in
  (* ── Render: every page, in parallel; only the scope reports and ships ── *)
  let rendered =
    Prof.stage "render" (fun () ->
        if products_only || root_errs <> [] || model.findings <> [] then Rendering.none
        else
          Rendering.run ~par ~site:model.site ~site_shape ~comps:components
            ~whole:
              (List.length model.pages = List.length pages
              && List.for_all (fun ((p : Discover.page), _) -> in_scope p) model.pages)
            model.pages)
  in
  (* ── Deliverables: every kind a page sells, each made from the page's context ── *)
  let products, unsold, units =
    Product_assembly.assemble ~par ~today ~root_failed:(root_errs <> []) ~loaded ~model ~site_shape
      ~settings ~root ~briefs ~in_scope:selected ~comps
  in
  let product_configs = product_configs (products @ units) ~in_scope loaded in
  let comp_errs = if products_only then [] else comp_errs in
  (* A component a deliverable's template calls is used, as one a page calls is. *)
  let rendered =
    let calls = List.map (fun (t : Lfm_deliver.Product.t) -> t.calls) products in
    if List.mem None calls then { rendered with Rendering.unused = [] }
    else
      let files =
        List.filter_map
          (fun n ->
            List.find_map
              (fun (c : Lfm_tmpl.Component.t) -> if c.name = n then Some c.file else None)
              comps)
          (List.concat_map Option.get calls)
      in
      {
        rendered with
        unused =
          List.filter
            (fun (d : Diagnostic.t) ->
              match d.location with Some l -> not (List.mem l.file files) | None -> true)
            rendered.unused;
      }
  in
  let read_fields = Hashtbl.create 128 in
  let note f = Hashtbl.replace read_fields f () in
  List.iter note rendered.fields;
  let tagged =
    List.fold_left
      (fun n (r : Rendering.page) -> if in_scope r.page then n + List.length r.tagged else n)
      0 rendered.pages
  in
  (* A tagged link is declared when the address written is: the parameters are lfm's. *)
  let declared =
    let written = Hashtbl.create 16 in
    List.iter
      (fun (r : Rendering.page) -> List.iter (fun (u, o) -> Hashtbl.replace written u o) r.tagged)
      rendered.pages;
    if Hashtbl.length written = 0 then declared
    else fun href ->
      declared href
      || match Hashtbl.find_opt written href with Some o -> declared o | None -> false
  in
  let render_warnings =
    rendered.unused
    @ List.concat_map
        (fun (r : Rendering.page) -> if in_scope r.page then r.warnings else [])
        rendered.pages
  in
  let remaining =
    List.fold_left
      (fun n (r : Rendering.page) -> if Result.is_ok r.result then n + 1 else n)
      0 rendered.pages
  in
  Option.iter
    (fun plan ->
      Schedule.pending plan
        (List.filter_map
           (fun (r : Rendering.page) -> if Result.is_ok r.result then Some r.page.path else None)
           rendered.pages))
    schedule;
  List.iter
    (fun (r : Rendering.page) ->
      match r.result with Error ds -> Stage.early ds remaining | Ok _ -> ())
    rendered.pages;
  (* ── Assemble: CSS, JS and every referenced file ── *)
  let assets =
    if products_only then
      {
        Assets.pages = [];
        files = [];
        shipped = [];
        made = [];
        previews = [];
        findings = [];
        images = { cache = ""; used = []; encoded = 0; seconds = 0.; read = 0 };
      }
    else
      Prof.stage "assets" (fun () ->
          Assets.assemble ~par ~mode:(Bundling.of_config site_cfg) ~root
            ~outdir:(output_dir ?profile project) ~base:base_url ~site:model.site ~site_shape
            ~read:note
            (List.filter_map
               (fun (r : Rendering.page) ->
                 (* Other pages supply link destinations and anchors. Their scripts,
                    styles and media cannot fail a targeted page. *)
                 if not (in_scope r.page) then None
                 else
                   match r.result with
                   | Ok (html, used) ->
                       Some
                         {
                           Assets.page = r.page;
                           config_dirs = config_dirs r.page.path;
                           html;
                           value = r.value;
                           used;
                         }
                   | Error _ -> None)
               rendered.pages))
  in
  let assembled = Hashtbl.create 64 in
  List.iter (fun (path, html) -> Hashtbl.replace assembled path html) assets.pages;
  let rendered =
    List.map
      (fun (r : Rendering.page) ->
        ( r.page,
          Result.map
            (fun (html, _) -> Option.value ~default:html (Hashtbl.find_opt assembled r.page.path))
            r.result ))
      rendered.pages
  in
  (* ── Links against the page graph ── *)
  let link_pages =
    List.filter_map
      (fun ((p : Discover.page), r) ->
        Result.to_option
          (Result.map
             (fun html ->
               { Links.path = Model.served ~base_url ~slash p.path; file = template p; html })
             r))
      rendered
    (* A freebie's page is a page of the site: linked, in the sitemap, an orphan until a page
       links to it. Its findings point at the page that gives it away. *)
    @ List.filter_map
        (fun (t : Lfm_deliver.Product.t) ->
          Option.bind t.public (fun (pub : Lfm_deliver.Product.public) ->
              List.find_map
                (fun (p : Discover.page) ->
                  if p.path = t.page then
                    Some { Links.path = pub.address; file = template p; html = pub.html }
                  else None)
                pages))
        products
  in
  let link_findings =
    leveled
    @@ Prof.stage "links" (fun () ->
        check_links ~par ~base_url ~slash ~declared ~in_scope:selected ~whole_site
          ~mounted:(fun path ->
            let pre = Url.path base_url in
            if pre = "" then Mounts.target mounts path
            else if String.starts_with ~prefix:(pre ^ "/") path then
              Mounts.target mounts
                (String.sub path (String.length pre) (String.length path - String.length pre))
            else None)
          ~free:(fun path ->
            List.exists
              (fun (t : Lfm_deliver.Product.t) ->
                match t.public with Some p -> p.address = path | None -> false)
              products)
          pages rendered link_pages)
  in
  let generated =
    List.filter_map
      (fun (path, body) -> Option.map (fun s -> { Output.path; body = Bytes s }) body)
      [
        ( "sitemap.xml",
          Links.sitemap ~lastmod:(Hashtbl.find_opt days)
            ~mounted:(List.map under_base (Mounts.pages mounts))
            ~base:base_url link_pages );
        ("robots.txt", Links.robots ~sitemaps:(Mounts.sitemaps mounts) ~base:base_url ());
      ]
    @ List.map
        (fun (path, xml) -> { Output.path; body = Bytes xml })
        (Feed.files ~base:base_url model.pages)
  in
  (* ── The schema: types and required keys, limits that only tighten, keys nothing reads ── *)
  let schema =
    Prof.stage "schema" (fun () ->
        let fields = List.of_seq (Hashtbl.to_seq_keys read_fields) in
        Stage.get schema_stage "" (scope, root_cfg, own, loaded, fields) @@ fun () ->
        schema_findings ~site:(root <> None) ~root_cfg ~own ~read:(Hashtbl.mem read_fields)
          ~in_scope loaded)
  in
  let schema =
    schema @ List.concat_map (Schema.validate ~metadata:false ~site:(root <> None)) product_configs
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
            let tree, bytes =
              Stage.get serialization p.dir html (fun () ->
                  let tree = Lfm_html.Html.without_comments html in
                  (tree, Lfm_html.Html.compact tree))
            in
            (p, tree, bytes)))
  in
  let concepts = concepts_of briefs in
  let urls = urls_of model.pages in
  (* What each output page's config sets, for lfm check of this site's output. *)
  let configs =
    List.map
      (fun (l : Model.page_in) ->
        (Model.output_file ~slash l.page.path, settings (template l.page)))
      loaded
  in
  (* ── Every file that ships besides the pages ── *)
  let files, public_findings =
    if products_only then ([], [])
    else
      let project =
        match project with
        | Site site when not whole_site ->
            Discover.Site { site with pages = List.filter in_scope site.pages }
        | _ -> project
      in
      let pages = List.map (fun ((p : Discover.page), _, _) -> p) shipped in
      Stage.get public "" (project, mounts, slash, pages, generated, assets.files) @@ fun () ->
      other_files project ~mounts ~slash pages (generated @ assets.files)
  in
  (* ── Verify: each page as a browser reads it, styled, and checked at its config's levels ── *)
  let served =
    Prof.stage "served" @@ fun () ->
    Served.make ~par ~base_url ~known:assets.shipped ~made:assets.made ~previews:assets.previews
      files
  in
  let page_url =
    (* At the site's origin, or the stand-in's, as the files it loads are. *)
    let origin = match base_url with Some b -> Url.origin b | None -> Served.base served in
    let t = Hashtbl.create 64 in
    List.iter
      (fun ((p : Discover.page), _) ->
        Hashtbl.replace t (template p) (origin ^ Model.served ~base_url ~slash p.path))
      model.pages;
    Hashtbl.find_opt t
  in
  (* Each page's verified result, kept for the next process (design 6.3): what a compile of the whole
     site did not use is swept after it. A profile's build keeps its own. *)
  let kept =
    if not (Stage.active ()) then None
    else
      let dir = match project with Standalone p -> p.dir | Site { root; _ } -> root in
      Some (Cache_dir.scan ~suffix:".page" (Filename.concat dir (named ?profile ".lfm/pages")))
  in
  let verified, fresh, engine =
    Verified.pages ?schedule ?cache:kept ~par
      ~prior:
        [
          root_errs;
          comp_errs;
          cfg_errs;
          model.findings;
          mount_findings;
          schema;
          updated_findings;
          translation_findings;
          link_findings;
          assets.findings;
          public_findings;
          brief_findings;
        ]
      ~interact:(fun f -> Intensity.compare (settings f).intensity Balanced >= 0)
      ~served
      ~page:(fun (r : Oracle.read) styles ~asset ~shipped ~made ->
        let f = r.page.file in
        let s = settings f in
        Lfm_check.Page.v ?at:r.at ~level:s.level ?url:(urls f) ~budget:s.budget ~offers:s.offers
          ~intensity:s.intensity ~copy:s.copy ?concept:(concepts f) ?styles ~asset ~shipped ~made
          ~file:f ~bytes:r.page.bytes r.browser)
      (List.map
         (fun ((p : Discover.page), tree, bytes) ->
           let f = template p in
           {
             Verified.file = f;
             path = p.path;
             url = page_url f;
             tree;
             bytes;
             inputs = ((settings f).text, concepts f);
           })
         shipped)
  in
  if whole_site then Option.iter Cache_dir.sweep kept;
  let shipped =
    List.map2
      (fun ((p : Discover.page), tree, _) (_, (v : Verified.t)) -> (p, tree, v.bytes))
      shipped verified
  in
  let each f = List.concat_map (fun (_, v) -> f v) verified in
  let repairs = leveled (each (fun (v : Verified.t) -> v.repairs))
  and compaction = leveled (each (fun v -> v.compaction)) in
  let checked =
    settings_findings
    @ each (fun v -> v.findings)
    @ Prof.stage "site rules" (fun () ->
        Lfm_check.Catalogue.site (List.map (fun (_, (v : Verified.t)) -> v.summary) verified)
        @ List.concat
            (List.map2
               (fun ((p : Discover.page), _, _) (_, (v : Verified.t)) ->
                 Lfm_check.Site.dates
                   ~fix:"Write dateModified as {{ page.updated }} in the page's jsonld." v.summary
                   (Hashtbl.find_opt days (Model.served ~base_url ~slash p.path)))
               shipped verified))
  in
  let style_errors = engine @ each (fun v -> v.style_error) in
  let downloads =
    List.concat_map
      (fun (t : Lfm_deliver.Product.t) ->
        List.map (fun (path, b) -> { Output.path; body = Bytes b }) t.output)
      products
  in
  let outputs =
    List.map
      (fun ((p : Discover.page), _, bytes) ->
        { Output.path = Model.output_file ~slash p.path; body = Bytes bytes })
      shipped
    @ files @ downloads
  in
  (* deliver.leak: a download folder named by any page. *)
  let leaks =
    Lfm_deliver.Product.leaks products
      (List.map (fun ((p : Discover.page), _, bytes) -> (template p, bytes)) shipped)
  in
  let files_of f =
    List.concat_map
      (fun (t : Lfm_deliver.Product.t) ->
        List.map (fun (path, b) -> { Output.path; body = Bytes b }) (f t))
      products
  in
  let distribution = files_of (fun t -> t.distribution) in
  let previews = files_of (fun t -> t.previews) in
  Option.iter
    (fun send ->
      let frames =
        List.map2
          (fun ((p : Discover.page), _, html) (_, (v : Verified.t)) ->
            {
              path = p.path;
              output = Model.output_file ~slash p.path;
              url = Option.get (page_url (template p));
              html;
              reads = v.reads;
            })
          shipped verified
      in
      send
        {
          frames;
          files = Served.styles served;
          paths = Served.paths served;
          assets = files;
          downloads;
          packages = distribution;
          previews;
        })
    preview;
  (* ── commerce.secrets: in every config value and every text file that ships ── *)
  let secrets =
    Prof.stage "secrets" (fun () ->
        let templates = Hashtbl.create 64 in
        List.iter
          (fun ((p : Discover.page), _, _) ->
            Hashtbl.replace templates (Model.output_file ~slash p.path) (template p))
          shipped;
        Secrets.scan ~par
          ~configs:
            (product_configs
            @ List.filter_map
                (fun (l : Model.page_in) -> if in_scope l.page then Some l.config else None)
                loaded)
          ~template:(Hashtbl.find_opt templates) ~body:(Served.body served) outputs)
  in
  {
    pages = page_count;
    deliverables =
      List.map
        (fun (t : Lfm_deliver.Product.t) ->
          {
            kind = t.kind;
            name = t.name;
            page = t.page;
            editions = t.editions;
            folder =
              Lfm_deliver.Product.folder ~output:(output_dir ?profile project)
                ~distribution:(distribution_dir ?profile project)
                t;
            public = Option.map (fun (p : Lfm_deliver.Product.public) -> p.address) t.public;
            step = t.step;
            stores = t.stores;
            owner = t.owner;
          })
        products;
    outputs;
    distribution;
    previews;
    findings =
      List.concat
        [
          empty;
          root_errs;
          comp_errs;
          cfg_errs;
          model.findings;
          mount_findings;
          schema;
          updated_findings;
          translation_findings;
          List.concat_map
            (fun ((p : Discover.page), r) ->
              match r with Error ds when in_scope p -> ds | _ -> [])
            rendered;
          render_warnings;
          List.concat_map (fun (t : Lfm_deliver.Product.t) -> t.findings) products;
          unsold;
          Lfm_deliver.Product.collisions
            ~reserved:(if whole_site then [] else reserved_paths ~selected loaded)
            products;
          link_findings;
          repairs;
          compaction;
          checked;
          style_errors;
          secrets;
          leaks;
          assets.findings;
          public_findings;
          Prof.stage "formatting" (fun () -> Fmt.unformatted ~par ?profile project);
          brief_findings;
        ];
    briefs;
    dated;
    partial = not whole_site;
    configs;
    mounted =
      List.concat_map
        (fun (dir, prefix) -> List.map (fun (rel, _) -> prefix ^ rel) (Public.listing dir))
        (Mounts.folders mounts);
    verified = fresh;
    images = assets.images;
    hinted = List.fold_left (fun n (_, (v : Verified.t)) -> n + v.hinted) 0 verified;
    sized = List.fold_left (fun n (_, (v : Verified.t)) -> n + v.sized) 0 verified;
    critical = List.length (List.filter (fun (_, (v : Verified.t)) -> v.critical) verified);
    tagged;
    feeds =
      List.length
        (List.filter (fun ((p : Discover.page), v) -> in_scope p && Feed.wanted v) model.pages)
      * Bool.to_int (base_url <> None);
    pages_seen = List.map (fun (_, (v : Verified.t)) -> Lfm_check.Site.page v.summary) verified;
    scored =
      List.map2
        (fun ((p : Discover.page), _, _) (_, (v : Verified.t)) ->
          {
            path = p.path;
            intensity = (settings (template p)).intensity;
            scores = (Lfm_check.Site.page v.summary).scores;
          })
        shipped verified;
  }

let compile ?schedule ?preview ?profile ?(par = Lfm_par.sequential) ?(today = Lfm_base.Day.today ())
    (project : Discover.project) =
  (* One day for the whole compile: research dates and every page's key agree on it. *)
  let scope = match project with Standalone p -> p.dir | Site { root; _ } -> root in
  Stage.run ~scope ~ambient:(ambient ?profile today) @@ fun () ->
  pipeline ?schedule ?preview ?profile ~par ~today project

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
      let rules =
        List.map (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule) (compile p).findings
      in
      List.mem "config.invalid" rules
      && (not (List.mem "links.unknown" rules))
      && not (List.mem "template.unused" rules)
  | Error _ -> false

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
            {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"><meta property="og:type" content="website"><meta property="og:url" content="{{ page.url }}"><meta property="og:title" content="{{ page.title }}"><meta property="og:image" content="{{ page.socialImage.src }}"></head><body><main><h1>T</h1><p>x</p><button type="button">Show the price</button></main></body></html>|}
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
    "a compile again answers from memory, a new process from .lfm/pages, both equal to a fresh \
     one; what a page read is verified again when it changes [budget 2000ms: ten compiles]" =
  Lfm_testkit.with_temp_dir "lfm-again" @@ fun root ->
  let write rel s = Fs.write_atomic (Filename.concat root rel) s in
  write "lfm-root.json"
    {|{"url":"https://again.test","language":"en","description":"A test page."}|};
  write "_public/site.css" "p{color:#123456}";
  write "_public/app.js" "document.body.dataset.ready = '1';";
  let page head =
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}">|}
    ^ head ^ {|</head><body><main><h1>{{ page.title }}</h1><p>Text.</p></main></body></html>|}
  in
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
  let forget () = forget root in
  let first = compile () in
  let again = compile () in
  (* A new process: nothing in memory, every page's result in the folder. *)
  Stage.forget root;
  let disk = compile () in
  let kept = Filename.concat root ".lfm/pages" in
  let entries () = List.sort compare (Fs.entries kept) in
  let three = entries () in
  (* A damaged entry is a miss, made again; the others still answer. *)
  let damaged = Filename.concat kept (List.hd three) in
  Fs.write_atomic damaged (String.map (fun c -> if c = 'a' then 'b' else c) (Fs.read_exn damaged));
  Stage.forget root;
  let repaired = compile () in
  write "b/page.html" (page {|<meta name="robots" content="noindex">|});
  Stage.forget root;
  let edited = compile () in
  (* The edited page's old result is swept: one entry per page. *)
  let swept = List.length (entries ()) = 3 && entries () <> three in
  forget ();
  let edited_fresh = compile () in
  write "_public/site.css" "p{color:#654321}";
  let loaded = compile () in
  let loaded_again = compile () in
  write "_public/app.js" "document.body.dataset.ready = '2';";
  let script = compile () in
  write "c/lfm.json" {|{"title":"Page C, renamed"}|};
  let config = compile () in
  first.verified = 3 && again.verified = 0 && same first again && disk.verified = 0
  && same first disk
  && List.length three = 3
  && repaired.verified = 1 && same first repaired && edited.verified = 1 && swept
  && edited_fresh.verified = 3 && same edited edited_fresh
  (* A stylesheet not named by its content may be loaded by any page or stylesheet: all again. *)
  && loaded.verified = 3
  && loaded_again.verified = 0
  (* A script is read by the checks, recorded, and compared again: only the page that loads it. *)
  && script.verified = 1
  && config.verified = 1

let%test
    "the kept pages never outlive what they were made from: files changed between processes, a new \
     day, a forged entry, one page compiled alone, edits in one process [budget 3000ms: fifteen \
     compiles]" =
  Lfm_testkit.with_temp_dir "lfm-kept" @@ fun root ->
  let write rel s = Fs.write_atomic (Filename.concat root rel) s in
  write "lfm-root.json" {|{"url":"https://kept.test","language":"en","description":"A test page."}|};
  write "_public/data.json" {|{"n":1}|};
  let page body =
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>{{ page.title }}</h1>|}
    ^ body ^ "</main></body></html>"
  in
  List.iter
    (fun d ->
      write (d ^ "/lfm.json") (Printf.sprintf {|{"title":"Page %s"}|} d);
      write (d ^ "/page.html")
        (page
           (if d = "a" then
              {|<p id=n>-</p><script type="module">fetch('/data.json').then(r => r.json()).then(j => { document.getElementById('n').textContent = 'Read ' + j.n + ' times, carefully.' })</script>|}
            else "<p>Text.</p>")))
    [ "a"; "b"; "c" ];
  let day = Lfm_base.Day.carry 2026 12 21 in
  let compile ?(today = day) ?(scope = []) () =
    match Discover.discover Project.fs root with
    | Ok (Site s) when scope <> [] -> compile ~today (Site { s with scope })
    | Ok p -> compile ~today p
    | Error _ -> failwith "no site"
  in
  (* A new process: nothing in memory. A cold compile: nothing in the folder either. *)
  let fresh ?today () =
    Stage.forget root;
    compile ?today ()
  in
  let cold ?today () =
    forget root;
    compile ?today ()
  in
  let same (x : result) (y : result) = x.findings = y.findings && x.outputs = y.outputs in
  let kept = Filename.concat root ".lfm/pages" in
  let entries () = List.length (Fs.entries kept) in
  let first = cold () in
  (* A file a page's script read changes while no lfm runs: that page again, as cold. *)
  write "_public/data.json" {|{"n":2}|};
  let read = fresh () in
  let read_cold = cold () in
  (* Another day: every page again, the old entries swept. *)
  let tomorrow = Lfm_base.Day.carry 2026 12 22 in
  let next_day = fresh ~today:tomorrow () in
  let swept = entries () = 3 in
  (* A forged entry whose digest holds but whose payload is not lfm's: a miss, not a crash. *)
  let forged =
    let name = List.hd (Fs.entries kept) in
    let payload = "not a marshalled value" in
    Fs.write_atomic (Filename.concat kept name) (Digest.BLAKE128.string payload ^ payload);
    fresh ~today:tomorrow ()
  in
  (* One page compiled alone answers from the folder and sweeps nothing. *)
  Stage.forget root;
  let alone = compile ~today:tomorrow ~scope:[ "b" ] () in
  let kept_all = entries () = 3 in
  (* Edits in one process (lfm dev): unchanged pages answer from memory, still named, so each
     compile keeps one entry per page. *)
  List.iter
    (fun n ->
      write "b/page.html" (page (Printf.sprintf "<p>Edit %d.</p>" n));
      ignore (compile ~today:tomorrow ()))
    [ 1; 2; 3 ];
  let dev_bounded = entries () = 3 in
  let after_edits = fresh ~today:tomorrow () in
  let after_edits_cold = cold ~today:tomorrow () in
  first.verified = 3 && read.verified = 1 && same read read_cold
  && (not (same first read))
  && next_day.verified = 3 && swept && forged.verified = 1 && alone.verified = 0 && kept_all
  && dev_bounded && after_edits.verified = 0 && same after_edits after_edits_cold

let%test
    "images get loading hints from where they render, and the report counts them [budget 400ms: \
     one compile]" =
  let svg =
    {|<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="630"><rect width="1200" height="630" fill="#123"/></svg>|}
  in
  match
    compile_page
      ~files:
        [
          ( "lfm.json",
            {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev","assets":"efficient"}|}
          );
          ("hero.svg", svg);
          ( "page.html",
            {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title></head><body style="margin:0"><main><h1>T</h1><img src="hero.svg" alt="The hero" width="1200" height="630" style="width:100%;height:auto"><div style="height:3000px"></div><img src="hero.svg" alt="Further down" width="600" height="315"></main></body></html>|}
          );
        ]
  with
  | Some r ->
      r.hinted = 2
      && List.exists
           (fun (o : Output.t) ->
             match o.body with
             | Bytes b ->
                 Lfm_base.Text.contains b
                   {|alt="The hero" width=1200 height=630 style=width:100%;height:auto fetchpriority=high|}
                 && Lfm_base.Text.contains b
                      {|alt="Further down" width=600 height=315 loading=lazy|}
             | Link _ | Copy _ -> false)
           r.outputs
  | None -> false

let%test
    "an unsized image gets its file's size, the report counts it, and a fresh compile ships the \
     same bytes [budget 600ms: two compiles]" =
  Lfm_testkit.with_temp_dir "lfm-sized" @@ fun root ->
  let png =
    Option.get
      (Base64.decode
         "iVBORw0KGgoAAAANSUhEUgAAAEAAAAAwCAIAAAAuKetIAAAAaElEQVR4nNXOQREAIAzAsFJJaEIsshCxB9coyLpnUyZxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEidxEufvwNQDZ/IBvpuR8cQAAAAASUVORK5CYII=")
  in
  List.iter
    (fun (rel, s) -> Fs.write_atomic (Filename.concat root rel) (canonical rel s))
    [
      ( "lfm.json",
        {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev","assets":"efficient"}|}
      );
      ("a.png", png);
      ( "page.html",
        {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title></head><body><main><h1>T</h1><img src="a.png" alt="Unsized"><img src="a.png" alt="Half" width="64"></main></body></html>|}
      );
    ];
  let run () =
    match Lfm_site.Discover.discover Project.fs root with
    | Ok p -> Some (compile p)
    | Error _ -> None
  in
  let pages (r : result) =
    List.filter_map
      (fun (o : Output.t) ->
        match o.body with Bytes b -> Some (o.path, b) | Link _ | Copy _ -> None)
      r.outputs
  in
  match run () with
  | None -> false
  | Some first -> (
      forget root;
      match run () with
      | None -> false
      | Some again ->
          (* The metrics simulate the load that ships: the sized image shifts nothing. *)
          let named id =
            List.filter (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = id) first.findings
          in
          first.sized = 1 && again.sized = 1
          && pages first = pages again
          && List.length (named "perf.images") = 1
          && (not
                (List.exists
                   (fun (d : Diagnostic.t) -> String.starts_with ~prefix:"CLS" d.message)
                   first.findings))
          && List.exists
               (fun (_, b) ->
                 Text.contains b {|alt=Unsized width=64 height=48|}
                 && Text.contains b {|alt=Half width=64>|})
               (pages first))

let%test
    "a blocking stylesheet ships its first screen's rules inline, verified [budget 600ms: one \
     compile, styled twice]" =
  let css =
    ".hero{min-height:60vh;background:#123;color:#fff}.hero h1{font-size:2.5rem}.far{padding:4rem}"
    ^ String.concat "" (List.init 300 (fun k -> Printf.sprintf ".u%d{color:#%03x}" k k))
  in
  match
    compile_page
      ~files:
        [
          ( "lfm.json",
            {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev","assets":"efficient"}|}
          );
          ("page.css", css);
          ( "page.html",
            {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title></head><body><main><section class="hero"><h1>The offer</h1><a href="#far">Read on</a></section><div style="height:2000px"></div><section class="far" id="far"><p>Later</p></section></main></body></html>|}
          );
        ]
  with
  | Some r ->
      let page =
        List.find_map
          (fun (o : Output.t) ->
            match o.body with Bytes b when Lfm_base.Text.contains b "<main>" -> Some b | _ -> None)
          r.outputs
      in
      r.critical = 1
      && (match page with
        | Some b ->
            let has = Lfm_base.Text.contains b in
            has "<style>.hero{"
            && has "media=print onload=\"this.media="
            && has "<noscript><link rel=stylesheet"
            && not (has ".u17{")
        | None -> false)
      (* The style rules ran on the page as it ships: its model lines up with the inserted rules. *)
      && not
           (List.exists
              (fun (f : Lfm_base.Diagnostic.t) ->
                List.mem
                  (Lfm_base.Rule_id.to_string f.rule)
                  [ "critical.split"; "build.engine"; "lfm.internal" ])
              r.findings)
  | None -> false

let%test
    "a split that would change the first screen keeps the stylesheet blocking, and says why \
     [budget 600ms: one compile, styled twice]" =
  let css =
    "body{margin:0}.row{display:grid;grid-template-columns:1fr \
     auto}.wide{width:300px}.top{background:#123;color:#fff}"
    ^ String.concat "" (List.init 300 (fun k -> Printf.sprintf ".u%d{color:#%03x}" k k))
  in
  match
    compile_page
      ~files:
        [
          ( "lfm.json",
            {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev","assets":"efficient"}|}
          );
          ("page.css", css);
          ( "page.html",
            {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title></head><body><main class="row"><h1 class="top">The offer</h1><div><div style="height:1200px"></div><p class="wide">Further down</p></div></main></body></html>|}
          );
        ]
  with
  | Some r ->
      r.critical = 0
      && List.exists
           (fun (f : Lfm_base.Diagnostic.t) ->
             Lfm_base.Rule_id.to_string f.rule = "critical.split"
             && Lfm_base.Text.contains f.message "keeps blocking its first paint: at")
           r.findings
  | None -> false

(* A valid RGB PNG of [w] × [h] grey pixels, with [chunks] (type, data) after its header: what the
   image engines read and encode as a real file. *)
let%fixture png ?(chunks = []) w h =
  let be32 n = String.init 4 (fun k -> Char.chr ((n lsr (8 * (3 - k))) land 0xff)) in
  let chunk kind data =
    be32 (String.length data)
    ^ kind ^ data
    ^ be32 (Int32.to_int (Zip.crc32 (kind ^ data)) land 0xffffffff)
  in
  let raw = String.concat "" (List.init h (fun _ -> "\000" ^ String.make (3 * w) '\128')) in
  let adler =
    let a = ref 1 and b = ref 0 in
    String.iter
      (fun c ->
        a := (!a + Char.code c) mod 65521;
        b := (!b + !a) mod 65521)
      raw;
    (!b lsl 16) lor !a
  in
  let n = String.length raw in
  let stored =
    "\x78\x01\x01"
    ^ String.init 2 (fun k -> Char.chr ((n lsr (8 * k)) land 0xff))
    ^ String.init 2 (fun k -> Char.chr ((lnot n lsr (8 * k)) land 0xff))
    ^ raw ^ be32 adler
  in
  "\x89PNG\r\n\x1a\n"
  ^ chunk "IHDR" (be32 w ^ be32 h ^ "\008\002\000\000\000")
  ^ String.concat "" (List.map (fun (k, d) -> chunk k d) chunks)
  ^ chunk "IDAT" stored ^ chunk "IEND" ""

let%test
    "an image whose metadata says generated is held to the concept, cold and from the index \
     [budget 1500ms: two compiles with images encoded]" =
  Lfm_testkit.with_temp_dir "lfm-made" @@ fun root ->
  let xmp =
    "XML:com.adobe.xmp\000\000\000\000\000<x:xmpmeta><rdf:Description \
     Iptc4xmpExt:DigitalSourceType=\"http://cv.iptc.org/newscodes/digitalsourcetype/trainedAlgorithmicMedia\"/></x:xmpmeta>"
  in
  Fs.write_atomic (Filename.concat root "founder.png") (png ~chunks:[ ("iTXt", xmp) ] 8 6);
  Fs.write_atomic (Filename.concat root "sky.png") (png ~chunks:[ ("iTXt", xmp) ] 8 6);
  Fs.write_atomic (Filename.concat root "plain.png") (png 8 6);
  Fs.write_atomic (Filename.concat root "lfm.json")
    {|{"title":"T","description":"A test page.","language":"en","url":"https://t.dev"}|};
  Fs.write_atomic
    (Filename.concat root "page.html")
    {|<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>T</title><meta name="description" content="{{ page.description }}"><link rel="canonical" href="{{ page.url }}"></head><body><main><h1>T</h1><p>x</p><img src="founder.png" alt="Our founder at the bench" width="8" height="6"><img src="sky.png" alt="Stars over a field" width="8" height="6"><img src="plain.png" alt="The baker at work" width="8" height="6"></main></body></html>|};
  let generated () =
    match Lfm_site.Discover.discover Project.fs root with
    | Ok p ->
        let r = compile p in
        List.filter_map
          (fun (d : Diagnostic.t) ->
            if Rule_id.to_string d.rule = "images.generated" then Some d.message else None)
          r.findings
    | Error _ -> [ "no project" ]
  in
  let cold = generated () and warm = generated () in
  cold = warm
  &&
  match cold with
  | [ m ] ->
      Text.contains m "founder"
      && Text.contains m "XMP DigitalSourceType: trainedAlgorithmicMedia"
      && Text.contains m "shows a person (\"founder\")"
  | _ -> false

(* Keep one uninterrupted sequence of warm runs. Its oracle runs the same pipeline outside
   Stage.run, so it neither reads nor populates the incremental memory. *)
let%fixture edit_sequence seed par =
  Lfm_testkit.with_temp_dir "lfm-edits" @@ fun root ->
  let file = Filename.concat root in
  let changes = ref [] in
  let changed rel = changes := file rel :: !changes in
  let write rel s =
    changed rel;
    Fs.write_atomic (file rel) s
  in
  let day = ref (Lfm_base.Day.carry 2026 12 15) in
  let html text =
    {|<!doctype html><html lang="en"><head><title>{{ page.title }}</title></head><body><main><h1>{{ page.title }}</h1>|}
    ^ text ^ "</main></body></html>"
  in
  let add name =
    write (name ^ "/lfm.json") (Printf.sprintf {|{"title":"Page %s"}|} name);
    write (name ^ "/page.html") (html "{{ card() }}")
  in
  write "lfm-root.json" {|{"url":"https://edit.test","language":"en","description":"Test page."}|};
  write "_shared/card/card.html" "<article>{{ tag() }}</article>";
  write "_shared/tag/tag.html" "<p>Today</p>";
  List.iter add [ "a"; "b"; "c"; "d"; "e"; "f"; "g"; "h" ];
  write "a/page.html" (html {|{% for p in site.pages %}<p>{{ p.title }}</p>{% endfor %}|});
  write "b/page.html" (html {|<img src="pic.png" alt="">|});
  write "b/pic.png" (png 6 4);
  write "c/page.css" {|@import "./ink.css";|};
  write "c/ink.css" "p{color:red}";
  let warm () =
    Stage.run ~scope:root ~ambient:(ambient !day) @@ fun () ->
    Stage.snapshot (Snapshot.events ~root ~skip:[] !changes);
    changes := [];
    compile ~par ~today:!day (Result.get_ok (Project.discover root))
  in
  let answer (r : result) =
    let outputs = List.map (fun (o : Output.t) -> (o.path, Output.read o.body)) in
    ( List.map (fun d -> Json.to_string (Diagnostic.to_json d)) r.findings,
      outputs r.outputs,
      outputs r.distribution,
      outputs r.previews,
      r.briefs,
      r.scored,
      r.pages,
      r.partial,
      r.deliverables,
      r.hinted,
      r.sized,
      r.critical )
  in
  let check label =
    let actual = warm () in
    let expected = pipeline ~par ~today:!day (Result.get_ok (Discover.discover Project.fs root)) in
    if answer actual <> answer expected then failwith ("incremental difference after " ^ label);
    if label = "midnight" && actual.verified <> expected.verified then failwith "stale date"
  in
  check "initial build";
  let random = Random.State.make [| seed |] in
  let edit rel text () =
    write rel text;
    check rel
  in
  let edits =
    [
      edit "e/page.html" (html "<p>After</p>");
      edit "_shared/tag/tag.html" "<p>Tomorrow</p>";
      edit "g/lfm.json" {|{"title":"Updated"}|};
      edit "b/pic.png" (png 9 5);
      edit "c/ink.css" "p{color:tan}";
      edit "e/concept.md" "# Concept";
      (fun () ->
        write "f/data.json" "[1]";
        edit "f/page.js" {|import data from './data.json'; console.log(data)|} ();
        edit "f/data.json" "[2]" ());
      (fun () ->
        add "new";
        check "added";
        Sys.rename (file "new") (file "moved");
        changed "new";
        changed "moved";
        check "renamed";
        Fs.rm_rf (file "moved");
        changed "moved";
        check "removed");
      (fun () ->
        day := Lfm_base.Day.add !day 1;
        check "midnight");
      (fun () ->
        let pending = Atomic.make true in
        let during path _ =
          if path = file "d/page.css" && Atomic.compare_and_set pending true false then
            write "d/page.html" (html "<p>Saved again</p>")
        in
        write "d/page.html" (html "<p>Saving</p>");
        write "d/page.css" "p{color:red}";
        ignore (Fs.observing_with (Some during) warm);
        if Atomic.get pending then failwith "edit did not run";
        check "rewrite during compile");
    ]
  in
  List.map (fun f -> (Random.State.bits random, f)) edits
  |> List.sort (fun (a, _) (b, _) -> Int.compare a b)
  |> List.iter (fun (_, f) -> f ());
  Stage.forget root;
  true

let%prop
    "after every edit a warm site equals a cold compile on one and all domains [budget 20000ms: \
     116 site compiles, images and scripts]" =
  Fennec_hunt_prop.forall ~count:2 (Fennec_hunt_prop.Gen.int_range 0 1000000) (fun seed ->
      edit_sequence seed Lfm_par.sequential && Lfm_par.run (edit_sequence seed))
