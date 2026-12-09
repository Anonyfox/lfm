(* Stages 3 and 4 of a media run: what each resolved reference ships as (responsive WebP variants,
   share images, icon sets, copies), then one native call that encodes what the cache lacks. *)
open Lfm_base
module A = Lfm_html.Html.Attr
module S = Media_state
module R = Media_resolve

type placed =
  | Variants of (Variant.t * string) list * Variant.t
  | Single of Variant.t
  | Copied of S.source
  | Broken

type t = {
  imgs : (string * string * A.t, placed) Hashtbl.t;
  others : (string * Refs.kind, placed) Hashtbl.t;
  icons : (string, Variant.t Icons.set option) Hashtbl.t;
  variants : Variant.registry;
  encoded : int;
  seconds : float;
}

let max_width = 2400
let steps = [ 480; 640; 768; 960; 1200; 1440; 1920; 2400 ]

(* Candidates closer than 10 % in width cost an encode each and look the same. *)
let wider ~than w = w * 10 >= than * 11

(* A fixed width's candidates: 1x, and 2x when it is clearly sharper (a 301 px source for
   width="300" would be a second "1x"). *)
let fixed_widths ~width ~source =
  let one = min width source and two = min (2 * width) source in
  if not (wider ~than:width two) then [ (one, "1x") ]
  else
    let density = float two /. float width in
    [ (one, "1x"); (two, Printf.sprintf "%gx" (Float.round (density *. 100.) /. 100.)) ]

(* A fluid image's candidates: the steps below the source's width, then the source's width itself
   (at most 2400), never empty; and the one src names, the candidate nearest 960 px. *)
let fluid_widths ~source =
  let top = min source max_width in
  let ws = List.filter (fun w -> wider ~than:w top) steps @ [ top ] in
  let fallback =
    List.fold_left (fun best w -> if abs (w - 960) < abs (best - 960) then w else best) top ws
  in
  (List.map (fun w -> (w, Printf.sprintf "%dw" w)) ws, fallback)

let encoded t = t.encoded
let seconds t = t.seconds
let img t (p : S.page) src attrs = Hashtbl.find_opt t.imgs (p.path, src, attrs)
let other t src kind = Hashtbl.find_opt t.others (src, kind)
let icons t src = Option.join (Hashtbl.find_opt t.icons src)

let used t =
  List.map (fun (v : Variant.t) -> Filename.basename v.cache_file) (Variant.all t.variants)

let run st (res : R.t) (pages : S.page list) =
  let report = S.report st in
  (* A file shipped as it is is read now, while planning: one that cannot be read (no permission,
     vanished) is reported at its reference and broken, never an exception in the parallel phase. *)
  let copied ~file (s : S.source) =
    match S.digest st s with
    | _ -> Copied s
    | exception Sys_error e ->
        report
          (Rule.at Compile_rules.missing file
             (Printf.sprintf "%s cannot be read: %s." s.display e)
             ~fix:"Check that the file exists and is readable.");
        Broken
  in
  (* Fonts and an SVG's image files join its cache key by their digests: sources like any other,
     each hashed once, and answered by the index when unchanged, so a warm compile reads none. *)
  let file_digest f =
    match S.digest st (S.source st f) with d -> d | exception Sys_error _ -> "-"
  in
  let variants = Variant.registry ~root:(S.root st) ~file_digest (S.cache st) in
  let variant ?fonts (s : S.source) op =
    Variant.get variants ~digest:(S.digest st s) ~display:s.display ?fonts s.abs op
  in
  let still (s : S.source) =
    match s.info with Some (Ok i) when i.format <> Svg && not i.animated -> Some i | _ -> None
  in
  let readable ~file (s : S.source) =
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
  (* Widths for an <img> from its HTML: a fixed width gets 1x and 2x, a fluid one the steps up to the
     source's own width. *)
  let plan_img ~file (s : S.source) attrs =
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
          | Some w, false -> (
              match
                List.map
                  (fun (cw, d) -> (variant s (Webp cw), d))
                  (fixed_widths ~width:w ~source:sw)
              with
              | [ (one, _) ] -> Single one
              | (one, _) :: _ as vs -> Variants (vs, one)
              | [] -> Broken)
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
              let ws, fb = fluid_widths ~source:sw in
              let vs = List.map (fun (w, d) -> (variant s (Webp w), d)) ws in
              let fallback = fst (List.find (fun ((v : Variant.t), _) -> v.width = fb) vs) in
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
    let shared = Filename.concat (S.root st) "_shared" in
    let comps =
      match Sys.readdir shared with
      | names -> Array.to_list names |> List.map (Filename.concat shared)
      | exception Sys_error _ -> []
    in
    List.sort_uniq compare (in_dir (Filename.dirname svg) @ List.concat_map in_dir comps)
  in
  let plan_other ~file (s : S.source) (kind : Refs.kind) =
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
  let imgs = Hashtbl.create 32 in
  List.iter
    (fun (u : R.img_use) ->
      let key = (u.page.path, u.src, u.attrs) in
      if not (Hashtbl.mem imgs key) then
        Hashtbl.replace imgs key (plan_img ~file:u.file (S.source st u.src) u.attrs))
    (R.imgs res);
  (* The plan of any other reference is the same wherever it appears. *)
  let others = Hashtbl.create 32 in
  List.iter
    (fun (abs, kind) ->
      if not (Hashtbl.mem others (abs, kind)) then
        let s = S.source st abs in
        Hashtbl.replace others (abs, kind) (plan_other ~file:s.display s kind))
    (R.others res);
  (* Each icon source yields its whole set; a small raster source is reported once. *)
  let icons = Hashtbl.create 4 in
  List.iter
    (fun (p : S.page) ->
      match R.icon_of res p with
      | Some abs when not (Hashtbl.mem icons abs) ->
          let s = S.source st abs in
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
          Hashtbl.replace icons abs set
      | _ -> ())
    pages;
  (* ── 4. Encode what the cache lacks, in one call ── *)
  let encoded, seconds =
    match Prof.stage "    encode" (fun () -> Variant.encode variants) with
    | Ok (n, secs) ->
        (* Each failed variant at its source; after an engine failure, its one finding says it
           all. *)
        List.iter
          (fun (v : Variant.t) ->
            let shown = (S.source st v.src).display in
            let at why fix =
              report
                (Rule.at Compile_rules.image shown
                   (Printf.sprintf "%s could not be encoded: %s." shown why)
                   ~fix)
            in
            match v.failed with
            | Some (Bad_image why) -> at why "Export it again as JPEG, PNG or WebP."
            | Some (Not_written why) ->
                at why "Check that .lfm/ is writable and the disk has space."
            | None -> ())
          (Variant.all variants);
        (n, secs)
    | Error e ->
        report
          (Rule.report Compile_rules.engine e
             ~fix:"Report this to lfm with the images that caused it.");
        (0, 0.)
  in
  { imgs; others; icons; variants; encoded; seconds }
