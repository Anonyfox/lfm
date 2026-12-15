(* Stage 1 of a media run: each page's references as written (collected in parallel), then each
   resolved once, from the file it is written in, against the site's boundary. SVG templates are
   rendered here; icons are found for every page and the site. *)
open Lfm_base
module H = Lfm_html.Html
module A = H.Attr
module S = Media_state

type page = S.page

(* A reference as a page wrote it, before resolution. *)
type reference =
  | Icon_link of string * string * string  (** origin, folder, path *)
  | Img of string * string * string * A.t  (** origin, folder, src, the img's attributes *)
  | Other of string * string * Refs.kind * string  (** origin, folder, kind, path *)

type img_use = { page : page; file : string; src : string; attrs : A.t }

type t = {
  comp_dir : string -> string;
  memo :
    ( string * string * string * string list * string option,
      (string * string, unit) Stdlib.result )
    Hashtbl.t;
  page_icon : (string, string) Hashtbl.t;
  imgs : img_use list;
  others : (string * Refs.kind) list;
  css : (Lfm_native.Css.url * (string * string) option) list;
  site_icon : string option;
}

(* Template syntax in a file: only then is an SVG rendered (5.5); any other SVG ships as it is. *)
let templated s = Text.contains s "{{" || Text.contains s "{%" || Text.contains s "{#"
let css_kind abs = if Ext.raster abs then Refs.Picture else Refs.File
let dir_of t (p : page) o = if o = "" then p.dir else t.comp_dir o

let origin_file comp_dir (p : page) o =
  if o = "" then Filename.concat p.dir "page.html" else Filename.concat (comp_dir o) (o ^ ".html")

let key comp_dir ?social (p : page) ~origin ~dir raw =
  ( origin_file comp_dir p origin,
    dir,
    raw,
    p.config_dirs raw,
    Option.map (fun (q : page) -> q.path) social )

let lookup t ?social p ~origin ~dir raw =
  match Hashtbl.find_opt t.memo (key t.comp_dir ?social p ~origin ~dir raw) with
  | Some r -> r
  | None -> Error ()

let imgs t = t.imgs
let others t = t.others
let css t = t.css

let home_first pages =
  List.filter (fun (p : page) -> p.path = "/") pages
  @ List.filter (fun (p : page) -> p.path <> "/") pages

let site_icon t = t.site_icon
let own_icon t (p : page) = Hashtbl.mem t.page_icon p.path

let icon_of t (p : page) =
  match Hashtbl.find_opt t.page_icon p.path with Some a -> Some a | None -> t.site_icon

(* lfm's own folders: the output, the two beside it while publishing, and the cache; each by its
     path and, so that no symlink leads around the check, by its real path. *)
let generated ~root ~outdir =
  let dirs = [ outdir; outdir ^ ".next"; outdir ^ ".old"; Filename.concat root ".lfm" ] in
  let dirs =
    dirs @ List.filter_map (fun d -> try Some (Fs.realpath d) with Unix.Unix_error _ -> None) dirs
  in
  dirs

(* A value from config resolves from that config file's folder (5.4): when the reference is not
     there from where it is printed, the folders of the config files that hold its text are tried. *)
let locate (root, real_root, dirs) ~also ~file ?line ?column ~dir u =
  let generated p = List.exists (fun d -> Fs.is_under ~dir:d p) dirs in
  let path, frag = Refs.split u in
  let at d = Fs.absolute (Filename.concat d (Lfm_base.Href.percent_decode path)) in
  let abs =
    match List.find_opt (fun d -> Fs.exists (at d)) (dir :: also) with
    | Some d -> at d
    | None -> at dir
  in
  let bad rule msg fix = Error (Rule.at rule ?line ?column file msg ~fix) in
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
    match Fs.stat abs with
    | exception Unix.Unix_error _ ->
        bad Compile_rules.missing
          (Printf.sprintf "%s does not exist (looked for %s)." u abs)
          "Add the file there, or fix the path: it is relative to the file it is written in."
    | { st_kind = S_DIR; _ } ->
        bad Compile_rules.missing
          (Printf.sprintf "%s is a folder, not a file." u)
          "Name the file inside it."
    | _ -> (
        match Fs.realpath abs with
        | real when not (Fs.is_under ~dir:real_root real) ->
            bad Compile_rules.outside
              (Printf.sprintf "%s is a symlink to %s, outside the site." u real)
              "Copy the file into the site instead of linking to it."
        | real when generated real ->
            bad Compile_rules.outside
              (Printf.sprintf "%s is a symlink into lfm's own output or cache." u)
              "Reference the source file, not a compiled one."
        | _ | (exception Unix.Unix_error _) -> Ok (abs, frag))

type target = (string * string, Diagnostic.t) result
type collected = string * string * (reference * target) list * string list list

let locations = Stage.create ()
let extracted = Stage.create ()

(* These are the only attributes that choose a variant. Alt text and hints belong
   to placement, which still sees the page's full tree. *)
let dimensions attrs = List.filter (fun (n, _) -> n = "width" || n = "sizes" || n = "srcset") attrs
let collected = Stage.create ()

let collect ~par ~model ~root ~outdir ~comp_dir pages =
  let root = Fs.absolute root and outdir = Fs.absolute outdir in
  let real = try Fs.realpath root with Unix.Unix_error _ -> root in
  let boundary = (root, real, generated ~root ~outdir) in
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
          | Some u when Refs.local u -> refs := Img (origin, dir, u, dimensions attrs) :: !refs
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
    let dir_of o = if o = "" then p.dir else comp_dir o in
    Refs.iter ~dir_of ~el ~f ~origin:"" p.html;
    List.rev !refs
  in
  Lfm_par.map par
    (fun (p : page) ->
      let refs = Stage.get extracted p.dir p.html (fun () -> extract p) in
      let folders =
        Stage.get collected p.dir (model, refs) (fun () ->
            List.map
              (function
                | Img (_, _, u, _) | Other (_, _, _, u) | Icon_link (_, _, u) -> p.config_dirs u)
              refs)
      in
      Stage.get locations p.dir (boundary, refs, folders) (fun () ->
          let resolve r also =
            let origin, dir, u =
              match r with Img (o, d, u, _) | Other (o, d, _, u) | Icon_link (o, d, u) -> (o, d, u)
            in
            (r, locate boundary ~also ~file:(origin_file comp_dir p origin) ~dir u)
          in
          (p.path, p.dir, List.map2 resolve refs folders, folders)))
    pages

let run st ~site ~comp_dir ~render_svg (pages : page list) extracted css_urls =
  let root = S.root st and outdir = S.outdir st in
  let report = S.report st in
  let boundary = (root, S.real_root st, generated ~root ~outdir) in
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
  (* An SVG with template syntax is rendered (5.5) into the cache, once per owner, and from then on
     is an ordinary SVG: a share card for the page that shares it, an SVG in a page's folder for that
     page, any other for the site alone. A render the cache cannot take breaks the reference. *)
  let rendered = Hashtbl.create 8 in
  let effective ?social abs =
    if not (Ext.svg abs) then Ok abs
    else
      let owner = match social with Some (p : page) -> Some p.path | None -> owner_of abs in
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
                      S.write_cached st ~file:abs (Digest.to_hex (Digest.string svg) ^ ".svg") svg
                    with
                    | Some path ->
                        ignore (S.source st ~display:abs path);
                        Ok path
                    | None -> Error ()))
            | _ -> Ok abs
          in
          Hashtbl.replace rendered (abs, owner) r;
          r
  in
  (* Each reference resolves once, here, on one domain: the parallel rewrite only reads the memo. *)
  let memo = Hashtbl.create 256 in
  let resolve ?social (p : page) ~origin ~dir raw target =
    let k = key comp_dir ?social p ~origin ~dir raw in
    match Hashtbl.find_opt memo k with
    | Some r -> r
    | None ->
        let r =
          Result.bind (Result.map_error report target) (fun (abs, frag) ->
              Result.map (fun a -> (a, frag)) (effective ?social abs))
        in
        Hashtbl.replace memo k r;
        r
  in
  let page_icon = Hashtbl.create 8 and imgs = ref [] and others = ref [] in
  List.iter
    (fun ((p : page), refs) ->
      let use abs =
        let s = S.source st abs in
        (* A page's references come together: it is at the head if it is there at all. *)
        match s.pages with
        | q :: _ when q = p.path -> ()
        | _ -> s.pages <- p.path :: s.pages
      in
      List.iter
        (fun (reference, target) ->
          match reference with
          | Icon_link (origin, dir, raw) ->
              if not (Hashtbl.mem page_icon p.path) then
                Result.iter
                  (fun (abs, _) -> Hashtbl.replace page_icon p.path abs)
                  (resolve p ~origin ~dir raw target)
          | Img (origin, dir, raw, attrs) ->
              Result.iter
                (fun (abs, _) ->
                  use abs;
                  imgs :=
                    { page = p; file = origin_file comp_dir p origin; src = abs; attrs } :: !imgs)
                (resolve p ~origin ~dir raw target)
          | Other (origin, dir, kind, raw) ->
              let social = if kind = Refs.Social then Some p else None in
              Result.iter
                (fun (abs, _) ->
                  use abs;
                  others := (abs, kind) :: !others)
                (resolve ?social p ~origin ~dir raw target))
        refs)
    (List.map2 (fun p (_, _, refs, _) -> (p, refs)) pages extracted);
  let css =
    List.map
      (fun (u : Lfm_native.Css.url) ->
        let target =
          if not (Refs.local u.url) then None
          else
            match
              locate boundary ~also:[] ~file:u.file ~line:u.line ~column:u.column
                ~dir:(Filename.dirname u.file) u.url
            with
            | Ok (abs, frag) ->
                ignore (S.source st abs);
                others := (abs, css_kind abs) :: !others;
                Some (abs, frag)
            | Error d ->
                report d;
                None
        in
        (u, target))
      css_urls
  in
  (* The site's icon: the home page's, else the first page's that has one, else an identicon. *)
  let home_first = home_first pages in
  let site_icon =
    match List.find_map (fun (p : page) -> Hashtbl.find_opt page_icon p.path) home_first with
    | Some abs -> Some abs
    | None when pages = [] -> None
    | None ->
        (* Seeded by the site's URL, or its folder's name: the same in every checkout. *)
        let svg =
          Icons.identicon
            (match site with Some b -> Lfm_site.Url.to_string b | None -> Filename.basename root)
        in
        let file = Filename.concat root "icon.svg" in
        Option.map
          (fun path ->
            ignore (S.source st ~display:file path);
            path)
          (S.write_cached st ~file (Digest.to_hex (Digest.string svg) ^ ".svg") svg)
  in
  { comp_dir; memo; page_icon; imgs = List.rev !imgs; others = List.rev !others; css; site_icon }
