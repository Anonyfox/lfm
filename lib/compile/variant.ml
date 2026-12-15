(* An encoded image (6.2): what is made from which source, its cache entry keyed by every input, its
   name under _assets/, and running the encoder for the ones the cache lacks. *)
open Lfm_base
module I = Lfm_native.Image

type op = Webp of int | Social | Icon of Icons.size

let webp_quality = 78.
let social_quality = 82.

(* The encoder's identity: the native archive's key, which changes with every source, lock file and
   toolchain behind it, so a new encoder never serves an old cache entry. *)
let encoder = Lfm_base.Shared.once Lfm_native.Image.encoder

type t = {
  src : string;
  display : string;
  op : op;
  cache_file : string;
  mutable name : string;
  fonts : string list;
  width : int;
  mutable bytes : int;
  mutable failed : I.failure option;
}

type registry = {
  version : string;
  cache : string;
  root : string;
  table : (string, t) Hashtbl.t;
  file_digest : string -> string;
      (** fonts and SVG images: the caller's digest, which its index answers for unchanged files *)
  images : (string * string, string list) Hashtbl.t;  (** each SVG's image files, read once *)
}

let registry ~root ~file_digest cache =
  {
    version = encoder ();
    cache;
    root;
    table = Hashtbl.create 64;
    file_digest;
    images = Hashtbl.create 8;
  }

(* The files an SVG's <image> and <feImage> elements name (href or xlink:href, as the SVG is parsed:
   any spacing, unquoted values, entities decoded), relative to the SVG's own folder: their bytes
   are inputs of every encode of it, so they join its cache key. data: URLs and anything with a
   scheme are not files; links in <a href> are not images. *)
let declared_images ~display src =
  if not (Ext.svg display) then []
  else
    let module S = Lfm_tmpl.Structure in
    let text = Option.value ~default:"" (Fs.read src) in
    (* Most SVGs name no image: they are not parsed at all. *)
    if not (Text.contains (String.lowercase_ascii text) "image") then []
    else
      match Result.bind (Lfm_tmpl.Parser.parse ~file:display text) S.build with
      | Error _ -> []
      | Ok nodes ->
          let found = ref [] in
          let value parts =
            Lfm_html.Html.unescape
              (String.concat ""
                 (List.filter_map (function S.Lit s -> Some s | S.Hole _ -> None) parts))
          in
          let rec walk = function
            | S.Element { name; attrs; children; _ } ->
                if String.lowercase_ascii name = "image" || String.lowercase_ascii name = "feimage"
                then
                  List.iter
                    (function
                      | S.Attr { name = "href" | "xlink:href"; value = Some parts; _ } ->
                          let v = String.trim (value parts) in
                          if v <> "" && (not (String.contains v ':')) && v.[0] <> '#' then
                            found := Filename.concat (Filename.dirname display) v :: !found
                      | _ -> ())
                    attrs;
                List.iter walk children
            | S.If { branches; else_; _ } ->
                List.iter (fun (_, b) -> List.iter walk b) branches;
                Option.iter (List.iter walk) else_
            | S.For { body; _ } | S.Call_block { body; _ } -> List.iter walk body
            | _ -> ()
          in
          List.iter walk nodes;
          List.sort_uniq compare !found

(* The decoder also sees XML entities that the HTML-based planner may not.
   Include its actual dependencies, retaining the conservative fallback for
   malformed markup, and refuse links outside the root before reading. *)
let svg_images ~root ~display src =
  if not (Ext.svg display) then []
  else
    let links =
      match Fs.read src with
      | Some text when Text.contains (String.lowercase_ascii text) "image" ->
          List.filter_map
            (fun href ->
              if
                Filename.is_relative href
                && (not (String.contains href ':'))
                && not (List.mem ".." (String.split_on_char '/' href))
              then Some (Filename.concat (Filename.dirname display) href)
              else None)
            (I.svg_links text)
      | _ -> []
    in
    let inside file =
      Fs.is_under ~dir:(Fs.absolute root) (Fs.absolute file)
      &&
        try Fs.is_under ~dir:(Fs.realpath root) (Fs.realpath file) with Unix.Unix_error _ -> false
    in
    List.sort_uniq compare (List.filter inside (links @ declared_images ~display src))

(* The share card's size: what og:image:width and og:image:height say about it. *)
let social_w, social_h = (1200, 630)

let spec = function
  | Webp w -> (Printf.sprintf "webp:%d:q%g" w webp_quality, "webp")
  | Social -> (Printf.sprintf "social:%dx%d:cover:q%g" social_w social_h social_quality, "jpg")
  | Icon (Icons.Ico _ as z) -> ("icon:" ^ Icons.label z, "ico")
  | Icon z -> ("icon:" ^ Icons.label z, "png")

let images_of r ~display src =
  match Hashtbl.find_opt r.images (display, src) with
  | Some l -> l
  | None ->
      let l = svg_images ~root:r.root ~display src in
      Hashtbl.replace r.images (display, src) l;
      l

let get r ~digest ~display ?(fonts = []) src op =
  let op_s, ext = spec op in
  let file_key files = String.concat "," (List.map r.file_digest files) in
  let key =
    Digest.to_hex
      (Digest.string
         (String.concat "|"
            [ digest; op_s; r.version; file_key fonts; file_key (images_of r ~display src) ]))
  in
  match Hashtbl.find_opt r.table key with
  | Some v -> v
  | None ->
      let v =
        {
          src;
          display;
          op;
          cache_file = Filename.concat r.cache (key ^ "." ^ ext);
          name = "";
          fonts;
          width = (match op with Webp w -> w | Social -> social_w | Icon z -> Icons.px z);
          bytes = 0;
          failed = None;
        }
      in
      Hashtbl.replace r.table key v;
      v

let box v =
  match v.op with
  | Webp _ -> None
  | Social -> Some (social_w, social_h)
  | Icon z -> Some (Icons.px z, Icons.px z)

let all r = Hashtbl.fold (fun _ v acc -> v :: acc) r.table [] |> List.sort compare
let ok v = v.failed = None

let out v =
  match v.op with
  | Webp w -> I.out ~kind:I.Webp ~width:w ~quality:webp_quality v.cache_file
  | Social ->
      I.out ~kind:I.Jpeg ~width:social_w ~height:social_h ~fit:I.Cover ~quality:social_quality
        v.cache_file
  | Icon z -> Icons.out z v.cache_file

(* The private key chooses what to reuse. Only encoded bytes can
   fingerprint a public URL, on a cache hit as on a fresh encode. *)
let ready v data =
  let short = String.sub (Digest.to_hex (Digest.string data)) 0 10 in
  let st = Ext.stem v.display in
  v.bytes <- String.length data;
  v.name <-
    (match v.op with
    | Webp w -> Printf.sprintf "%s-%d-%s.webp" st w short
    | Icon z -> Printf.sprintf "%s-%s-%s.%s" st (Icons.label z) short (snd (spec v.op))
    | Social ->
        Printf.sprintf "%s-%s.jpg" (if Text.contains st "share" then st else st ^ "-share") short)

let encode r =
  let all = all r in
  (* A cache entry is whole or absent (written atomically); an empty one is not trusted. *)
  let todo =
    List.filter
      (fun v ->
        match Fs.read v.cache_file with
        | None | Some "" -> true
        | Some data ->
            ready v data;
            false)
      all
  in
  (* One job per source as decoded: the same file with other fonts (an SVG as share card and as
     icon) or from another folder (its images) decodes differently. *)
  let key v = (v.src, v.fonts, Filename.dirname v.display) in
  let by_key = Hashtbl.create 16 in
  List.iter
    (fun v ->
      Hashtbl.replace by_key (key v)
        (v :: Option.value ~default:[] (Hashtbl.find_opt by_key (key v))))
    todo;
  let groups =
    Hashtbl.fold (fun k vs acc -> (k, List.rev vs) :: acc) by_key [] |> List.sort compare
  in
  let jobs =
    List.map
      (fun ((src, fonts, dir), vs) ->
        {
          I.src;
          fonts;
          images =
            (match vs with
            | v :: _ when Ext.svg v.display -> Some { I.base = dir; root = r.root }
            | _ -> None);
          outs = List.map (fun v -> (v, out v)) vs;
        })
      groups
  in
  let started = Unix.gettimeofday () in
  let answer = I.encode ~emit:Lfm_base.Fs.install jobs in
  let seconds = Unix.gettimeofday () -. started in
  match answer with
  | Error e ->
      (* Nothing was encoded: every variant this run needed is failed, never left looking fine.
         The caller reports the engine's error once. *)
      List.iter (fun v -> v.failed <- Some (I.Bad_image e)) todo;
      Error e
  | Ok results ->
      List.iter
        (fun ((job : t I.job), result) ->
          match result with
          | Error e -> List.iter (fun (v, _) -> v.failed <- Some (I.Bad_image e)) job.outs
          | Ok outs ->
              List.iter
                (fun (v, w) -> match w with Error e -> v.failed <- Some e | Ok () -> ())
                outs)
        results;
      List.iter
        (fun v ->
          if v.failed = None then
            match (Fs.stamp v.cache_file, Fs.read v.cache_file) with
            | Some stamp, Some data when data <> "" ->
                Stage.produced v.cache_file stamp;
                ready v data
            | _ -> v.failed <- Some (I.Not_written "it is missing from the cache"))
        todo;
      Ok (List.length todo, seconds)

let mime v =
  match v.op with
  | Webp _ -> "image/webp"
  | Social -> "image/jpeg"
  | Icon (Icons.Ico _) -> "image/x-icon"
  | Icon _ -> "image/png"

let data_url v =
  Option.map (fun b -> "data:" ^ mime v ^ ";base64," ^ Base64.encode b) (Fs.read v.cache_file)

let%fixture file_digest f =
  match Fs.read f with Some s -> Digest.to_hex (Digest.string s) | None -> "-"

let%test "a variant is made once per input set, named after the author's file" =
  Lfm_testkit.with_temp_dir "lfm-variant" @@ fun d ->
  let r = registry ~root:d ~file_digest (Filename.concat d ".lfm/img") in
  let a = get r ~digest:"abc" ~display:"/s/hero.jpg" "/s/hero.jpg" (Webp 480) in
  let b = get r ~digest:"abc" ~display:"/s/hero.jpg" "/s/hero.jpg" (Webp 480) in
  let c = get r ~digest:"abc" ~display:"/s/hero.jpg" "/s/hero.jpg" (Webp 960) in
  let e = get r ~digest:"other" ~display:"/s/hero.jpg" "/s/hero.jpg" (Webp 480) in
  ready a "bytes";
  a == b && a != c && a.cache_file <> e.cache_file
  && String.starts_with ~prefix:"hero-480-" a.name
  && Filename.check_suffix a.name ".webp"
  && List.length (all r) = 3

let%test "an SVG's image files are inputs of its cache key" =
  Lfm_testkit.with_temp_dir "lfm-variant" @@ fun d ->
  let svg = Filename.concat d "card.svg" and img = Filename.concat d "photo.png" in
  Fs.write_atomic svg
    {|<svg xmlns="http://www.w3.org/2000/svg"><image href = "photo.png"/><image href="data:x"/><a href="other.png"></a><feImage xlink:href=photo.png /></svg>|};
  Fs.write_atomic img "one";
  let key () =
    (get
       (registry ~root:d ~file_digest (Filename.concat d "c"))
       ~digest:"s" ~display:svg svg Social)
      .cache_file
  in
  let before = key () in
  Fs.write_atomic img "two";
  svg_images ~root:d ~display:svg svg = [ img ] && key () <> before

let%test "the same bytes across encoder versions keep their URL on hits and misses" =
  Lfm_testkit.with_temp_dir "lfm-version" @@ fun d ->
  let src = Filename.concat d "hero.svg" in
  Fs.write_atomic src (Icons.identicon "hero");
  let build version =
    let r = { (registry ~root:d ~file_digest d) with version } in
    let v = get r ~digest:(file_digest src) ~display:src src (Icon (Ico 32)) in
    let count, _ = Result.get_ok (encode r) in
    assert (ok v);
    (v, count)
  in
  let a, first = build "one" in
  let b, second = build "two" in
  let c, hit = build "two" in
  let name = b.name in
  ready b "different bytes";
  first = 1 && second = 1 && hit = 0 && a.cache_file <> b.cache_file
  && Fs.read_exn a.cache_file = Fs.read_exn b.cache_file
  && a.name = name && c.name = name && name <> b.name
