(* Files the pages reference (5.4, 6.2). In order:
   1. collect each page's references as written (in parallel), then resolve each once from the file
      it is written in, against the site's boundary;
   2. probe every image (one native call, unchanged files from the index);
   3. plan what ships: responsive WebP variants, share images, icon sets, copies;
   4. encode what the cache lacks (one native call);
   5. place every reference inline or as a content-hashed file under /_assets/, rewriting the pages
      in parallel. *)
open Lfm_base
module H = Lfm_tmpl.Html
module A = H.Attr
module I = Lfm_native.Image
module Url = Lfm_site.Url

type page = { path : string; dir : string; html : H.node list; config_dirs : string -> string list }
type stats = { cache : string; used : string list; encoded : int; seconds : float; read : int }

type result = {
  pages : (string * H.node list) list;
  css : (string * string) list;
  files : Output.t list;
  findings : Diagnostic.t list;
  stats : stats;
}

let max_width = 2400
let steps = [ 480; 640; 768; 960; 1200; 1440; 1920; 2400 ]

(* Template syntax in a file: only then is an SVG rendered (5.5); any other SVG ships as it is. *)
let templated s = Text.contains s "{{" || Text.contains s "{%" || Text.contains s "{#"

(* A file the pages reference. [display] is the path the author wrote; [abs] is what ships, which for
   a rendered SVG template is its render in the cache. *)
type source = {
  abs : string;
  display : string;
  mutable pages : string list;
  mutable info : (I.info, string) Stdlib.result option;
  mutable digest : string option;
  stamp : Index.stamp option;  (** Taken when the source is first seen, before any read of it. *)
}

(* How one reference ships. *)
type placed =
  | Variants of (Variant.t * string) list * Variant.t
      (** Candidates with their srcset descriptors, and the one [src] names. *)
  | Single of Variant.t
  | Copied of source  (** Shipped as it is. *)
  | Broken  (** Reported; the reference stays as written. *)

(* A reference as a page wrote it, before resolution. *)
type reference =
  | Icon_link of string * string * string  (** origin, folder, path *)
  | Img of string * string * string * A.t  (** origin, folder, src, the img's attributes *)
  | Other of string * string * Refs.kind * string  (** origin, folder, kind, path *)

let run ?(par = Lfm_par.sequential) ~(mode : Bundling.mode) ~root ~outdir ~base_path ~site_url
    ~comp_dir ~render_svg (pages : page list) css_urls =
  let root = Fs.absolute root and outdir = Fs.absolute outdir in
  let cache = Filename.concat root ".lfm/img" in
  let index = Index.load (Filename.concat root ".lfm/index") in
  let real_root = try Unix.realpath root with Unix.Unix_error _ -> root in
  (* Findings come from the sequential phases only; the parallel rewrite reports nothing. Tables the
     rewrite still writes (what ships, copies, manifests) are guarded by one lock. *)
  let findings = ref [] and seen = Hashtbl.create 16 in
  let report d =
    if not (Hashtbl.mem seen d) then (
      Hashtbl.replace seen d ();
      findings := d :: !findings)
  in
  let lock = Mutex.create () in
  let locked f = Mutex.protect lock f in
  let sources : (string, source) Hashtbl.t = Hashtbl.create 64 in
  let source ?display abs =
    locked @@ fun () ->
    match Hashtbl.find_opt sources abs with
    | Some s -> s
    | None ->
        let s =
          {
            abs;
            display = Option.value display ~default:abs;
            pages = [];
            info = None;
            digest = None;
            stamp = Index.stamp abs;
          }
        in
        Hashtbl.replace sources abs s;
        s
  in
  let asset_url name = base_path ^ "_assets/" ^ name in
  (* Platforms fetch a share image from its absolute URL; without the site's url it stays a path and
     the sharing checks report it. *)
  let absolute_url = Url.absolute site_url in
  let dir_of (p : page) o = if o = "" then p.dir else comp_dir o in
  let origin_file (p : page) o =
    if o = "" then Filename.concat p.dir "page.html" else Filename.concat (comp_dir o) (o ^ ".html")
  in
  (* ── 1. Resolve: a relative reference to the file it names, or why it cannot ship ── *)
  (* A value from config resolves from that config file's folder (5.4): when the reference is not
     there from where it is printed, the folders of the config files that hold its text are tried. *)
  (* lfm's own folders: the output, the two beside it while publishing, and the cache; each by its
     path and, so that no symlink leads around the check, by its real path. *)
  let generated =
    let dirs = [ outdir; outdir ^ ".next"; outdir ^ ".old"; Filename.concat root ".lfm" ] in
    let dirs =
      dirs
      @ List.filter_map (fun d -> try Some (Unix.realpath d) with Unix.Unix_error _ -> None) dirs
    in
    fun p -> List.exists (fun d -> Fs.is_under ~dir:d p) dirs
  in
  let locate ~report ~also ~file ?line ?column ~dir u =
    let path, frag = Refs.split u in
    let at d = Fs.absolute (Filename.concat d (Url.unpercent path)) in
    let abs =
      match List.find_opt (fun d -> Sys.file_exists (at d)) (dir :: also) with
      | Some d -> at d
      | None -> at dir
    in
    let bad rule msg fix =
      report (Rule.at rule ?line ?column file msg ~fix);
      Error ()
    in
    if not (Fs.is_under ~dir:root abs) then
      bad Compile_rules.outside
        (Printf.sprintf "%s leads outside the site, to %s." u abs)
        "Move the file into the site (a page's folder, or _shared/ when several pages use it) and \
         reference it from there."
    else if generated abs then
      bad Compile_rules.outside
        (Printf.sprintf "%s points into lfm's own output or cache." u)
        "Reference the source file, not a compiled one."
    else
      match Unix.stat abs with
      | exception Unix.Unix_error _ ->
          bad Compile_rules.missing
            (Printf.sprintf "%s does not exist (looked for %s)." u abs)
            "Add the file there, or fix the path: it is relative to the file it is written in."
      | { st_kind = S_DIR; _ } ->
          bad Compile_rules.missing
            (Printf.sprintf "%s is a folder, not a file." u)
            "Name the file inside it."
      | _ -> (
          match Unix.realpath abs with
          | real when not (Fs.is_under ~dir:real_root real) ->
              bad Compile_rules.outside
                (Printf.sprintf "%s is a symlink to %s, outside the site." u real)
                "Copy the file into the site instead of linking to it."
          | real when generated real ->
              bad Compile_rules.outside
                (Printf.sprintf "%s is a symlink into lfm's own output or cache." u)
                "Reference the source file, not a compiled one."
          | _ | (exception Unix.Unix_error _) -> Ok (abs, frag))
  in
  (* An SVG with template syntax is rendered (5.5) into the cache, once per owner, and from then on
     is an ordinary SVG: a share card for the page that shares it, an SVG in a page's folder for that
     page, any other for the site alone. *)
  let rendered = Hashtbl.create 8 and svg_used = ref [] in
  (* None when .lfm/ cannot take it (a full disk, no permission): reported, and the reference that
     needed it is then broken, not a crash. *)
  let write_cached ~file name text =
    let path = Filename.concat cache name in
    match if not (Sys.file_exists path) then Fs.write_atomic path text with
    | () ->
        svg_used := name :: !svg_used;
        Some path
    | exception Sys_error e ->
        report
          (Rule.at Compile_rules.image file
             (Printf.sprintf "%s could not be written to lfm's cache: %s." name e)
             ~fix:"Check that .lfm/ is writable and the disk has space.");
        None
  in
  (* The page whose folder holds a file: up the file's folders to the first page folder (pages never
     hold pages), O(depth) rather than O(pages). *)
  let page_dirs = Hashtbl.create 64 in
  List.iter (fun (p : page) -> Hashtbl.replace page_dirs p.dir p.path) pages;
  let owner_of abs =
    let rec up d =
      match Hashtbl.find_opt page_dirs d with
      | Some path -> Some path
      | None ->
          let parent = Filename.dirname d in
          if parent = d then None else up parent
    in
    up (Filename.dirname abs)
  in
  let effective ~report ?social abs =
    if not (Ext.svg abs) then Ok abs
    else
      let owner = match social with Some (p : page) -> Some p.path | None -> owner_of abs in
      (* Resolution runs on one domain, after the parallel collection: no lock needed here. *)
      match Hashtbl.find_opt rendered (abs, owner) with
      | Some r -> r
      | None ->
          let r =
            match Fs.read abs with
            | Some text when templated text -> (
                match render_svg ~owner ~file:abs with
                | Error ds ->
                    List.iter report ds;
                    Error ()
                | Ok svg -> (
                    match
                      write_cached ~file:abs (Digest.to_hex (Digest.string svg) ^ ".svg") svg
                    with
                    | Some path ->
                        ignore (source ~display:abs path);
                        Ok path
                    | None -> Error ()))
            | _ -> Ok abs
          in
          Hashtbl.replace rendered (abs, owner) r;
          r
  in
  (* Each reference resolves once: collecting fills the memo; the parallel rewrite only reads it. *)
  let memo = Hashtbl.create 256 in
  let resolve ?social (p : page) ~origin ~dir raw =
    let also = p.config_dirs raw and file = origin_file p origin in
    let key = (file, dir, raw, also, Option.map (fun (q : page) -> q.path) social) in
    match Hashtbl.find_opt memo key with
    | Some r -> r
    | None ->
        let r =
          Result.bind (locate ~report ~also ~file ~dir raw) (fun (abs, frag) ->
              Result.map (fun a -> (a, frag)) (effective ~report ?social abs))
        in
        Hashtbl.replace memo key r;
        r
  in
  let lookup ?social (p : page) ~origin ~dir raw =
    let key =
      ( origin_file p origin,
        dir,
        raw,
        p.config_dirs raw,
        Option.map (fun (q : page) -> q.path) social )
    in
    match Hashtbl.find_opt memo key with Some r -> r | None -> Error ()
  in
  (* ── 1. Collect: each page's references as written, in parallel; then resolved here, once ── *)
  let extract (p : page) =
    let refs = ref [] in
    let el ~dir ~origin name attrs =
      match name with
      | "link" when List.mem "icon" (A.tokens attrs "rel") -> (
          match A.get attrs "href" with
          | Some u when Refs.local u -> refs := Icon_link (origin, dir, u) :: !refs
          | _ -> ())
      | "img" -> (
          match A.get attrs "src" with
          | Some u when Refs.local u -> refs := Img (origin, dir, u, attrs) :: !refs
          | _ -> ())
      | _ -> ()
    in
    let f ~dir ~origin ~kind u =
      let raw = H.unescape u in
      (* A plain link to a missing file is the link checker's, unless it has an extension. *)
      let link_to_page =
        kind = Refs.File && not (String.contains (Filename.basename (fst (Refs.split raw))) '.')
      in
      if kind <> Refs.Img && Refs.local raw && not link_to_page then
        refs := Other (origin, dir, kind, raw) :: !refs
    in
    Refs.iter ~dir_of:(dir_of p) ~el ~f ~origin:"" p.html;
    (p, List.rev !refs)
  in
  let extracted = Prof.stage "    collect" (fun () -> Lfm_par.map par extract pages) in
  let page_icon = Hashtbl.create 8 and img_uses = ref [] and other_uses = ref [] in
  List.iter
    (fun ((p : page), refs) ->
      let use abs =
        let s = source abs in
        (* A page's references come together: it is at the head if it is there at all. *)
        match s.pages with
        | q :: _ when q = p.path -> ()
        | _ -> s.pages <- p.path :: s.pages
      in
      List.iter
        (function
          | Icon_link (origin, dir, raw) ->
              if not (Hashtbl.mem page_icon p.path) then
                Result.iter
                  (fun (abs, _) -> Hashtbl.replace page_icon p.path abs)
                  (resolve p ~origin ~dir raw)
          | Img (origin, dir, raw, attrs) ->
              Result.iter
                (fun (abs, _) ->
                  use abs;
                  img_uses := (p, origin_file p origin, abs, attrs) :: !img_uses)
                (resolve p ~origin ~dir raw)
          | Other (origin, dir, kind, raw) ->
              let social = if kind = Refs.Social then Some p else None in
              Result.iter
                (fun (abs, _) ->
                  use abs;
                  other_uses := (abs, kind) :: !other_uses)
                (resolve ?social p ~origin ~dir raw))
        refs)
    extracted;
  let css_kind abs = if Ext.raster abs then Refs.Picture else Refs.File in
  let css_targets =
    List.map
      (fun (u : Lfm_native.Css.url) ->
        let target =
          if not (Refs.local u.url) then None
          else
            match
              locate ~report ~also:[] ~file:u.file ~line:u.line ~column:u.column
                ~dir:(Filename.dirname u.file) u.url
            with
            | Ok (abs, frag) ->
                ignore (source abs);
                other_uses := (abs, css_kind abs) :: !other_uses;
                Some (abs, frag)
            | Error () -> None
        in
        (u, target))
      css_urls
  in
  (* The site's icon: the home page's, else the first page's that has one, else an identicon. *)
  let home_first =
    List.filter (fun (p : page) -> p.path = "/") pages
    @ List.filter (fun (p : page) -> p.path <> "/") pages
  in
  let site_icon =
    match List.find_map (fun (p : page) -> Hashtbl.find_opt page_icon p.path) home_first with
    | Some abs -> Some abs
    | None when pages = [] -> None
    | None ->
        (* Seeded by the site's URL, or its folder's name: the same in every checkout. *)
        let svg = Icons.identicon (if site_url = "" then Filename.basename root else site_url) in
        Option.map
          (fun path ->
            ignore (source ~display:(Filename.concat root "icon.svg") path);
            path)
          (write_cached ~file:(Filename.concat root "icon.svg")
             (Digest.to_hex (Digest.string svg) ^ ".svg")
             svg)
  in
  let icon_of (p : page) =
    match Hashtbl.find_opt page_icon p.path with Some a -> Some a | None -> site_icon
  in
  (* ── 2. Probe every image in one call; unchanged files come from the index ── *)
  let to_probe =
    Hashtbl.fold
      (fun abs (s : source) acc ->
        if not (Ext.image abs) then acc
        else
          match Index.find index abs with
          | Some { probed = Some i; _ } ->
              s.info <- Some (Ok i);
              acc
          | _ -> (s, abs) :: acc)
      sources []
    |> List.sort (fun (_, a) (_, b) -> compare a b)
  in
  (* Files probed or hashed now: on an unchanged site, none (the index answers). *)
  let read = Atomic.make (List.length to_probe) in
  Prof.stage "    probe" (fun () ->
      match I.probe to_probe with
      | Ok infos -> List.iter (fun ((s : source), i) -> s.info <- Some i) infos
      | Error e ->
          report
            (Rule.report Compile_rules.engine e
               ~fix:"Report this to lfm with the image that caused it.");
          List.iter (fun ((s : source), _) -> s.info <- Some (Error e)) to_probe);
  (* A CMYK JPEG is known from its header, so it is reported on every compile, encoded or cached. *)
  Hashtbl.fold (fun _ (s : source) acc -> s :: acc) sources []
  |> List.sort (fun (a : source) b -> compare a.display b.display)
  |> List.iter (fun (s : source) ->
      match s.info with
      | Some (Ok { cmyk = true; _ }) ->
          report
            (Rule.at Compile_rules.images_cmyk s.display
               (Printf.sprintf "%s is a CMYK JPEG; its colours are converted only approximately."
                  s.display)
               ~fix:"Export it as an sRGB JPEG.")
      | _ -> ());
  (* Hashed outside the lock (a video is large), recorded under it: two domains may hash the same
     file once each, never block every other on it. *)
  let digest (s : source) =
    match locked (fun () -> s.digest) with
    | Some d -> d
    | None ->
        let d =
          match Index.find index s.abs with
          | Some { digest = Some d; _ } -> d
          | _ ->
              Atomic.incr read;
              Digest.to_hex (Digest.file s.abs)
        in
        locked (fun () -> s.digest <- Some d);
        d
  in
  (* A file shipped as it is is read now, while planning: one that cannot be read (no permission,
     vanished) is reported at its reference and broken, never an exception in the parallel phase. *)
  let copied ~file (s : source) =
    match digest s with
    | _ -> Copied s
    | exception Sys_error e ->
        report
          (Rule.at Compile_rules.missing file
             (Printf.sprintf "%s cannot be read: %s." s.display e)
             ~fix:"Check that the file exists and is readable.");
        Broken
  in
  (* ── 3. Plan ── *)
  (* Fonts and an SVG's image files join its cache key by their digests, which the index answers
     for unchanged files: a warm compile reads none of them. *)
  let file_digests = Hashtbl.create 8 in
  let file_digest f =
    match Hashtbl.find_opt file_digests f with
    | Some d -> d
    | None ->
        let d = match digest (source f) with d -> d | exception Sys_error _ -> "-" in
        Hashtbl.replace file_digests f d;
        d
  in
  let variants = Variant.registry ~root ~file_digest cache in
  let variant ?fonts (s : source) op =
    Variant.get variants ~digest:(digest s) ~display:s.display ?fonts s.abs op
  in
  let still (s : source) =
    match s.info with Some (Ok i) when i.format <> Svg && not i.animated -> Some i | _ -> None
  in
  let readable ~file (s : source) =
    match s.info with
    (* A format browsers show but lfm does not decode (AVIF) ships as the author made it. *)
    | Some (Error _) when Ext.of_path s.abs = "avif" -> true
    | Some (Error e) ->
        let empty =
          match Unix.stat s.abs with
          | { st_size = 0; _ } -> true
          | _ | (exception Unix.Unix_error _) -> false
        in
        report
          (Rule.at Compile_rules.image file
             (if empty then Printf.sprintf "%s is empty." s.display
              else Printf.sprintf "%s cannot be read as an image: %s." s.display e)
             ~fix:"Export it again as JPEG, PNG or WebP.");
        false
    | _ -> true
  in
  (* Candidates closer than 10 % in width cost an encode each and look the same. *)
  let wider ~than w = w * 10 >= than * 11 in
  (* Widths for an <img> from its HTML: a fixed width gets 1x and 2x, a fluid one the steps up to the
     source's own width. *)
  let plan_img ~file (s : source) attrs =
    if not (readable ~file s) then Broken
    else
      match still s with
      | None -> copied ~file s
      | Some i -> (
          let sw = i.width in
          let width =
            Option.bind (A.get attrs "width") (fun w ->
                match int_of_string_opt (String.trim w) with
                | Some n when n > 0 -> Some n
                | _ -> None)
          in
          match (width, A.mem attrs "srcset") with
          | _, true -> Single (variant s (Webp (min sw max_width)))
          | Some w, false ->
              let one = variant s (Webp (min w sw)) in
              (* A second candidate earns its encode only when it is clearly sharper: a 301 px
                 source for width="300" would be a second "1x". *)
              if not (wider ~than:w (min (2 * w) sw)) then Single one
              else
                let two = variant s (Webp (min (2 * w) sw)) in
                let density = float (min (2 * w) sw) /. float w in
                Variants
                  ( [
                      (one, "1x");
                      (two, Printf.sprintf "%gx" (Float.round (density *. 100.) /. 100.));
                    ],
                    one )
          | None, false ->
              if not (A.mem attrs "sizes") then
                report
                  (Rule.at Compile_rules.sizes file
                     (Printf.sprintf
                        "%s has neither width nor sizes, so browsers assume it fills the screen \
                         and may load a larger file than it shows."
                        (Filename.basename s.display))
                     ~fix:
                       "Add sizes=\"…\" with its displayed width (for example sizes=\"(min-width: \
                        960px) 50vw, 100vw\"), or width=\"…\" for a fixed size.");
              (* The steps below the source's width, then the source's width itself (at most 2400):
                 never empty. The fallback src is the candidate nearest 960 px. *)
              let top = min sw max_width in
              let at w = (variant s (Webp w), Printf.sprintf "%dw" w) in
              let largest = at top in
              let vs = List.map at (List.filter (fun w -> wider ~than:w top) steps) @ [ largest ] in
              let near (v : Variant.t) = abs (v.width - 960) in
              let fallback =
                List.fold_left
                  (fun best (v, _) -> if near v < near best then v else best)
                  (fst largest) vs
              in
              if List.length vs = 1 then Single fallback else Variants (vs, fallback))
  in
  (* A share card's text is set in the site's own fonts: TrueType and OpenType files beside the
     template and in the components' folders. *)
  let fonts_for svg =
    let in_dir d =
      match Sys.readdir d with
      | names -> Array.to_list names |> List.filter Ext.font |> List.map (Filename.concat d)
      | exception Sys_error _ -> []
    in
    let shared = Filename.concat root "_shared" in
    let comps =
      match Sys.readdir shared with
      | names -> Array.to_list names |> List.map (Filename.concat shared)
      | exception Sys_error _ -> []
    in
    List.sort_uniq compare (in_dir (Filename.dirname svg) @ List.concat_map in_dir comps)
  in
  let plan_other ~file (s : source) (kind : Refs.kind) =
    match kind with
    | Picture | Candidates -> (
        if not (readable ~file s) then Broken
        else
          match still s with
          | Some i ->
              Single (variant s (Webp (if kind = Picture then min i.width max_width else i.width)))
          | None -> copied ~file s)
    | Social -> (
        if not (readable ~file s) then Broken
        else
          match s.info with
          | Some (Ok { format = Svg; _ }) ->
              let fonts = fonts_for s.display in
              if fonts = [] && Text.contains (Option.value ~default:"" (Fs.read s.abs)) "<text" then
                report
                  (Rule.at Compile_rules.social_fonts file
                     "The share card has text, but the site has no TrueType or OpenType font for \
                      it, so the text would be missing from the image."
                     ~fix:
                       "Put the font as .ttf or .otf beside the share card or in a _shared/ \
                        component folder (web fonts in .woff2 are not read here).");
              Single (variant ~fonts s Social)
          | Some (Ok _) -> Single (variant s Social)
          | _ -> copied ~file s)
    | Img | Icon | File -> copied ~file s
  in
  let img_plans = Hashtbl.create 32 in
  List.iter
    (fun ((p : page), file, abs, attrs) ->
      if not (Hashtbl.mem img_plans (p.path, abs, attrs)) then
        Hashtbl.replace img_plans (p.path, abs, attrs) (plan_img ~file (source abs) attrs))
    (List.rev !img_uses);
  (* The plan of any other reference is the same wherever it appears. *)
  let other_plans = Hashtbl.create 32 in
  List.iter
    (fun (abs, kind) ->
      if not (Hashtbl.mem other_plans (abs, kind)) then
        let s = source abs in
        Hashtbl.replace other_plans (abs, kind) (plan_other ~file:s.display s kind))
    (List.rev !other_uses);
  (* Each icon source yields its whole set; a small raster source is reported once. *)
  let icon_sets = Hashtbl.create 4 in
  List.iter
    (fun (p : page) ->
      match icon_of p with
      | Some abs when not (Hashtbl.mem icon_sets abs) ->
          let s = source abs in
          let set =
            if not (readable ~file:s.display s) then None
            else
              match s.info with
              | Some (Ok i) ->
                  if i.format <> Svg && min i.width i.height < 512 then
                    report
                      (Rule.at Compile_rules.icon_small s.display
                         (Printf.sprintf
                            "The icon is %d×%d; the 512 px app icon made from it will be blurry."
                            i.width i.height)
                         ~fix:"Use an SVG icon, or a PNG of at least 512×512.");
                  Some (Icons.map (fun z -> variant s (Icon z)) Icons.sizes)
              | _ -> None
          in
          Hashtbl.replace icon_sets abs set
      | _ -> ())
    pages;
  (* ── 4. Encode what the cache lacks, in one call ── *)
  let engine_ok, encoded, seconds =
    match Prof.stage "    encode" (fun () -> Variant.encode variants) with
    | Ok (n, s) -> (true, n, s)
    | Error e ->
        report
          (Rule.report Compile_rules.engine e
             ~fix:"Report this to lfm with the images that caused it.");
        (false, 0, 0.)
  in
  (* Each failed variant at its source; after an engine failure, its one finding says it all. *)
  if engine_ok then
    List.iter
      (fun (v : Variant.t) ->
        let shown = (source v.src).display in
        let at why fix =
          report
            (Rule.at Compile_rules.image shown
               (Printf.sprintf "%s could not be encoded: %s." shown why)
               ~fix)
        in
        match v.failed with
        | Some (Bad_image why) -> at why "Export it again as JPEG, PNG or WebP."
        | Some (Not_written why) -> at why "Check that .lfm/ is writable and the disk has space."
        | None -> ())
      (Variant.all variants);
  (* ── 5. Place ── *)
  let files = Hashtbl.create 32 in
  let ship (v : Variant.t) =
    Hashtbl.replace files ("_assets/" ^ v.name) (Output.Link v.cache_file);
    asset_url v.name
  in
  let as_file v = locked (fun () -> ship v) in
  let copied = Hashtbl.create 16 in
  let copy (s : source) =
    let d = digest s in
    locked @@ fun () ->
    match Hashtbl.find_opt copied s.abs with
    | Some url -> url
    | None ->
        let name =
          Printf.sprintf "%s-%s%s" (Ext.stem s.display) (String.sub d 0 10) (Ext.suffix s.display)
        in
        Hashtbl.replace files ("_assets/" ^ name) (Output.Copy s.abs);
        let url = asset_url name in
        Hashtbl.replace copied s.abs url;
        url
  in
  (* An inlined file is read and encoded once, however many pages inline it (Compact mode inlines
     shared items on every page): made outside the lock, kept under it. *)
  let data_urls = Hashtbl.create 16 in
  let memo_url key make =
    match locked (fun () -> Hashtbl.find_opt data_urls key) with
    | Some u -> u
    | None ->
        let u = make () in
        locked (fun () -> Hashtbl.replace data_urls key u);
        u
  in
  (* A file gone since planning is never an empty data: URL: it ships as a file, whose missing
     bytes then fail the publish with their path. *)
  let file_data_url (s : source) =
    match
      memo_url s.abs (fun () ->
          Option.map
            (fun b -> "data:" ^ Ext.mime s.display ^ ";base64," ^ Base64.encode b)
            (Fs.read s.abs))
    with
    | Some u -> u
    | None -> copy s
  in
  let variant_data_url (v : Variant.t) =
    match memo_url v.cache_file (fun () -> Variant.data_url v) with
    | Some u -> u
    | None -> as_file v
  in
  let size f = match Unix.stat f with st -> st.st_size | exception Unix.Unix_error _ -> max_int in
  (* An image shipped as it is (SVG, animated GIF) is inlined by the same rule as an encoded one. *)
  let inline_copy ~shared (s : source) =
    Ext.image s.display && Bundling.inline mode ~shared ~bytes:(size s.abs)
  in
  let inline_variant ~shared (v : Variant.t) =
    Variant.ok v && Bundling.inline mode ~shared ~bytes:v.bytes
  in
  let shared abs = List.length (source abs).pages > 1 in
  let place_other (abs, (kind : Refs.kind)) frag =
    match (Hashtbl.find_opt other_plans (abs, kind), kind) with
    | Some (Single v), Social when Variant.ok v -> Some (absolute_url (as_file v))
    | Some (Single v), Picture when Variant.ok v && inline_variant ~shared:(shared abs) v ->
        Some (variant_data_url v)
    | Some (Single v), _ when Variant.ok v -> Some (as_file v ^ frag)
    | Some (Copied s), Social -> Some (absolute_url (copy s))
    | Some (Copied s), Picture when frag = "" && inline_copy ~shared:(shared abs) s ->
        Some (file_data_url s)
    | Some (Copied s), _ -> Some (copy s ^ frag)
    | _ -> None
  in
  (* One manifest per icon source, named after the first page that uses it (the home page first). *)
  let manifests = Hashtbl.create 4 in
  let manifest_for src set =
    locked @@ fun () ->
    match Hashtbl.find_opt manifests src with
    | Some url -> url
    | None ->
        let name =
          Option.value ~default:"Site"
            (List.find_map
               (fun (p : page) -> if icon_of p = Some src then Head.title p.html else None)
               home_first)
        in
        let icon (v : Variant.t) maskable = (ship v, v.width, maskable) in
        let body =
          Icons.manifest ~name
            ~icons:[ icon set.Icons.png192 false; icon set.png512 false; icon set.maskable true ]
        in
        let file =
          Printf.sprintf "manifest-%s.webmanifest"
            (String.sub (Digest.to_hex (Digest.string body)) 0 10)
        in
        Hashtbl.replace files ("_assets/" ^ file) (Output.Bytes body);
        let url = asset_url file in
        Hashtbl.replace manifests src url;
        url
  in
  (* /favicon.ico at the output's root, where crawlers look: the site's icon. *)
  (match Option.bind site_icon (fun a -> Option.join (Hashtbl.find_opt icon_sets a)) with
  | Some set ->
      if Variant.ok set.Icons.ico then
        Hashtbl.replace files "favicon.ico" (Output.Link set.ico.cache_file)
  | None -> ());
  let rewrite (p : page) =
    let og_size = ref None in
    let img ~dir ~origin attrs =
      match A.get attrs "src" with
      | Some u when Refs.local u -> (
          match lookup p ~origin ~dir u with
          | Error () -> attrs
          | Ok (abs, frag) -> (
              (* An inlined image is one variant: srcset is for files. An authored srcset keeps its
                 image a file, except in compact, where everything is inline. *)
              let may_inline = (not (A.mem attrs "srcset")) || mode = Compact in
              let inlined src = A.set "src" src (A.remove [ "srcset"; "sizes" ] attrs) in
              match Hashtbl.find_opt img_plans (p.path, abs, attrs) with
              | Some (Copied s) when may_inline && frag = "" && inline_copy ~shared:(shared abs) s
                ->
                  inlined (file_data_url s)
              | Some (Copied s) -> A.set "src" (copy s ^ frag) attrs
              | Some (Single v) when Variant.ok v ->
                  if may_inline && inline_variant ~shared:(shared abs) v then
                    inlined (variant_data_url v)
                  else A.set "src" (as_file v) attrs
              | Some (Variants (vs, fallback)) when List.for_all (fun (v, _) -> Variant.ok v) vs ->
                  let largest =
                    List.fold_left
                      (fun (m : Variant.t) ((v : Variant.t), _) ->
                        if v.width > m.width then v else m)
                      fallback vs
                  in
                  if inline_variant ~shared:(shared abs) largest then
                    inlined (variant_data_url largest)
                  else
                    A.set "src" (as_file fallback) attrs
                    |> A.set "srcset"
                         (String.concat ", " (List.map (fun (v, d) -> as_file v ^ " " ^ d) vs))
              | _ -> attrs))
      | _ -> attrs
    in
    (* Candidates that became WebP change what a <source> offers. *)
    let source_type ~dir ~origin attrs =
      match (A.get attrs "type", A.get attrs "srcset") with
      | Some t, Some set
        when List.mem (String.lowercase_ascii (String.trim t)) [ "image/jpeg"; "image/png" ] ->
          let webp (u, _) =
            Refs.local u
            &&
            match lookup p ~origin ~dir u with
            | Ok (abs, _) -> (
                match Hashtbl.find_opt other_plans (abs, Refs.Candidates) with
                | Some (Single _) -> true
                | _ -> false)
            | Error () -> false
          in
          let cands = Refs.candidates set in
          if cands <> [] && List.for_all webp cands then A.set "type" "image/webp" attrs else attrs
      | _ -> attrs
    in
    let el ~dir ~origin name attrs =
      match name with
      | "img" -> img ~dir ~origin attrs
      | "source" -> source_type ~dir ~origin attrs
      | _ -> attrs
    in
    let f ~dir ~origin ~kind u =
      let raw = H.unescape u in
      if kind = Refs.Img || not (Refs.local raw) then u
      else
        let social = if kind = Refs.Social then Some p else None in
        match lookup ?social p ~origin ~dir raw with
        | Error () -> u
        | Ok (abs, frag) -> (
            (if kind = Refs.Social && !og_size = None then
               match Hashtbl.find_opt other_plans (abs, kind) with
               | Some (Single v) when Variant.ok v -> og_size := Variant.box v
               | Some (Copied { info = Some (Ok i); _ }) -> og_size := Some (i.width, i.height)
               | _ -> ());
            match place_other (abs, kind) frag with Some url -> H.escape_text url | None -> u)
    in
    let html = Refs.walk ~dir_of:(dir_of p) ~el ~f ~origin:"" p.html in
    (* The share image's real size, so platforms lay out the preview before fetching it. *)
    let html =
      let metas = Head.metas html in
      match !og_size with
      | Some (w, h)
        when not (Hashtbl.mem metas "og:image:width" || Hashtbl.mem metas "og:image:height") ->
          Head.insert
            ~after:(fun k -> k = Some "og:image")
            [
              Head.meta "property" "og:image:width" (string_of_int w);
              Head.meta "property" "og:image:height" (string_of_int h);
            ]
            html
      | _ -> html
    in
    (* Icons: the links this page lacks, from its icon's set. *)
    let html =
      match icon_of p with
      | Some src -> (
          match Hashtbl.find_opt icon_sets src with
          | Some (Some set) when List.for_all Variant.ok (Icons.to_list set) ->
              let url = as_file in
              let own = Hashtbl.mem page_icon p.path and s = source src in
              let svg = Ext.svg s.display in
              let links =
                Icons.links ~has:(Head.links html) ~authored_svg:(own && svg) ~ico:(url set.ico)
                  ~svg:(if (not own) && svg then Some (copy s) else None)
                  ~apple:(url set.apple) ~manifest:(manifest_for src set)
              in
              if links = [] then html else fst (Refs.append_to "head" links html)
          | _ -> html)
      | None -> html
    in
    (p.path, html)
  in
  let pages = Prof.stage "    rewrite" (fun () -> Lfm_par.map par rewrite pages) in
  let css =
    List.map
      (fun ((u : Lfm_native.Css.url), target) ->
        let url =
          match target with
          | None -> u.url
          | Some (abs, frag) -> (
              match Hashtbl.find_opt other_plans (abs, css_kind abs) with
              | Some (Single v) when Variant.ok v ->
                  if inline_variant ~shared:false v then variant_data_url v else as_file v ^ frag
              | Some (Copied s) when frag = "" && (mode = Compact || inline_copy ~shared:false s) ->
                  file_data_url s
              | Some (Copied s) -> copy s ^ frag
              | _ -> u.url)
        in
        (u.placeholder, url))
      css_targets
  in
  (* The index keeps this run's sources, so it never outgrows the site. *)
  Index.save index
    (Hashtbl.fold
       (fun abs (s : source) acc ->
         let probed = match s.info with Some (Ok i) -> Some i | _ -> None in
         match s.stamp with
         | Some stamp when probed <> None || s.digest <> None ->
             (abs, { Index.stamp; digest = s.digest; probed }) :: acc
         | _ -> acc)
       sources []);
  {
    pages;
    css;
    files =
      Hashtbl.fold (fun path body acc -> { Output.path; body } :: acc) files [] |> List.sort compare;
    findings = List.rev !findings;
    stats =
      {
        cache;
        used =
          List.map (fun (v : Variant.t) -> Filename.basename v.cache_file) (Variant.all variants)
          @ !svg_used;
        encoded;
        seconds;
        read = Atomic.get read;
      };
  }

(* Delete cache entries a full build did not use: the cache never outgrows the site (6.3). *)
let sweep ~cache ~used =
  let keep = Hashtbl.create 64 in
  List.iter (fun n -> Hashtbl.replace keep n ()) used;
  match Sys.readdir cache with
  | names ->
      Array.iter
        (fun n ->
          if not (Hashtbl.mem keep n) then
            try Sys.remove (Filename.concat cache n) with Sys_error _ -> ())
        names
  | exception Sys_error _ -> ()

(* ── Tests over a real folder: sources are made by the encoder itself, so no binary fixtures. ── *)

let%test "references resolve, plan, encode, cache and place by mode [budget 600ms: real encodes]" =
  Lfm_testkit.with_temp_dir "lfm-media" @@ fun root ->
  let p rel = Filename.concat root rel in
  List.iter Fs.mkdir_p [ p "page"; p "_shared/card"; p "_shared/brand" ];
  let svg file w h =
    let s = p (file ^ ".svg") in
    Fs.write_atomic s
      (Printf.sprintf
         "<svg xmlns='http://www.w3.org/2000/svg' width='%d' height='%d'><rect width='%d' \
          height='%d' fill='#2a6'/></svg>"
         w h w h);
    match
      I.encode
        [
          {
            I.src = s;
            fonts = [];
            images = None;
            outs = [ ((), I.out ~kind:I.Png ~width:w (p file)) ];
          };
        ]
    with
    | Ok [ (_, Ok _) ] -> ()
    | _ -> failwith "fixture"
  in
  svg "page/hero.png" 1000 500;
  svg "page/tiny.png" 40 40;
  svg "page/near.png" 301 200;
  svg "_shared/card/c.png" 300 300;
  svg "_shared/brand/logo.png" 64 64;
  let el name attrs = H.Element { name; attrs; children = []; self_closing = false } in
  let img ?(more = []) src = el "img" ([ ("src", Some src); ("alt", Some "") ] @ more) in
  let html =
    [
      img "hero.png" ~more:[ ("width", Some "300") ];
      img "hero.png" ~more:[ ("sizes", Some "50vw") ];
      img "tiny.png" ~more:[ ("width", Some "20") ];
      img "near.png" ~more:[ ("width", Some "300") ];
      img "tiny.png";
      img "nope.png";
      img "../../outside.png";
      img "_shared/brand/logo.png" ~more:[ ("width", Some "32") ];
      H.Origin ("card", [ img "c.png" ~more:[ ("width", Some "100") ] ]);
    ]
  in
  let page =
    {
      path = "/";
      dir = p "page";
      html;
      config_dirs = (fun s -> if s = "_shared/brand/logo.png" then [ root ] else []);
    }
  in
  let css_url : Lfm_native.Css.url =
    { placeholder = "PH1"; url = "tiny.png"; file = p "page/page.css"; line = 1; column = 1 }
  and css_missing : Lfm_native.Css.url =
    { placeholder = "PH2"; url = "gone.png"; file = p "page/page.css"; line = 3; column = 5 }
  in
  let go mode =
    run ~mode ~root ~outdir:(p "_output") ~base_path:"/" ~site_url:"https://x.test"
      ~comp_dir:(fun n -> p ("_shared/" ^ n))
      ~render_svg:(fun ~owner:_ ~file:_ -> Error [])
      [ page ] [ css_url; css_missing ]
  in
  let r = go Dynamic in
  (* Everything the first run read or wrote, its generated icon in .lfm/ included, made older than
     the index's racy window: as a compile a few seconds later sees it. *)
  let past = Unix.time () -. 60. in
  let rec age d =
    Array.iter
      (fun n ->
        let f = Filename.concat d n in
        if Sys.is_directory f then age f else Unix.utimes f past past)
      (Sys.readdir d)
  in
  age root;
  let efficient = go Efficient in
  let again = go Dynamic in
  let out = H.to_string (snd (List.hd efficient.pages)) in
  let rules = List.map (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule) r.findings in
  let data_urls (rr : result) =
    List.length
      (String.split_on_char ',' (H.to_string (snd (List.hd rr.pages)))
      |> List.filter (String.ends_with ~suffix:"webp;base64"))
  in
  List.sort compare rules = [ "assets.missing"; "assets.missing"; "assets.outside"; "images.sizes" ]
  (* a stylesheet's url() is reported where it is written *)
  && List.exists
       (fun (d : Diagnostic.t) ->
         match d.location with
         | Some { at = Some at; file; _ } ->
             Filename.basename file = "page.css" && at.line = 3 && at.column = 5
         | _ -> false)
       r.findings
  (* fixed width: 1x and 2x, unless the source is barely wider; fluid: the steps at least 10 %
     narrower than the source's 1000 px (960 is not), then 1000 *)
  && Text.contains out "/_assets/hero-300-"
  && Text.contains out "-600-" && Text.contains out " 2x" && Text.contains out "near-300-"
  && (not (Text.contains out "near-301-"))
  && List.for_all (Text.contains out) [ "hero-480-"; "hero-640-"; "hero-768-"; "hero-1000-" ]
  && (not (Text.contains out "hero-960-"))
  && (not (Text.contains out "hero-1200-"))
  (* the component's image resolved from its folder; small single-page images inline in dynamic *)
  && Text.contains out "c-100-"
  && data_urls r > 0
  && List.assoc_opt "PH1" r.css <> None
  && r.stats.encoded > 0 && again.stats.encoded = 0
  (* an unchanged site is answered by the index: nothing probed or hashed again *)
  && r.stats.read > 0
  && again.stats.read = 0
  && data_urls efficient = 0
