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
  pages : (string * H.node list) list;
  css : (string * string) list;
  files : Output.t list;
  shipped : (string * Lfm_check.Page.shipped) list;
  previews : (string * string) list;
}

let run ?(par = Lfm_par.sequential) st (res : R.t) (plan : P.t) ~(mode : Bundling.mode) ~site
    (pages : S.page list) =
  let locked f = S.locked st f in
  let asset_url name = Url.base_path site ^ Output.asset name in
  (* Platforms fetch a share image from its absolute URL; without the site's url it stays a path and
     the sharing checks report it. *)
  let absolute_url = Url.absolute site in
  let files = Hashtbl.create 32 in
  (* What each image file is as it ships, for the checks: its size and pixels. *)
  let shipped = Hashtbl.create 32 in
  (* Each source's variants as they ship, and which source each placed variant comes from. *)
  let by_source = Hashtbl.create 32 and of_variant = Hashtbl.create 32 in
  let pixels (s : S.source) =
    match s.info with
    | Some (Ok i) when i.format <> Lfm_native.Image.Svg -> Some (i.width, i.height)
    | _ -> None
  in
  (* Built before the rewrite, read only by it: [ship] runs under the state's lock. *)
  let source_pixels = Hashtbl.create 32 in
  List.iter (fun (s : S.source) -> Hashtbl.replace source_pixels s.abs (pixels s)) (S.all st);
  let ship (v : Variant.t) =
    Hashtbl.replace files (Output.asset v.name) (Output.Link (Output.file v.cache_file));
    let px =
      match Variant.box v with
      | Some box -> Some box
      | None ->
          Option.map
            (fun (w, h) ->
              (v.width, Float.to_int (Float.round (float v.width *. float h /. float (max 1 w)))))
            (Option.join (Hashtbl.find_opt source_pixels v.src))
    in
    Hashtbl.replace shipped (Output.asset v.name) { Lfm_check.Page.bytes = v.bytes; pixels = px };
    Hashtbl.replace of_variant (Output.asset v.name) v.src;
    Hashtbl.replace by_source v.src
      ((v.width, v.cache_file) :: Option.value ~default:[] (Hashtbl.find_opt by_source v.src));
    asset_url v.name
  in
  let as_file v = locked (fun () -> ship v) in
  let copied = Hashtbl.create 16 in
  let copy (s : S.source) =
    let d = S.digest st s in
    locked @@ fun () ->
    match Hashtbl.find_opt copied s.abs with
    | Some url -> url
    | None ->
        let name =
          Printf.sprintf "%s-%s%s" (Ext.stem s.display) (String.sub d 0 10) (Ext.suffix s.display)
        in
        Hashtbl.replace files (Output.asset name) (Output.Copy { src = s.abs; stamp = s.stamp });
        (match Unix.stat s.abs with
        | st ->
            Hashtbl.replace shipped (Output.asset name)
              { Lfm_check.Page.bytes = st.st_size; pixels = pixels s }
        | exception Unix.Unix_error _ -> ());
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
  let file_data_url (s : S.source) =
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
  let inline_copy ~shared (s : S.source) =
    Ext.image s.display && Bundling.inline mode ~shared ~bytes:(size s.abs)
  in
  let inline_variant ~shared (v : Variant.t) =
    Variant.ok v && Bundling.inline mode ~shared ~bytes:v.bytes
  in
  let shared abs = List.length (S.source st abs).pages > 1 in
  let place_other (abs, (kind : Refs.kind)) frag =
    match (P.other plan abs kind, kind) with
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
               (fun (p : S.page) -> if R.icon_of res p = Some src then Head.title p.html else None)
               (R.home_first res))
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
        Hashtbl.replace files (Output.asset file) (Output.Bytes body);
        let url = asset_url file in
        Hashtbl.replace manifests src url;
        url
  in
  (* /favicon.ico at the output's root, where crawlers look: the site's icon. *)
  (match Option.bind (R.site_icon res) (P.icons plan) with
  | Some set when Variant.ok set.Icons.ico ->
      Hashtbl.replace files "favicon.ico" (Output.Link (Output.file set.ico.cache_file))
  | _ -> ());
  (* Resource hints: a hint makes nothing ship. One to a local file that ships at an address of its
     own (something else uses it) is pointed there; any other is removed and reported. *)
  let ships = Hashtbl.create 64 in
  List.iter
    (fun (abs, (kind : Refs.kind)) ->
      match kind with
      | Img | Candidates -> ()
      | _ -> if not (Hashtbl.mem ships abs) then Hashtbl.replace ships abs kind)
    (R.others res);
  let hinted = [ "preload"; "prefetch"; "modulepreload" ] in
  let hints (p : S.page) html =
    let rec go ~dir nodes =
      List.filter_map
        (function
          | H.Origin (o, kids) -> Some (H.origin o (go ~dir:(R.dir_of res p o) kids))
          | H.Element e as n
            when e.name = "link"
                 && List.exists (fun r -> List.mem r hinted) (A.tokens e.attrs "rel") -> (
              match Option.map H.unescape (A.get e.attrs "href") with
              | Some raw when Refs.local raw -> (
                  let path, frag = Refs.split raw in
                  let abs = Fs.absolute (Filename.concat dir (Lfm_base.Href.percent_decode path)) in
                  let url =
                    match Hashtbl.find_opt ships abs with
                    | Some kind -> place_other (abs, kind) frag
                    | None -> None
                  in
                  match url with
                  | Some u when not (String.starts_with ~prefix:"data:" u) ->
                      Some (H.with_attrs n (A.set "href" (H.escape_text u) e.attrs))
                  | _ ->
                      locked (fun () ->
                          S.report st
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
  in
  let rewrite (p : S.page) =
    let og_size = ref None in
    let img ~dir ~origin attrs =
      match A.get attrs "src" with
      | Some u when Refs.local u -> (
          match R.lookup res p ~origin ~dir u with
          | Error () -> attrs
          | Ok (abs, frag) -> (
              (* An inlined image is one variant: srcset is for files. An authored srcset keeps its
                 image a file, except in compact, where everything is inline. *)
              let may_inline = (not (A.mem attrs "srcset")) || mode = Compact in
              let inlined src = A.set "src" src (A.remove [ "srcset"; "sizes" ] attrs) in
              match P.img plan p abs attrs with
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
            match R.lookup res p ~origin ~dir u with
            | Ok (abs, _) -> (
                match P.other plan abs Refs.Candidates with Some (Single _) -> true | _ -> false)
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
        match R.lookup res ?social p ~origin ~dir raw with
        | Error () -> u
        | Ok (abs, frag) -> (
            (if kind = Refs.Social && !og_size = None then
               match P.other plan abs kind with
               | Some (Single v) when Variant.ok v -> og_size := Variant.box v
               | Some (Copied { info = Some (Ok i); _ }) -> og_size := Some (i.width, i.height)
               | _ -> ());
            match place_other (abs, kind) frag with Some url -> H.escape_text url | None -> u)
    in
    let html = Refs.walk ~dir_of:(R.dir_of res p) ~el ~f ~origin:"" p.html in
    let html = hints p html in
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
      match R.icon_of res p with
      | Some src -> (
          match P.icons plan src with
          | Some set when List.for_all Variant.ok (Icons.to_list set) ->
              let own = R.own_icon res p and svg = Ext.svg (S.source st src).display in
              let links =
                Icons.links ~has:(Head.links html) ~authored_svg:(own && svg) ~ico:(as_file set.ico)
                  ~svg:(if (not own) && svg then Some (copy (S.source st src)) else None)
                  ~apple:(as_file set.apple) ~manifest:(manifest_for src set)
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
              match P.other plan abs (R.css_kind abs) with
              | Some (Single v) when Variant.ok v ->
                  if inline_variant ~shared:false v then variant_data_url v else as_file v ^ frag
              | Some (Copied s) when frag = "" && (mode = Compact || inline_copy ~shared:false s) ->
                  file_data_url s
              | Some (Copied s) -> copy s ^ frag
              | _ -> u.url)
        in
        (u.placeholder, url))
      (R.css res)
  in
  {
    pages;
    css;
    files =
      Hashtbl.fold (fun path body acc -> { Output.path; body } :: acc) files [] |> List.sort compare;
    shipped = Hashtbl.fold (fun k v acc -> (k, v) :: acc) shipped [];
    previews =
      Hashtbl.fold
        (fun path src acc ->
          match List.sort compare (Option.value ~default:[] (Hashtbl.find_opt by_source src)) with
          | (_, file) :: _ -> (path, file) :: acc
          | [] -> acc)
        of_variant [];
  }
