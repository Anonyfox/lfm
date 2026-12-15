(* Stage 5 of a media run: every reference placed, inline or as a content-hashed file under
   /_assets/, the pages rewritten in parallel. What the rewrite writes (files, copies, data URLs,
   manifests) goes through the state's lock; everything else it reads was decided before. *)
open Lfm_base
module H = Lfm_html.Html
module A = H.Attr
module Url = Lfm_site.Url
module S = Media_state
module R = Media_resolve
module P = Media_plan

type t = {
  findings : Diagnostic.t list;
  pages : (string * H.node list) list;
  css : (string * string) list;
  files : Output.t list;
  shipped : (string * Lfm_check.Page.shipped) list;
  made : (string * Lfm_native.Provenance.t) list;
  previews : (string * string) list;
}

(* What placing reads and records: the decided plan, and the tables the rewrite fills under the
   state's lock (files, what ships, each source's variants). *)
type placer = {
  st : S.t;
  warnings : Diagnostic.t list ref;
  mutable checks : (placer -> S.page -> bool) list;
  res : R.t;
  plan : P.t;
  mode : Bundling.mode;
  asset_url : string -> string;
  absolute_url : string -> string;
      (** Platforms fetch a share image from its absolute URL; without the site's url it stays a
          path and the sharing checks report it. *)
  files : (string, Output.body) Hashtbl.t;
  shipped : (string, Lfm_check.Page.shipped) Hashtbl.t;
      (** What each image file is as it ships, for the checks: its size and pixels. *)
  by_source : (string, (int * string) list) Hashtbl.t;  (** Each source's variants as they ship. *)
  of_variant : (string, string) Hashtbl.t;  (** Which source each placed variant comes from. *)
  source_pixels : (string, (int * int) option) Hashtbl.t;
  source_made : (string, Lfm_native.Provenance.t) Hashtbl.t;
      (** What each source's metadata says it is: encoding drops it, so it is kept here. *)
  made : (string, Lfm_native.Provenance.t) Hashtbl.t;
      (** By output path, or by the data: URL an image is inlined as. *)
  copied : (string, string) Hashtbl.t;
  data_urls : (string, string option) Hashtbl.t;
  titles : (string, string) Hashtbl.t;
  manifests : (string, string) Hashtbl.t;
  ships : (string, Refs.kind) Hashtbl.t;
      (** Each local file that ships at an address of its own, by what references it. *)
}

let pixels (s : S.source) =
  match s.info with
  | Some (Ok i) when i.format <> Lfm_native.Image.Svg -> Some (i.width, i.height)
  | _ -> None

let provenance (s : S.source) =
  match s.info with Some (Ok i) -> i.provenance | _ -> Lfm_native.Provenance.Unknown

let prepared = Stage.create ()

let placer st res plan ~mode ~site pages =
  let titles = Hashtbl.create 4 in
  List.iter
    (fun (p : S.page) ->
      match R.icon_of res p with
      | Some src when not (Hashtbl.mem titles src) ->
          Option.iter (Hashtbl.add titles src) (Head.title p.html)
      | _ -> ())
    (R.home_first pages);
  let source_pixels, source_made, ships =
    Stage.get ~equal:( == ) prepared "" (P.generation plan) @@ fun () ->
    let source_pixels = Hashtbl.create 32 and source_made = Hashtbl.create 32 in
    List.iter
      (fun (s : S.source) ->
        Hashtbl.replace source_pixels s.abs (pixels s);
        Hashtbl.replace source_made s.abs (provenance s))
      (S.all st);
    let ships = Hashtbl.create 64 in
    List.iter
      (fun (abs, (kind : Refs.kind)) ->
        match kind with
        | Img | Candidates -> ()
        | _ -> if not (Hashtbl.mem ships abs) then Hashtbl.replace ships abs kind)
      (R.others res);
    (source_pixels, source_made, ships)
  in
  {
    st;
    warnings = ref [];
    checks = [];
    res;
    plan;
    mode;
    asset_url = (fun name -> Url.base_path site ^ Output.asset name);
    absolute_url = Url.absolute site;
    files = Hashtbl.create 32;
    shipped = Hashtbl.create 32;
    by_source = Hashtbl.create 32;
    of_variant = Hashtbl.create 32;
    source_pixels;
    source_made;
    made = Hashtbl.create 32;
    copied = Hashtbl.create 16;
    data_urls = Hashtbl.create 16;
    titles;
    manifests = Hashtbl.create 4;
    ships;
  }

let locked pl f = S.locked pl.st f

(* What the source says it is, under the address it ships at; under the lock. *)
let made_as pl key src =
  match Hashtbl.find_opt pl.source_made src with
  | Some Lfm_native.Provenance.Unknown | None -> ()
  | Some p -> Hashtbl.replace pl.made key p

(* A variant shipped as a file of its own; under the lock. *)
let ship pl (v : Variant.t) =
  Hashtbl.replace pl.files (Output.asset v.name) (Output.Link (Output.file v.cache_file));
  let px =
    match Variant.box v with
    | Some box -> Some box
    | None ->
        Option.map
          (fun (w, h) ->
            (v.width, Float.to_int (Float.round (float v.width *. float h /. float (max 1 w)))))
          (Option.join (Hashtbl.find_opt pl.source_pixels v.src))
  in
  Hashtbl.replace pl.shipped (Output.asset v.name) { Lfm_check.Page.bytes = v.bytes; pixels = px };
  made_as pl (Output.asset v.name) v.src;
  Hashtbl.replace pl.of_variant (Output.asset v.name) v.src;
  Hashtbl.replace pl.by_source v.src
    ((v.width, v.cache_file) :: Option.value ~default:[] (Hashtbl.find_opt pl.by_source v.src));
  pl.asset_url v.name

let as_file pl v = locked pl (fun () -> ship pl v)

(* A source shipped as it is, under a content-hashed name, once. *)
let copy pl (s : S.source) =
  let d = S.digest pl.st s in
  locked pl @@ fun () ->
  match Hashtbl.find_opt pl.copied s.abs with
  | Some url -> url
  | None ->
      let name =
        Printf.sprintf "%s-%s%s" (Ext.stem s.display) (String.sub d 0 10) (Ext.suffix s.display)
      in
      Hashtbl.replace pl.files (Output.asset name) (Output.Copy { src = s.abs; stamp = s.stamp });
      made_as pl (Output.asset name) s.abs;
      (match Fs.stat s.abs with
      | st ->
          Hashtbl.replace pl.shipped (Output.asset name)
            { Lfm_check.Page.bytes = st.st_size; pixels = pixels s }
      | exception Unix.Unix_error _ -> ());
      let url = pl.asset_url name in
      Hashtbl.replace pl.copied s.abs url;
      url

(* An inlined file is read and encoded once, however many pages inline it (Compact mode inlines
   shared items on every page): made outside the lock, kept under it. *)
let memo_url pl key make =
  match locked pl (fun () -> Hashtbl.find_opt pl.data_urls key) with
  | Some u -> u
  | None ->
      let u = make () in
      locked pl (fun () -> Hashtbl.replace pl.data_urls key u);
      u

(* A file gone since planning is never an empty data: URL: it ships as a file, whose missing bytes
   then fail the publish with their path. *)
let file_data_url pl (s : S.source) =
  match
    memo_url pl s.abs (fun () ->
        Option.map
          (fun b -> "data:" ^ Ext.mime s.display ^ ";base64," ^ Base64.encode b)
          (Fs.read s.abs))
  with
  | Some u ->
      locked pl (fun () -> made_as pl u s.abs);
      u
  | None -> copy pl s

let variant_data_url pl (v : Variant.t) =
  match memo_url pl v.cache_file (fun () -> Variant.data_url v) with
  | Some u ->
      locked pl (fun () -> made_as pl u v.src);
      u
  | None -> as_file pl v

(* An image shipped as it is (SVG, animated GIF) is inlined by the same rule as an encoded one. *)
let inline_copy pl ~shared (s : S.source) =
  let size = match Fs.stat s.abs with st -> st.st_size | exception Unix.Unix_error _ -> max_int in
  Ext.image s.display && Bundling.inline pl.mode ~shared ~bytes:size

let inline_variant pl ~shared (v : Variant.t) =
  Variant.ok v && Bundling.inline pl.mode ~shared ~bytes:v.bytes

let shared pl abs = List.length (S.source pl.st abs).pages > 1

(* The plan is shared. Record only the answers used in this page, including a failed
   resolution and whether another page shares a source. Checks close over the question
   and its answer, never the old plan or site. *)
let read pl p ask =
  let value = ask pl p in
  pl.checks <- (fun current page -> compare (ask current page) value = 0) :: pl.checks;
  value

let lookup pl p ?(social = false) ~origin ~dir raw =
  read pl p (fun pl p ->
      R.lookup pl.res ?social:(if social then Some p else None) p ~origin ~dir raw)

let source pl abs =
  let s = S.source pl.st abs in
  (s.display, s.info, s.stamp, shared pl abs)

let other pl p abs kind = fst (read pl p (fun pl _ -> (P.other pl.plan abs kind, source pl abs)))

(* A reference other than an <img>'s src: where what it names ships, or [None] to leave it. *)
let place_other pl p (abs, (kind : Refs.kind)) frag =
  match (other pl p abs kind, kind) with
  | Some (Single v), Social when Variant.ok v -> Some (pl.absolute_url (as_file pl v))
  | Some (Single v), Picture when Variant.ok v && inline_variant pl ~shared:(shared pl abs) v ->
      Some (variant_data_url pl v)
  | Some (Single v), _ when Variant.ok v -> Some (as_file pl v ^ frag)
  | Some (Copied s), Social -> Some (pl.absolute_url (copy pl s))
  | Some (Copied s), Picture when frag = "" && inline_copy pl ~shared:(shared pl abs) s ->
      Some (file_data_url pl s)
  | Some (Copied s), _ -> Some (copy pl s ^ frag)
  | _ -> None

(* One manifest per icon source, named after the first page that uses it (the home page first). *)
let manifest_name pl src = Option.value ~default:"Site" (Hashtbl.find_opt pl.titles src)

let manifest_for pl src set =
  locked pl @@ fun () ->
  match Hashtbl.find_opt pl.manifests src with
  | Some url -> url
  | None ->
      let name = manifest_name pl src in
      let icon (v : Variant.t) maskable = (ship pl v, v.width, maskable) in
      let body =
        Icons.manifest ~name
          ~icons:[ icon set.Icons.png192 false; icon set.png512 false; icon set.maskable true ]
      in
      let file =
        Printf.sprintf "manifest-%s.webmanifest"
          (String.sub (Digest.to_hex (Digest.string body)) 0 10)
      in
      Hashtbl.replace pl.files (Output.asset file) (Output.Bytes body);
      let url = pl.asset_url file in
      Hashtbl.replace pl.manifests src url;
      url

(* Resource hints: a hint makes nothing ship. One to a local file that ships at an address of its
   own (something else uses it) is pointed there; any other is removed and reported. *)
let hints pl (p : S.page) html =
  let hinted = [ "preload"; "prefetch"; "modulepreload" ] in
  let rec go ~dir nodes =
    List.filter_map
      (function
        | H.Origin (o, kids) -> Some (H.origin o (go ~dir:(R.dir_of pl.res p o) kids))
        | H.Element e as n
          when e.name = "link" && List.exists (fun r -> List.mem r hinted) (A.tokens e.attrs "rel")
          -> (
            match Option.map H.unescape (A.get e.attrs "href") with
            | Some raw when Refs.local raw -> (
                let path, frag = Refs.split raw in
                let abs = Fs.absolute (Filename.concat dir (Lfm_base.Href.percent_decode path)) in
                let url =
                  match read pl p (fun current _ -> Hashtbl.find_opt current.ships abs) with
                  | Some kind -> place_other pl p (abs, kind) frag
                  | None -> None
                in
                match url with
                | Some u when not (String.starts_with ~prefix:"data:" u) ->
                    Some (H.with_attrs n (A.set "href" (H.escape_text u) e.attrs))
                | _ ->
                    locked pl (fun () ->
                        (fun d -> pl.warnings := d :: !(pl.warnings))
                          (Rule.at Compile_rules.hint e.at.file ~line:e.at.line
                             (Printf.sprintf
                                "The %s hint names %s, which ships at no address of its own; lfm \
                                 removed it."
                                (String.concat " " (A.tokens e.attrs "rel"))
                                (Text.quote raw))
                             ~fix:
                               "Delete the hint: lfm loads the page's CSS and JavaScript itself; \
                                for the first image, set fetchpriority=\"high\" on its <img>."));
                    None)
            | _ -> Some n)
        | H.Element e as n -> Some (H.with_children n (go ~dir e.children))
        | n -> Some n)
      nodes
  in
  go ~dir:p.dir html

(* An <img>'s src (and srcset): a file, a data: URL, or responsive variants. *)
let img pl (p : S.page) ~dir ~origin attrs =
  match A.get attrs "src" with
  | Some u when Refs.local u -> (
      match lookup pl p ~origin ~dir u with
      | Error () -> attrs
      | Ok (abs, frag) -> (
          (* An inlined image is one variant: srcset is for files. An authored srcset keeps its
             image a file, except in compact, where everything is inline. *)
          let may_inline = (not (A.mem attrs "srcset")) || pl.mode = Compact in
          let inlined src = A.set "src" src (A.remove [ "srcset"; "sizes" ] attrs) in
          match fst (read pl p (fun pl p -> (P.img pl.plan p abs attrs, source pl abs))) with
          | Some (Copied s) when may_inline && frag = "" && inline_copy pl ~shared:(shared pl abs) s
            ->
              inlined (file_data_url pl s)
          | Some (Copied s) -> A.set "src" (copy pl s ^ frag) attrs
          | Some (Single v) when Variant.ok v ->
              if may_inline && inline_variant pl ~shared:(shared pl abs) v then
                inlined (variant_data_url pl v)
              else A.set "src" (as_file pl v) attrs
          | Some (Variants (vs, fallback)) when List.for_all (fun (v, _) -> Variant.ok v) vs ->
              let largest =
                List.fold_left
                  (fun (m : Variant.t) ((v : Variant.t), _) -> if v.width > m.width then v else m)
                  fallback vs
              in
              if inline_variant pl ~shared:(shared pl abs) largest then
                inlined (variant_data_url pl largest)
              else
                A.set "src" (as_file pl fallback) attrs
                |> A.set "srcset"
                     (String.concat ", " (List.map (fun (v, d) -> as_file pl v ^ " " ^ d) vs))
          | _ -> attrs))
  | _ -> attrs

(* Candidates that became WebP change what a <source> offers. *)
let source_type pl (p : S.page) ~dir ~origin attrs =
  match (A.get attrs "type", A.get attrs "srcset") with
  | Some t, Some set
    when List.mem (String.lowercase_ascii (String.trim t)) [ "image/jpeg"; "image/png" ] ->
      let webp (u, _) =
        Refs.local u
        &&
        match lookup pl p ~origin ~dir u with
        | Ok (abs, _) -> (
            match other pl p abs Refs.Candidates with Some (Single _) -> true | _ -> false)
        | Error () -> false
      in
      let cands = Refs.candidates set in
      if cands <> [] && List.for_all webp cands then A.set "type" "image/webp" attrs else attrs
  | _ -> attrs

(* The share image's real size, so platforms lay out the preview before fetching it. *)
let og_size_metas og_size html =
  let metas = Head.metas html in
  match og_size with
  | Some (w, h) when not (Hashtbl.mem metas "og:image:width" || Hashtbl.mem metas "og:image:height")
    ->
      Head.insert
        ~after:(fun k -> k = Some "og:image")
        [
          Head.meta "property" "og:image:width" (string_of_int w);
          Head.meta "property" "og:image:height" (string_of_int h);
        ]
        html
  | _ -> html

(* Icons: the links this page lacks, from its icon's set. *)
let icon_links pl (p : S.page) html =
  match read pl p (fun pl p -> R.icon_of pl.res p) with
  | Some src -> (
      match
        fst
          (read pl p (fun pl p ->
               (P.icons pl.plan src, (source pl src, R.own_icon pl.res p, manifest_name pl src))))
      with
      | Some set when List.for_all Variant.ok (Icons.to_list set) ->
          let own = R.own_icon pl.res p and svg = Ext.svg (S.source pl.st src).display in
          let links =
            Icons.links ~has:(Head.links html) ~authored_svg:(own && svg) ~ico:(as_file pl set.ico)
              ~svg:(if (not own) && svg then Some (copy pl (S.source pl.st src)) else None)
              ~apple:(as_file pl set.apple) ~manifest:(manifest_for pl src set)
          in
          if links = [] then html else fst (Refs.append_to "head" links html)
      | _ -> html)
  | None -> html

(* One page with every reference placed. *)
let rewrite pl (p : S.page) =
  let og_size = ref None in
  let el ~dir ~origin name attrs =
    match name with
    | "img" -> img pl p ~dir ~origin attrs
    | "source" -> source_type pl p ~dir ~origin attrs
    | _ -> attrs
  in
  let f ~dir ~origin ~kind u =
    let raw = H.unescape u in
    if kind = Refs.Img || not (Refs.local raw) then u
    else
      match lookup pl p ~social:(kind = Refs.Social) ~origin ~dir raw with
      | Error () -> u
      | Ok (abs, frag) -> (
          (if kind = Refs.Social && !og_size = None then
             match other pl p abs kind with
             | Some (Single v) when Variant.ok v -> og_size := Variant.box v
             | Some (Copied { info = Some (Ok i); _ }) -> og_size := Some (i.width, i.height)
             | _ -> ());
          match place_other pl p (abs, kind) frag with Some url -> H.escape_text url | None -> u)
  in
  let html = Refs.walk ~dir_of:(R.dir_of pl.res p) ~el ~f ~origin:"" p.html in
  let html = hints pl p html in
  let html = og_size_metas !og_size html in
  (p.path, icon_links pl p html)

(* Each stylesheet url()'s final address, by its placeholder. *)
let css_urls pl =
  List.map
    (fun ((u : Lfm_native.Css.url), target) ->
      let url =
        match target with
        | None -> u.url
        | Some (abs, frag) -> (
            match P.other pl.plan abs (R.css_kind abs) with
            | Some (Single v) when Variant.ok v ->
                if inline_variant pl ~shared:false v then variant_data_url pl v
                else as_file pl v ^ frag
            | Some (Copied s) when frag = "" && (pl.mode = Compact || inline_copy pl ~shared:false s)
              ->
                file_data_url pl s
            | Some (Copied s) -> copy pl s ^ frag
            | _ -> u.url)
      in
      (u.placeholder, url))
    (R.css pl.res)

let rewritten = Stage.create ()
let collected = Stage.create ()

(* A page contributes its tree and its own files. Replaying a contribution must also account
   for every variant used to choose the smallest preview, and for removed references. *)
let contribution pl ~site (p : S.page) =
  let title = Option.map (manifest_name pl) (R.icon_of pl.res p) in
  let valid_value (_, (generation, checks)) =
    generation == P.generation pl.plan || List.for_all (fun check -> check pl p) checks
  in
  fst
    (Stage.get ~valid_value rewritten p.path (site, pl.mode, p.dir, p.html, title) (fun () ->
         let local =
           {
             pl with
             checks = [];
             files = Hashtbl.create 32;
             shipped = Hashtbl.create 32;
             made = Hashtbl.create 8;
             by_source = Hashtbl.create 8;
             of_variant = Hashtbl.create 8;
             manifests = Hashtbl.create 1;
             copied = Hashtbl.create 8;
             warnings = ref [];
           }
         in
         let page = rewrite local p in
         ( ( page,
             local.files,
             local.shipped,
             local.made,
             local.by_source,
             local.of_variant,
             List.rev !(local.warnings) ),
           (P.generation pl.plan, List.rev local.checks) )))

let run ?(par = Lfm_par.sequential) st (res : R.t) (plan : P.t) ~(mode : Bundling.mode) ~site
    (pages : S.page list) =
  let pl = placer st res plan ~mode ~site pages in
  let parts = Prof.stage "    rewrite" (fun () -> Lfm_par.map par (contribution pl ~site) pages) in
  let pages = List.map (fun (page, _, _, _, _, _, _) -> page) parts in
  let contributions = List.map (fun (_, a, b, c, d, e, _) -> (a, b, c, d, e)) parts in
  let equal (g, m, x) (g', m', y) = g == g' && m = m' && compare x y = 0 in
  let assets =
    Stage.get ~equal collected "" (P.generation plan, mode, contributions) @@ fun () ->
    (* /favicon.ico at the output's root, where crawlers look: the site's icon. *)
    (match Option.bind (R.site_icon res) (P.icons plan) with
    | Some set when Variant.ok set.Icons.ico ->
        Hashtbl.replace pl.files "favicon.ico" (Output.Link (Output.file set.ico.cache_file))
    | _ -> ());
    let merge dst src = Hashtbl.iter (Hashtbl.replace dst) src in
    List.iter
      (fun (files, shipped, made, by_source, of_variant) ->
        merge pl.files files;
        merge pl.shipped shipped;
        merge pl.made made;
        merge pl.of_variant of_variant;
        Hashtbl.iter
          (fun src variants ->
            Hashtbl.replace pl.by_source src
              (variants @ Option.value ~default:[] (Hashtbl.find_opt pl.by_source src)))
          by_source)
      contributions;
    let css = css_urls pl in
    {
      pages = [];
      findings = [];
      css;
      files =
        Hashtbl.fold (fun path body acc -> { Output.path; body } :: acc) pl.files []
        |> List.sort compare;
      shipped = Hashtbl.fold (fun k v acc -> (k, v) :: acc) pl.shipped [];
      made = Hashtbl.fold (fun k v acc -> (k, v) :: acc) pl.made [];
      previews =
        Hashtbl.fold
          (fun path src acc ->
            match
              List.sort compare (Option.value ~default:[] (Hashtbl.find_opt pl.by_source src))
            with
            | (_, file) :: _ -> (path, file) :: acc
            | [] -> acc)
          pl.of_variant [];
    }
  in
  let seen = Hashtbl.create 4 in
  let findings =
    List.concat_map (fun (_, _, _, _, _, _, ds) -> ds) parts
    |> List.filter (fun d ->
        if Hashtbl.mem seen d then false
        else (
          Hashtbl.add seen d ();
          true))
  in
  { assets with pages; findings }
