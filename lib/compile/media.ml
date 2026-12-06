(* Files the pages reference (5.4, 6.2): resolved from the file each reference is written in, checked
   against the site's boundary, probed in one native call, planned into variants, encoded in one native
   call into the .lfm/ cache, and placed inline or as content-hashed files under /_assets/. *)
open Lfm_base
module H = Lfm_tmpl.Html
module I = Lfm_native.Image

type mode = [ `Dynamic | `Compact | `Efficient ]
type page = { path : string; dir : string; html : H.node list; config_dirs : string -> string list }

type result = {
  pages : (string * H.node list) list;
  css : (string * string) list;
  files : Output.t list;
  findings : Diagnostic.t list;
  cache : string;
  used : string list;
  encoded : int;
  seconds : float;
}

let inline_limit = 24 * 1024
let max_width = 2400
let steps = [ 480; 640; 768; 960; 1200; 1440; 1920; 2400 ]
let webp_quality = 78.
let social_quality = 82.

(* Bump when an encode changes for the same inputs, so stale cache entries are never reused. *)
let recipe = "img1"
let lower = String.lowercase_ascii

let rec mkdir_p d =
  if d <> "" && d <> "/" && not (Sys.file_exists d) then (
    mkdir_p (Filename.dirname d);
    try Sys.mkdir d 0o755 with Sys_error _ -> ())

let contains s sub =
  let n = String.length s and m = String.length sub in
  let rec at i = i + m <= n && (String.sub s i m = sub || at (i + 1)) in
  m = 0 || at 0

(* Template syntax in a file: only then is an SVG rendered (5.5); any other SVG ships as it is. *)
let templated s = contains s "{{" || contains s "{%" || contains s "{#"

let ext f =
  match String.rindex_opt (Filename.basename f) '.' with
  | Some i ->
      let b = Filename.basename f in
      lower (String.sub b (i + 1) (String.length b - i - 1))
  | None -> ""

let raster_ext = function "jpg" | "jpeg" | "png" | "webp" | "gif" -> true | _ -> false

let image_ext e =
  raster_ext e || e = "svg" || e = "avif" || e = "heic" || e = "tif" || e = "tiff" || e = "bmp"

(* A file name's stem as a URL-safe slug: "Hero Photo (1).JPG" → "hero-photo-1". *)
let stem f =
  let b = Filename.remove_extension (Filename.basename f) in
  let buf = Buffer.create (String.length b) in
  let dash = ref false in
  String.iter
    (fun c ->
      match Char.lowercase_ascii c with
      | ('a' .. 'z' | '0' .. '9') as c ->
          if !dash && Buffer.length buf > 0 then Buffer.add_char buf '-';
          dash := false;
          Buffer.add_char buf c
      | _ -> dash := true)
    b;
  let s = Buffer.contents buf in
  let s = if String.length s > 40 then String.sub s 0 40 else s in
  if s = "" then "file" else s

let is_under ~dir p =
  p = dir
  || (String.length p > String.length dir && String.sub p 0 (String.length dir + 1) = dir ^ "/")

let relative_to_cwd file =
  let cwd = Sys.getcwd () ^ "/" in
  if String.length file > String.length cwd && String.sub file 0 (String.length cwd) = cwd then
    String.sub file (String.length cwd) (String.length file - String.length cwd)
  else file

let finding ?(severity = Severity.Error) rule file message fix : Diagnostic.t =
  {
    rule = Rule_id.v rule;
    severity;
    location = Some { file = relative_to_cwd file; line = 1; column = 1 };
    message;
    fix;
  }

(* ── Head helpers ── *)

let meta_prop attrs =
  match (Refs.attr attrs "property", Refs.attr attrs "name") with
  | Some p, _ | None, Some p -> Some (lower p)
  | None, None -> None

let rec has_meta prop = function
  | [] -> false
  | H.Element { name = "meta"; attrs; _ } :: _ when meta_prop attrs = Some prop -> true
  | H.Element { children; _ } :: rest -> has_meta prop children || has_meta prop rest
  | H.Origin (_, children) :: rest -> has_meta prop children || has_meta prop rest
  | _ :: rest -> has_meta prop rest

(* Insert nodes right after the first [<meta>] with this property: sharing tags stay together, early
   in the document where crawlers read. *)
let insert_after_meta prop extra nodes =
  let rec go = function
    | [] -> ([], false)
    | (H.Element { name = "meta"; attrs; _ } as m) :: rest when meta_prop attrs = Some prop ->
        ((m :: extra) @ rest, true)
    | H.Element e :: rest -> (
        match go e.children with
        | children, true -> (H.Element { e with children } :: rest, true)
        | _, false ->
            let rest, ok = go rest in
            (H.Element e :: rest, ok))
    | n :: rest ->
        let rest, ok = go rest in
        (n :: rest, ok)
  in
  fst (go nodes)

let meta prop content =
  H.Element
    {
      name = "meta";
      attrs = [ ("property", Some prop); ("content", Some (H.escape_text content)) ];
      children = [];
      self_closing = false;
    }

(* ── Variants ── *)

type op = Webp of int | Social | Icon of Icons.size

type variant = {
  src : string;
  op : op;
  cache_file : string;
  name : string;  (** Inside _assets/. *)
  fonts : string list;  (** Font files for an SVG's text (share cards). *)
  width : int;
  mutable bytes : int;
  mutable failed : string option;
}

(* How one reference ships. *)
type placed =
  | Variants of (variant * string) list * variant
      (** Candidates with their srcset descriptors, and the one [src] names. *)
  | Single of variant
  | Copied of string  (** A source file shipped as it is. *)
  | Broken  (** Reported; the reference is left as written. *)

type source = {
  abs : string;
  mutable pages : string list;
  mutable info : I.info option;
  mutable digest : string option;
}

(* ── The index: what lfm knows about each source, valid while its size, mtime and inode hold. An
   unchanged image is neither read nor probed again, so a warm compile stays in milliseconds however
   large the photos (6.3). ── *)

type known = { stamp : string; digest : string option; probed : I.info option }

let stamp abs =
  match Unix.stat abs with
  | st -> Some (Printf.sprintf "%d:%.6f:%d" st.st_size st.st_mtime st.st_ino)
  | exception Unix.Unix_error _ -> None

let load_index file =
  let t = Hashtbl.create 64 in
  (match In_channel.with_open_bin file In_channel.input_all with
  | text ->
      List.iter
        (fun line ->
          match String.split_on_char '\t' line with
          | [ abs; stamp; digest; format; w; h; alpha; animated ] ->
              let probed =
                match (int_of_string_opt w, int_of_string_opt h) with
                | Some width, Some height when format <> "-" ->
                    Some
                      {
                        I.path = abs;
                        format;
                        width;
                        height;
                        alpha = alpha = "1";
                        animated = animated = "1";
                        error = "";
                      }
                | _ -> None
              in
              Hashtbl.replace t abs
                { stamp; digest = (if digest = "-" then None else Some digest); probed }
          | _ -> ())
        (String.split_on_char '\n' text)
  | exception Sys_error _ -> ());
  t

let index_text entries =
  let b = Buffer.create 4096 in
  List.iter
    (fun (abs, k) ->
      (* Paths with tabs or newlines are simply not remembered. *)
      if not (String.contains abs '\t' || String.contains abs '\n') then (
        let f, w, h, a, an =
          match k.probed with
          | Some i ->
              ( i.format,
                string_of_int i.width,
                string_of_int i.height,
                (if i.alpha then "1" else "0"),
                if i.animated then "1" else "0" )
          | None -> ("-", "-", "-", "-", "-")
        in
        Buffer.add_string b
          (String.concat "\t" [ abs; k.stamp; Option.value ~default:"-" k.digest; f; w; h; a; an ]);
        Buffer.add_char b '\n'))
    (List.sort compare entries);
  Buffer.contents b

let run ?(par = Lfm_par.sequential) ~(mode : mode) ~root ~outdir ~base_path ~site_url ~comp_dir
    ~render_svg (pages : page list) css_urls =
  let root = Refs.absolute root and outdir = Refs.absolute outdir in
  let cache = Filename.concat root ".lfm/img" in
  let index_file = Filename.concat root ".lfm/index" in
  let index = load_index index_file in
  let stamps = Hashtbl.create 64 in
  let stamp_of abs =
    match Hashtbl.find_opt stamps abs with
    | Some s -> s
    | None ->
        let s = stamp abs in
        Hashtbl.replace stamps abs s;
        s
  in
  let known abs =
    match (Hashtbl.find_opt index abs, stamp_of abs) with
    | Some k, Some s when k.stamp = s -> Some k
    | _ -> None
  in
  let real_root = try Unix.realpath root with Unix.Unix_error _ -> root in
  let findings = ref [] in
  (* The rewrite runs per page in parallel: from then on nothing is reported, and the few tables it
     still writes (what ships, copies, manifests) are guarded by one lock. *)
  let quiet = ref false and lock = Mutex.create () in
  let locked f = Mutex.protect lock f in
  let report d = if not !quiet then if not (List.mem d !findings) then findings := d :: !findings in
  let sources : (string, source) Hashtbl.t = Hashtbl.create 64 in
  let source abs =
    locked @@ fun () ->
    match Hashtbl.find_opt sources abs with
    | Some s -> s
    | None ->
        let s = { abs; pages = []; info = None; digest = None } in
        Hashtbl.replace sources abs s;
        s
  in
  let asset_url name = base_path ^ "_assets/" ^ name in
  (* Platforms fetch a share image from its absolute URL; without the site's url it stays a path and
     the sharing checks report it. *)
  let absolute_url u =
    if site_url = "" then u
    else
      let origin =
        match String.index_from_opt site_url (min (String.length site_url) 8) '/' with
        | Some i -> String.sub site_url 0 i
        | None -> site_url
      in
      origin ^ u
  in
  let origin_file (p : page) origin =
    if origin = "" then Filename.concat p.dir "page.html"
    else Filename.concat (comp_dir origin) (origin ^ ".html")
  in
  (* A relative reference → the file it names, or why it cannot ship. *)
  (* A value from config resolves from that config file's folder (5.4): when the reference is not
     there from where it is printed, the folders of the config files that hold its text are tried. *)
  let resolve ?(also = []) ~file ~dir u =
    let path, frag = Refs.split u in
    let at d = Refs.absolute (Filename.concat d (Refs.unpercent path)) in
    let abs =
      match List.find_opt (fun d -> Sys.file_exists (at d)) (dir :: also) with
      | Some d -> at d
      | None -> at dir
    in
    let shown = relative_to_cwd abs in
    let bad rule msg fix =
      report (finding rule file msg fix);
      Error ()
    in
    if not (is_under ~dir:root abs) then
      bad "assets.outside"
        (Printf.sprintf "%s leads outside the site, to %s." u shown)
        "Move the file into the site (a page's folder, or _shared/ when several pages use it) and \
         reference it from there."
    else if is_under ~dir:outdir abs || is_under ~dir:(Filename.concat root ".lfm") abs then
      bad "assets.outside"
        (Printf.sprintf "%s points into lfm's own output or cache." u)
        "Reference the source file, not a compiled one."
    else
      match Unix.stat abs with
      | exception Unix.Unix_error _ ->
          bad "assets.missing"
            (Printf.sprintf "%s does not exist (looked for %s)." u shown)
            "Add the file there, or fix the path: it is relative to the file it is written in."
      | st when st.st_kind = Unix.S_DIR ->
          bad "assets.missing"
            (Printf.sprintf "%s is a folder, not a file." u)
            "Name the file inside it."
      | _ -> (
          match Unix.realpath abs with
          | real when not (is_under ~dir:real_root real) ->
              bad "assets.outside"
                (Printf.sprintf "%s is a symlink to %s, outside the site." u real)
                "Copy the file into the site instead of linking to it."
          | _ -> Ok (abs, frag)
          | exception Unix.Unix_error _ -> Ok (abs, frag))
  in
  (* An SVG with template syntax is rendered (5.5) into the cache, once per owner, and from then on
     is an ordinary SVG: a share card for the page that shares it, an SVG in a page's folder for that
     page, any other for the site alone. *)
  let rendered = Hashtbl.create 8 and original = Hashtbl.create 8 and svg_used = ref [] in
  let owner_of ?social abs =
    match social with
    | Some (p : page) -> Some p.path
    | None ->
        List.find_map
          (fun (p : page) -> if is_under ~dir:p.dir abs then Some p.path else None)
          pages
  in
  let effective ?social abs =
    if ext abs <> "svg" then Ok abs
    else
      locked @@ fun () ->
      let owner = owner_of ?social abs in
      match Hashtbl.find_opt rendered (abs, owner) with
      | Some r -> r
      | None ->
          let r =
            match In_channel.with_open_bin abs In_channel.input_all with
            | exception Sys_error _ -> Ok abs
            | text when not (templated text) -> Ok abs
            | _ -> (
                match render_svg ~owner ~file:abs with
                | Error ds ->
                    List.iter report ds;
                    Error ()
                | Ok svg ->
                    let name = Digest.to_hex (Digest.string svg) ^ ".svg" in
                    let path = Filename.concat cache name in
                    if not (Sys.file_exists path) then (
                      let tmp = path ^ ".tmp" in
                      mkdir_p cache;
                      Out_channel.with_open_bin tmp (fun oc -> output_string oc svg);
                      Sys.rename tmp path);
                    svg_used := name :: !svg_used;
                    Hashtbl.replace original path abs;
                    Ok path)
          in
          Hashtbl.replace rendered (abs, owner) r;
          r
  in
  (* Each reference resolves once: the collect pass fills the memo, the parallel rewrite only reads
     it and reports nothing. *)
  let memo = Hashtbl.create 256 in
  let resolve ?social ?(also = []) ~file ~dir u =
    let key = (file, dir, u, also, Option.map (fun (p : page) -> p.path) social) in
    match Hashtbl.find_opt memo key with
    | Some r -> r
    | None ->
        let r =
          Result.bind (resolve ~also ~file ~dir u) (fun (abs, frag) ->
              Result.map (fun a -> (a, frag)) (effective ?social abs))
        in
        if not !quiet then Hashtbl.replace memo key r;
        r
  in
  let display a = Option.value ~default:a (Hashtbl.find_opt original a) in

  (* ── 1. Collect: each page's references as written, in parallel; then resolved here, once. ── *)
  let img_uses =
    ref []
    (* (page, file, abs, attrs) *)
  in
  let other_uses =
    ref []
    (* (abs, kind) *)
  in
  let page_icon = Hashtbl.create 8 in
  let dir_of (p : page) o = if o = "" then p.dir else comp_dir o in
  let extract (p : page) =
    let refs = ref [] in
    let el ~dir ~origin name attrs =
      if name = "link" then
        match (Refs.attr attrs "rel", Refs.attr attrs "href") with
        | Some rel, Some u
          when List.mem "icon" (String.split_on_char ' ' (lower rel)) && Refs.local u ->
            refs := `Icon (origin, dir, Links.unescape u) :: !refs
        | _ -> ()
      else if name = "img" then
        match Refs.attr attrs "src" with
        | Some u when Refs.local u -> refs := `Img (origin, dir, Links.unescape u, attrs) :: !refs
        | _ -> ()
    in
    let f ~dir ~origin ~kind u =
      match kind with
      | Refs.Img -> ()
      | _ when not (Refs.local u) -> ()
      | kind ->
          let raw = Links.unescape u in
          (* A plain link to a file that is not there is the link checker's: unless it has an
             extension, it may be meant as a page. *)
          let a_link =
            kind = Refs.File && not (String.contains (Filename.basename (fst (Refs.split raw))) '.')
          in
          if not a_link then refs := `Other (origin, dir, kind, raw) :: !refs
    in
    Refs.iter ~dir_of:(dir_of p) ~el ~f ~origin:"" p.html;
    (p, List.rev !refs)
  in
  let extracted = Prof.stage "    collect" (fun () -> Lfm_par.map par extract pages) in
  List.iter
    (fun ((p : page), refs) ->
      let use abs =
        let s = source abs in
        if not (List.mem p.path s.pages) then s.pages <- p.path :: s.pages
      in
      List.iter
        (function
          | `Icon (origin, dir, raw) -> (
              if
                (* The page's icon: its first <link rel=icon>. *)
                not (Hashtbl.mem page_icon p.path)
              then
                match resolve ~also:(p.config_dirs raw) ~file:(origin_file p origin) ~dir raw with
                | Ok (abs, _) -> Hashtbl.replace page_icon p.path abs
                | Error () -> ())
          | `Img (origin, dir, raw, attrs) -> (
              match resolve ~also:(p.config_dirs raw) ~file:(origin_file p origin) ~dir raw with
              | Ok (abs, _) ->
                  use abs;
                  img_uses := (p, origin_file p origin, abs, attrs) :: !img_uses
              | Error () -> ())
          | `Other (origin, dir, kind, raw) -> (
              let social = if kind = Refs.Social then Some p else None in
              match
                resolve ?social ~also:(p.config_dirs raw) ~file:(origin_file p origin) ~dir raw
              with
              | Ok (abs, _) ->
                  use abs;
                  other_uses := (abs, kind) :: !other_uses
              | Error () -> ()))
        refs)
    extracted;
  let css_resolved =
    List.map
      (fun (id, (u : Lfm_native.Css.url)) ->
        let target =
          if not (Refs.local u.url) then None
          else
            match resolve ~file:u.file ~dir:(Filename.dirname u.file) u.url with
            | Ok (abs, frag) ->
                ignore (source abs);
                other_uses :=
                  (abs, if raster_ext (ext abs) then Refs.Picture else Refs.File) :: !other_uses;
                Some (abs, frag)
            | Error () -> None
        in
        (id, u, target))
      css_urls
  in
  (* The site's icon: the home page's, else the first page's that has one, else an identicon. *)
  let site_icon =
    match
      List.find_map
        (fun (p : page) -> Hashtbl.find_opt page_icon p.path)
        (List.filter (fun (p : page) -> p.path = "/") pages
        @ List.filter (fun (p : page) -> p.path <> "/") pages)
    with
    | Some abs -> Some abs
    | None when pages = [] -> None
    | None ->
        let svg = Icons.identicon (if site_url = "" then root else site_url) in
        let name = Digest.to_hex (Digest.string svg) ^ ".svg" in
        let path = Filename.concat cache name in
        if not (Sys.file_exists path) then (
          let tmp = path ^ ".tmp" in
          mkdir_p cache;
          Out_channel.with_open_bin tmp (fun oc -> output_string oc svg);
          Sys.rename tmp path);
        svg_used := name :: !svg_used;
        Hashtbl.replace original path (Filename.concat root "icon.svg");
        ignore (source path);
        Some path
  in
  let icon_of (p : page) =
    match Hashtbl.find_opt page_icon p.path with Some a -> Some a | None -> site_icon
  in
  (* ── 2. Probe every image in one call ── *)
  let to_probe =
    Hashtbl.fold
      (fun abs (s : source) acc ->
        if not (image_ext (ext abs)) then acc
        else
          match known abs with
          | Some { probed = Some i; _ } ->
              s.info <- Some { i with path = abs };
              acc
          | _ -> abs :: acc)
      sources []
  in
  Prof.stage "    probe" (fun () ->
      List.iter
        (fun (i : I.info) -> (Hashtbl.find sources i.path).info <- Some i)
        (I.probe to_probe));
  let digest (s : source) =
    match s.digest with
    | Some d -> d
    | None ->
        let d =
          match known s.abs with
          | Some { digest = Some d; _ } -> d
          | _ -> Digest.to_hex (Digest.file s.abs)
        in
        s.digest <- Some d;
        d
  in
  (* ── 3. Plan ── *)
  let variants : (string, variant) Hashtbl.t = Hashtbl.create 64 in
  (* A share card's text is set in the site's own fonts: TrueType and OpenType files beside the
     template and in the components' folders. *)
  let fonts_for svg =
    let font f = match ext f with "ttf" | "otf" | "ttc" -> true | _ -> false in
    let in_dir d =
      match Sys.readdir d with
      | names ->
          Array.to_list names |> List.filter font
          |> List.map (Filename.concat d)
          |> List.sort compare
      | exception Sys_error _ -> []
    in
    let shared = Filename.concat root "_shared" in
    let comps =
      match Sys.readdir shared with
      | names -> Array.to_list names |> List.sort compare |> List.map (Filename.concat shared)
      | exception Sys_error _ -> []
    in
    List.sort_uniq compare (in_dir (Filename.dirname svg) @ List.concat_map in_dir comps)
  in
  let variant ?(fonts = []) s op =
    let op_s, ext =
      match op with
      | Webp w -> (Printf.sprintf "webp:%d:q%g" w webp_quality, "webp")
      | Social -> (Printf.sprintf "social:1200x630:cover:q%g" social_quality, "jpg")
      | Icon (Icons.Ico _ as z) -> ("icon:" ^ Icons.label z, "ico")
      | Icon z -> ("icon:" ^ Icons.label z, "png")
    in
    let font_key = String.concat "," (List.map (fun f -> Digest.to_hex (Digest.file f)) fonts) in
    let key =
      Digest.to_hex (Digest.string (String.concat "|" [ digest s; op_s; recipe; font_key ]))
    in
    match Hashtbl.find_opt variants key with
    | Some v -> v
    | None ->
        let name =
          match op with
          | Webp w -> Printf.sprintf "%s-%d-%s.webp" (stem (display s.abs)) w (String.sub key 0 10)
          | Icon z ->
              Printf.sprintf "%s-%s-%s.%s"
                (stem (display s.abs))
                (Icons.label z) (String.sub key 0 10) ext
          | Social ->
              let st = stem (display s.abs) in
              Printf.sprintf "%s-%s.jpg"
                (if contains st "share" then st else st ^ "-share")
                (String.sub key 0 10)
        in
        let v =
          {
            src = s.abs;
            op;
            cache_file = Filename.concat cache (key ^ "." ^ ext);
            name;
            fonts;
            width = (match op with Webp w -> w | Social -> 1200 | Icon z -> Icons.px z);
            bytes = 0;
            failed = None;
          }
        in
        Hashtbl.replace variants key v;
        v
  in
  let still s =
    match s.info with
    | Some i when i.error = "" && raster_ext i.format && not i.animated -> Some i
    | _ -> None
  in
  let unreadable ~file s =
    match s.info with
    (* A format browsers show but lfm does not decode (AVIF) ships as the author made it. *)
    | Some _ when ext s.abs = "avif" -> false
    | Some i when i.error <> "" ->
        let empty = match Unix.stat s.abs with st -> st.st_size = 0 | exception _ -> false in
        report
          (finding "assets.image" file
             (if empty then Printf.sprintf "%s is empty." (relative_to_cwd s.abs)
              else
                Printf.sprintf "%s cannot be read as an image: %s." (relative_to_cwd s.abs) i.error)
             "Export it again as JPEG, PNG or WebP.");
        true
    | _ -> false
  in
  (* Widths for an <img> from its HTML: a fixed width gets 1x and 2x, a fluid one the steps up to
     the source's own width. *)
  let plan_img ~file s attrs =
    if unreadable ~file s then Broken
    else
      match still s with
      | None -> Copied s.abs
      | Some i -> (
          let sw = i.width in
          let width =
            match Refs.attr attrs "width" with
            | Some w -> (
                match int_of_string_opt (String.trim w) with
                | Some n when n > 0 -> Some n
                | _ -> None)
            | None -> None
          in
          match (width, Refs.attr attrs "srcset") with
          | _, Some _ -> Single (variant s (Webp (min sw max_width)))
          | Some w, None ->
              let one = variant s (Webp (min w sw)) in
              if sw <= w then Single one
              else
                let two = variant s (Webp (min (2 * w) sw)) in
                let density =
                  let d = float (min (2 * w) sw) /. float w in
                  Printf.sprintf "%gx" (Float.round (d *. 100.) /. 100.)
                in
                Variants ([ (one, "1x"); (two, density) ], one)
          | None, None ->
              if Refs.attr attrs "sizes" = None then
                report
                  (finding ~severity:Severity.Warning "images.sizes" file
                     (Printf.sprintf
                        "%s has neither width nor sizes, so browsers assume it fills the screen \
                         and may load a larger file than it shows."
                        (Filename.basename s.abs))
                     "Add sizes=\"…\" with its displayed width (for example sizes=\"(min-width: \
                      960px) 50vw, 100vw\"), or width=\"…\" for a fixed size.");
              let top = min sw max_width in
              let ws = List.filter (fun w -> w < top) steps @ [ top ] in
              let vs = List.map (fun w -> (variant s (Webp w), Printf.sprintf "%dw" w)) ws in
              let fallback =
                List.fold_left
                  (fun best (v, _) ->
                    if abs (v.width - 960) < abs (best.width - 960) then v else best)
                  (fst (List.hd vs))
                  vs
              in
              if List.length vs = 1 then Single fallback else Variants (vs, fallback))
  in
  let plan_other ~file s (kind : Refs.kind) =
    match kind with
    | Refs.Picture | Refs.Candidates -> (
        if unreadable ~file s then Broken
        else
          match still s with
          | Some i ->
              Single
                (variant s (Webp (if kind = Refs.Picture then min i.width max_width else i.width)))
          | None -> Copied s.abs)
    | Refs.Social -> (
        if unreadable ~file s then Broken
        else
          match s.info with
          | Some i when i.error = "" && i.format = "svg" ->
              let fonts = fonts_for s.abs in
              (if fonts = [] then
                 let text = In_channel.with_open_bin s.abs In_channel.input_all in
                 if contains text "<text" then
                   report
                     (finding ~severity:Severity.Warning "social.fonts" file
                        "The share card has text, but the site has no TrueType or OpenType font \
                         for it, so the text would be missing from the image."
                        "Put the font as .ttf or .otf beside the share card or in a _shared/ \
                         component folder (web fonts in .woff2 are not read here)."));
              Single (variant ~fonts s Social)
          | Some i when i.error = "" && i.format <> "" -> Single (variant s Social)
          | _ -> Copied s.abs)
    | Refs.Img | Refs.Icon | Refs.File -> Copied s.abs
  in
  let img_plans = Hashtbl.create 32 in
  List.iter
    (fun ((p : page), file, abs, attrs) ->
      if not (Hashtbl.mem img_plans (p.path, abs, attrs)) then
        Hashtbl.replace img_plans (p.path, abs, attrs) (plan_img ~file (source abs) attrs))
    (List.rev !img_uses);
  (* The plan of a non-<img> reference is the same wherever it appears. *)
  let other_plans = Hashtbl.create 32 in
  List.iter
    (fun (abs, kind) ->
      if not (Hashtbl.mem other_plans (abs, kind)) then
        Hashtbl.replace other_plans (abs, kind) (plan_other ~file:(display abs) (source abs) kind))
    !other_uses;
  (* Each icon source yields its whole set; a small raster source is reported once. *)
  let icon_sets = Hashtbl.create 4 in
  List.iter
    (fun (p : page) ->
      match icon_of p with
      | Some abs when not (Hashtbl.mem icon_sets abs) ->
          let s = source abs in
          let set =
            if unreadable ~file:(display abs) s then None
            else
              match s.info with
              | Some i when i.error = "" && i.format <> "" ->
                  if i.format <> "svg" && min i.width i.height < 512 then
                    report
                      (finding ~severity:Severity.Warning "icons.small" (display abs)
                         (Printf.sprintf
                            "The icon is %d×%d; the 512 px app icon made from it will be blurry."
                            i.width i.height)
                         "Use an SVG icon, or a PNG of at least 512×512.");
                  Some (List.map (fun z -> (z, variant s (Icon z))) Icons.set)
              | _ -> None
          in
          Hashtbl.replace icon_sets abs set
      | _ -> ())
    pages;
  (* ── 4. Encode what the cache lacks, in one call ── *)
  let todo =
    Hashtbl.fold
      (fun _ v acc ->
        (* An entry is whole or absent (written atomically); an empty one is not trusted. *)
        match Unix.stat v.cache_file with
        | st when st.st_size > 0 -> acc
        | _ | (exception Unix.Unix_error _) -> v :: acc)
      variants []
  in
  let by_src = Hashtbl.create 16 in
  List.iter
    (fun v ->
      Hashtbl.replace by_src v.src (v :: Option.value ~default:[] (Hashtbl.find_opt by_src v.src)))
    todo;
  let jobs =
    Hashtbl.fold
      (fun src vs acc ->
        {
          I.src;
          fonts = (match vs with v :: _ -> v.fonts | [] -> []);
          outs =
            List.map
              (fun v ->
                match v.op with
                | Webp w -> I.out ~kind:I.Webp ~width:w ~quality:webp_quality v.cache_file
                | Social ->
                    I.out ~kind:I.Jpeg ~width:1200 ~height:630 ~fit:I.Cover ~quality:social_quality
                      v.cache_file
                | Icon (Icons.Ico n) ->
                    I.out ~kind:I.Ico ~width:n ~height:n ~fit:(I.Pad 1.) v.cache_file
                | Icon (Icons.Png n) ->
                    I.out ~kind:I.Png ~width:n ~height:n ~fit:(I.Pad 1.) v.cache_file
                | Icon (Icons.Apple n) ->
                    I.out ~kind:I.Png ~width:n ~height:n ~fit:(I.Pad 1.)
                      ~background:(255, 255, 255, 255) v.cache_file
                | Icon (Icons.Maskable n) ->
                    I.out ~kind:I.Png ~width:n ~height:n ~fit:(I.Pad 0.7)
                      ~background:(255, 255, 255, 255) v.cache_file)
              vs;
        }
        :: acc)
      by_src []
  in
  let encode_started = Unix.gettimeofday () in
  let results = Prof.stage "    encode" (fun () -> I.encode jobs) in
  let encode_seconds = Unix.gettimeofday () -. encode_started in
  List.iter
    (fun (r : I.result) ->
      List.iter
        (fun (w : I.written) ->
          if w.error <> "" || r.error <> "" then
            Hashtbl.iter
              (fun _ v ->
                if v.cache_file = w.path then
                  v.failed <- Some (if r.error <> "" then r.error else w.error))
              variants)
        r.outs)
    results;
  Hashtbl.iter
    (fun _ v ->
      match v.failed with
      | Some e ->
          let disk =
            List.exists
              (contains (lower e))
              [ "permission denied"; "no space"; "read-only"; "quota" ]
          in
          report
            (finding "assets.image" (display v.src)
               (Printf.sprintf "%s could not be encoded: %s." (relative_to_cwd (display v.src)) e)
               (if disk then "Check that .lfm/ is writable and the disk has space."
                else "Export it again as JPEG, PNG or WebP."))
      | None -> (
          match Unix.stat v.cache_file with
          | st -> v.bytes <- st.st_size
          | exception Unix.Unix_error _ -> v.failed <- Some "missing from the cache"))
    variants;
  (* ── 5. Place ── *)
  let files = Hashtbl.create 32 in
  let ship v =
    Hashtbl.replace files ("_assets/" ^ v.name) (Output.Link v.cache_file);
    asset_url v.name
  in
  let as_file v = locked (fun () -> ship v) in
  let copied = Hashtbl.create 16 in
  let copy s =
    locked @@ fun () ->
    match Hashtbl.find_opt copied s.abs with
    | Some url -> url
    | None ->
        let e = ext s.abs in
        let name =
          Printf.sprintf "%s-%s%s"
            (stem (display s.abs))
            (String.sub (digest s) 0 10)
            (if e = "" then "" else "." ^ e)
        in
        Hashtbl.replace files ("_assets/" ^ name) (Output.Copy s.abs);
        let url = asset_url name in
        Hashtbl.replace copied s.abs url;
        url
  in
  let mime_of a =
    match ext a with
    | "svg" -> "image/svg+xml"
    | "gif" -> "image/gif"
    | "png" -> "image/png"
    | "jpg" | "jpeg" -> "image/jpeg"
    | "webp" -> "image/webp"
    | "avif" -> "image/avif"
    | "woff2" -> "font/woff2"
    | "woff" -> "font/woff"
    | "ttf" -> "font/ttf"
    | "otf" -> "font/otf"
    | _ -> "application/octet-stream"
  in
  let file_data_url a =
    "data:" ^ mime_of a ^ ";base64,"
    ^ Base64.encode (In_channel.with_open_bin a In_channel.input_all)
  in
  (* An image shipped as it is (SVG, animated GIF) is inlined by the same rule as an encoded one. *)
  let copy_inline_ok ~shared a =
    image_ext (ext a)
    &&
    match mode with
    | `Compact -> true
    | `Efficient -> false
    | `Dynamic -> (
        (not shared)
        && match Unix.stat a with st -> st.st_size <= inline_limit | exception _ -> false)
  in
  let data_url v =
    let mime =
      match v.op with
      | Webp _ -> "image/webp"
      | Social -> "image/jpeg"
      | Icon (Icons.Ico _) -> "image/x-icon"
      | Icon _ -> "image/png"
    in
    "data:" ^ mime ^ ";base64,"
    ^ Base64.encode (In_channel.with_open_bin v.cache_file In_channel.input_all)
  in
  let inline_ok ~shared v =
    v.failed = None
    &&
    match mode with
    | `Compact -> true
    | `Efficient -> false
    | `Dynamic -> (not shared) && v.bytes <= inline_limit
  in
  let ok v = v.failed = None in
  let shared abs = List.length (source abs).pages > 1 in
  let place_other (abs, kind) frag =
    match Hashtbl.find_opt other_plans (abs, kind) with
    | Some (Single v) when ok v ->
        if kind = Refs.Picture && inline_ok ~shared:(shared abs) v then data_url v
        else if kind = Refs.Social then absolute_url (as_file v)
        else as_file v ^ frag
    | Some (Copied a) when kind = Refs.Social -> absolute_url (copy (source a))
    | Some (Copied a) when kind = Refs.Picture && frag = "" && copy_inline_ok ~shared:(shared abs) a
      ->
        file_data_url a
    | Some (Copied a) -> copy (source a) ^ frag
    | _ -> ""
  in
  (* One manifest per icon source, named after the first page that uses it (the home page first). *)
  let manifests = Hashtbl.create 4 in
  let manifest_for src set =
    locked @@ fun () ->
    match Hashtbl.find_opt manifests src with
    | Some url -> url
    | None ->
        let name =
          match
            List.find_map
              (fun (p : page) -> if icon_of p = Some src then Icons.title p.html else None)
              (List.filter (fun (p : page) -> p.path = "/") pages @ pages)
          with
          | Some t -> t
          | None -> "Site"
        in
        let icon z maskable =
          let v = List.assoc z set in
          (ship v, Icons.px z, maskable)
        in
        let body =
          Icons.manifest ~name
            ~icons:
              [
                icon (Icons.Png 192) false;
                icon (Icons.Png 512) false;
                icon (Icons.Maskable 512) true;
              ]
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
  | Some set -> (
      match List.assoc_opt (Icons.Ico 32) set with
      | Some v when ok v -> Hashtbl.replace files "favicon.ico" (Output.Link v.cache_file)
      | _ -> ())
  | None -> ());
  let rewrite (p : page) =
    let og_size = ref None in
    let el ~dir ~origin name attrs =
      if name = "source" then
        (* Candidates that become WebP change what the <source> offers. *)
        match (Refs.attr attrs "type", Refs.attr attrs "srcset") with
        | Some t, Some set when List.mem (lower (String.trim t)) [ "image/jpeg"; "image/png" ] ->
            let webp (u, _) =
              Refs.local u
              &&
              match
                resolve
                  ~also:(p.config_dirs (Links.unescape u))
                  ~file:(origin_file p origin) ~dir (Links.unescape u)
              with
              | Ok (abs, _) -> (
                  match Hashtbl.find_opt other_plans (abs, Refs.Candidates) with
                  | Some (Single _) -> true
                  | _ -> false)
              | Error () -> false
            in
            let cands = Refs.candidates (Links.unescape set) in
            if cands <> [] && List.for_all webp cands then
              List.map (fun (k, v) -> if k = "type" then (k, Some "image/webp") else (k, v)) attrs
            else attrs
        | _ -> attrs
      else if name <> "img" then attrs
      else
        match Refs.attr attrs "src" with
        | Some u when Refs.local u -> (
            match
              resolve
                ~also:(p.config_dirs (Links.unescape u))
                ~file:(origin_file p origin) ~dir (Links.unescape u)
            with
            | Error () -> attrs
            | Ok (abs, frag) -> (
                let set k v attrs =
                  let v = H.escape_text v in
                  if List.mem_assoc k attrs then
                    List.map (fun (k', x) -> if k' = k then (k, Some v) else (k', x)) attrs
                  else attrs @ [ (k, Some v) ]
                in
                (* An inlined image is one variant: srcset is for files. An authored srcset keeps its
                   image a file, except in compact, where everything is inline. *)
                let authored = Refs.attr attrs "srcset" <> None in
                let may_inline = (not authored) || mode = `Compact in
                let inlined src =
                  set "src" src (List.filter (fun (k, _) -> k <> "srcset" && k <> "sizes") attrs)
                in
                match Hashtbl.find_opt img_plans (p.path, abs, attrs) with
                | Some (Copied a)
                  when may_inline && frag = "" && copy_inline_ok ~shared:(shared abs) a ->
                    inlined (file_data_url a)
                | Some (Copied a) -> set "src" (copy (source a) ^ frag) attrs
                | Some (Single v) when ok v ->
                    if may_inline && inline_ok ~shared:(shared abs) v then inlined (data_url v)
                    else set "src" (as_file v) attrs
                | Some (Variants (vs, fallback)) when List.for_all (fun (v, _) -> ok v) vs ->
                    let largest =
                      List.fold_left
                        (fun m (v, _) -> if v.width > m.width then v else m)
                        fallback vs
                    in
                    if inline_ok ~shared:(shared abs) largest then inlined (data_url largest)
                    else
                      set "src" (as_file fallback) attrs
                      |> set "srcset"
                           (String.concat ", " (List.map (fun (v, d) -> as_file v ^ " " ^ d) vs))
                | _ -> attrs))
        | _ -> attrs
    in
    let f ~dir ~origin ~kind u =
      match kind with
      | Refs.Img -> u
      | _ when not (Refs.local u) -> u
      | kind -> (
          let raw = Links.unescape u in
          let social = if kind = Refs.Social then Some p else None in
          match resolve ?social ~also:(p.config_dirs raw) ~file:(origin_file p origin) ~dir raw with
          | Ok (abs, frag) -> (
              (if kind = Refs.Social && !og_size = None then
                 match Hashtbl.find_opt other_plans (abs, kind) with
                 | Some (Single v) when ok v -> og_size := Some (1200, 630)
                 | Some (Copied a) -> (
                     match (source a).info with
                     | Some i when i.width > 0 -> og_size := Some (i.width, i.height)
                     | _ -> ())
                 | _ -> ());
              match place_other (abs, kind) frag with "" -> u | url -> H.escape_text url)
          | Error () -> u)
    in
    let html = Refs.walk ~dir_of:(dir_of p) ~el ~f ~origin:"" p.html in
    (* The share image's real size, so platforms lay out the preview before fetching it. *)
    let html =
      match !og_size with
      | Some (w, h) when not (has_meta "og:image:width" html || has_meta "og:image:height" html) ->
          insert_after_meta "og:image"
            [ meta "og:image:width" (string_of_int w); meta "og:image:height" (string_of_int h) ]
            html
      | _ -> html
    in
    (* Icons: the links this page lacks, from its icon's set. *)
    let html =
      match Option.bind (icon_of p) (fun a -> Option.join (Hashtbl.find_opt icon_sets a)) with
      | Some set when List.for_all (fun (_, v) -> ok v) set ->
          let src = Option.get (icon_of p) in
          let url z = as_file (List.assoc z set) in
          let manifest = manifest_for src set in
          let own = Hashtbl.mem page_icon p.path in
          let svg_src = ext (display src) = "svg" in
          let links =
            Icons.links ~has:(Icons.declared html) ~authored_svg:(own && svg_src)
              ~ico:(url (Icons.Ico 32))
              ~svg:(if (not own) && svg_src then Some (copy (source src)) else None)
              ~apple:(url (Icons.Apple 180)) ~manifest
          in
          if links = [] then html else fst (Refs.append_to "head" links html)
      | _ -> html
    in
    (p.path, html)
  in
  quiet := true;
  let pages = Prof.stage "    rewrite" (fun () -> Lfm_par.map par rewrite pages) in
  let css =
    List.map
      (fun (_, (u : Lfm_native.Css.url), target) ->
        let url =
          match target with
          | None -> u.url
          | Some (abs, frag) -> (
              let kind = if raster_ext (ext abs) then Refs.Picture else Refs.File in
              match (kind, Hashtbl.find_opt other_plans (abs, kind)) with
              | _, Some (Single v) when ok v ->
                  if inline_ok ~shared:false v then data_url v else as_file v ^ frag
              | _, Some (Copied a)
                when frag = "" && (mode = `Compact || copy_inline_ok ~shared:false a) ->
                  file_data_url a
              | _, Some (Copied a) -> copy (source a) ^ frag
              | _ -> u.url)
        in
        (u.placeholder, url))
      css_resolved
  in
  (* The index keeps this run's sources only, so it never outgrows the site; it is written only when
     it changed. *)
  (let entries =
     Hashtbl.fold
       (fun abs (s : source) acc ->
         match stamp_of abs with
         | Some st ->
             let probed = match s.info with Some i when i.error = "" -> Some i | _ -> None in
             if probed = None && s.digest = None then acc
             else (abs, { stamp = st; digest = s.digest; probed }) :: acc
         | None -> acc)
       sources []
   in
   let text = index_text entries in
   let old =
     try In_channel.with_open_bin index_file In_channel.input_all with Sys_error _ -> ""
   in
   if text <> old then
     try
       mkdir_p (Filename.dirname index_file);
       let tmp = index_file ^ ".tmp" in
       Out_channel.with_open_bin tmp (fun oc -> output_string oc text);
       Sys.rename tmp index_file
     with Sys_error _ -> ());
  {
    pages;
    css;
    files =
      Hashtbl.fold (fun path body acc -> { Output.path; body } :: acc) files [] |> List.sort compare;
    findings = List.rev !findings;
    cache;
    used = Hashtbl.fold (fun _ v acc -> Filename.basename v.cache_file :: acc) variants !svg_used;
    encoded = List.fold_left (fun n (j : I.job) -> n + List.length j.outs) 0 jobs;
    seconds = (if jobs = [] then 0. else encode_seconds);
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
  let root =
    Filename.concat (Filename.get_temp_dir_name ()) (Printf.sprintf "lfm-media-%d" (Unix.getpid ()))
  in
  let p rel = Filename.concat root rel in
  let mkdir d = ignore (Sys.command ("mkdir -p " ^ Filename.quote d)) in
  List.iter mkdir [ p "page"; p "_shared/card"; p "_shared/brand" ];
  let svg file w h =
    let s = p (file ^ ".svg") in
    Out_channel.with_open_bin s (fun oc ->
        Printf.fprintf oc
          "<svg xmlns='http://www.w3.org/2000/svg' width='%d' height='%d'><rect width='%d' \
           height='%d' fill='#2a6'/></svg>"
          w h w h);
    ignore (I.encode [ { I.src = s; fonts = []; outs = [ I.out ~kind:I.Png ~width:w (p file) ] } ])
  in
  svg "page/hero.png" 1000 500;
  svg "page/tiny.png" 40 40;
  svg "_shared/card/c.png" 300 300;
  svg "_shared/brand/logo.png" 64 64;
  let el name attrs = H.Element { name; attrs; children = []; self_closing = false } in
  let img ?(more = []) src = el "img" ([ ("src", Some src); ("alt", Some "") ] @ more) in
  let html =
    [
      img "hero.png" ~more:[ ("width", Some "300") ];
      img "hero.png" ~more:[ ("sizes", Some "50vw") ];
      img "tiny.png" ~more:[ ("width", Some "20") ];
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
  in
  let go mode =
    run ~mode ~root ~outdir:(p "_output") ~base_path:"/" ~site_url:"https://x.test"
      ~comp_dir:(fun n -> p ("_shared/" ^ n))
      ~render_svg:(fun ~owner:_ ~file:_ -> Error [])
      [ page ]
      [ ("p", css_url) ]
  in
  let r = go `Dynamic in
  let efficient = go `Efficient in
  let out = H.to_string (snd (List.hd efficient.pages)) in
  let has s =
    let n = String.length s in
    let rec at i = i + n <= String.length out && (String.sub out i n = s || at (i + 1)) in
    at 0
  in
  let rules = List.map (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule) r.findings in
  let again = go `Dynamic in
  let data_urls (rr : result) =
    List.length
      (String.split_on_char ',' (H.to_string (snd (List.hd rr.pages)))
      |> List.filter (fun s ->
          String.length s >= 11 && String.sub s (String.length s - 11) 11 = "webp;base64"))
  in
  ignore (Sys.command ("rm -rf " ^ Filename.quote root));
  List.sort compare rules = [ "assets.missing"; "assets.outside"; "images.sizes" ]
  (* fixed width: 1x and 2x; fluid: the steps below the source's 1000 px, then 1000 *)
  && has "/_assets/hero-300-"
  && has "-600-" && has " 2x" && has "hero-480-" && has "hero-640-" && has "hero-768-"
  && has "hero-960-" && has "hero-1000-"
  && (not (has "hero-1200-"))
  (* the component's image resolved from its folder; small single-page images inline in dynamic *)
  && has "c-100-"
  && data_urls r > 0
  (* the config path resolved from the root: the one missing file is nope.png *)
  && List.assoc_opt "PH1" r.css <> None
  && r.encoded > 0 && again.encoded = 0
  && data_urls efficient = 0
