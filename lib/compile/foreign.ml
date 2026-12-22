(* lfm check's reading of pages lfm did not build: folders here; fetched pages arrive in the same
   shape. Everything is read within section 7's limits before anything is checked. *)
open Lfm_base

type page = {
  file : string;
  served : string;
  bytes : string;
  charset : string option;
  fetched : Lfm_check.Page.fetched option;
}

type site = {
  pages : page list;
  file : string -> string option;
  shipped : string -> Lfm_check.Page.shipped option;
  made : string -> Lfm_native.Provenance.t;
  styles : Lfm_native.Style.file list;
  paths : string list;
  answer : string -> Lfm_check.Page.answer option;
  sitemap : string option;
}

(* What a read holds: a file, all files together (what memory follows: about 12 times the HTML once
   parsed and styled, beside a fixed engine cost), and the files one page loads beside it. The
   number of pages is no limit of its own. *)
type limits = { per_file : int; total : int; references : int }

let limits = { per_file = 8 lsl 20; total = 32 lsl 20; references = 512 }

let unreadable what =
  Error
    [
      Rule.report Compile_rules.check_read what
        ~fix:"Point lfm check at a built page or a site's output folder, within its limits.";
    ]

let ext f = String.lowercase_ascii (Filename.extension f)
let is_page f = ext f = ".html" || ext f = ".htm"
let style_file = Ext.styling

let image_file f =
  List.mem (ext f) [ ".png"; ".jpg"; ".jpeg"; ".gif"; ".webp"; ".avif"; ".svg"; ".ico" ]

(* Where a file is served: a/index.html at a/, a.html at a.html. *)
let served_path rel =
  if rel = "index.html" then ""
  else if Filename.basename rel = "index.html" then Filename.dirname rel ^ "/"
  else rel

(* The first bytes of a file: enough for an image's header. *)
let head path n =
  try
    In_channel.with_open_bin path (fun ic ->
        In_channel.really_input_string ic (min n (in_channel_length ic)))
  with Sys_error _ | End_of_file -> None

(* The site's base URL from the home page's canonical, when it names an absolute http(s) URL. *)
let origin_of_home bytes =
  match Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes; charset = None }) ] with
  | Ok [ ((), Ok doc) ] -> (
      let d = Lfm_check.Dom.build doc.nodes in
      let rec find i =
        if i >= Lfm_check.Dom.length d then None
        else if
          Lfm_check.Dom.name d i = "link"
          && List.exists (Text.equal_ci "canonical")
               (String.split_on_char ' ' (Option.value ~default:"" (Lfm_check.Dom.attr d i "rel")))
        then Lfm_check.Dom.attr d i "href"
        else find (i + 1)
      in
      match Option.map (fun h -> Href.parse (String.trim h)) (find 0) with
      | Some (Ok u) when u.scheme = "https" || u.scheme = "http" ->
          Some (Href.href (Href.without_fragment u))
      | _ -> None)
  | _ -> None

let with_slash u = if String.ends_with ~suffix:"/" u then u else u ^ "/"

let folder ?origin dir =
  if not (Sys.file_exists dir && Sys.is_directory dir) then
    unreadable (dir ^ " is not a folder lfm check can read.")
  else
    let hidden rel =
      List.exists (fun seg -> String.length seg > 0 && seg.[0] = '.') (String.split_on_char '/' rel)
    in
    let all = List.filter (fun r -> not (hidden r)) (Fs.files_under dir) in
    let html = List.filter is_page all in
    if html = [] then unreadable (dir ^ " holds no .html page.")
    else
      let size rel =
        try (Unix.stat (Filename.concat dir rel)).st_size with Unix.Unix_error _ -> 0
      in
      match List.find_opt (fun r -> size r > limits.per_file) html with
      | Some big ->
          unreadable (Printf.sprintf "%s is larger than the 8 MiB lfm check reads per file." big)
      | None ->
          let total = List.fold_left (fun n r -> n + size r) 0 html in
          if total > limits.total then
            unreadable
              (Printf.sprintf "The pages of %s add up to more than the 32 MiB lfm check reads." dir)
          else
            let read rel = Fs.read (Filename.concat dir rel) in
            let base =
              match origin with
              | Some o -> with_slash o
              | None -> (
                  (* The home page's canonical names where the folder is served; a canonical
                     elsewhere names nothing about the folder. *)
                  match
                    Option.bind
                      (if List.mem "index.html" html then read "index.html" else None)
                      origin_of_home
                  with
                  | Some c -> with_slash c
                  | None -> "https://lfm.invalid/")
            in
            let base_h = Result.to_option (Href.parse base) in
            let pages =
              List.filter_map
                (fun rel ->
                  Option.map
                    (fun bytes ->
                      {
                        file = rel;
                        served = base ^ served_path rel;
                        bytes;
                        charset = None;
                        fetched = None;
                      })
                    (read rel))
                html
            in
            (* A URL's file in the folder: only below the base, never outside the folder. *)
            let path_of url =
              match (base_h, Href.parse url) with
              | Some b, Ok u
                when u.scheme = b.scheme
                     && Href.host_string u = Href.host_string b
                     && u.port = b.port
                     && String.starts_with ~prefix:b.path u.path ->
                  let rel =
                    String.sub u.path (String.length b.path)
                      (String.length u.path - String.length b.path)
                  in
                  let rel = Lfm_base.Href.percent_decode rel in
                  let rel =
                    if rel = "" || String.ends_with ~suffix:"/" rel then rel ^ "index.html" else rel
                  in
                  let full = Filename.concat dir rel in
                  if List.mem ".." (String.split_on_char '/' rel) || not (Fs.is_under ~dir full)
                  then None
                  else Some full
              | _ -> None
            in
            let file url =
              Option.bind (path_of url) (fun p ->
                  if Sys.file_exists p && not (Sys.is_directory p) then Fs.read p else None)
            in
            let styles =
              List.filter_map
                (fun rel ->
                  (* Images too: pages lay them out at their natural size and paint them (the
                     engine decodes each once, shrunk). *)
                  if
                    (style_file rel || image_file rel || Ext.scripted rel)
                    && size rel <= limits.per_file
                  then
                    Option.map (fun data -> { Lfm_native.Style.url = base ^ rel; data }) (read rel)
                  else None)
                all
            in
            (* Sizes, pixels and provenance of every image, read once before pages are checked in
               parallel. *)
            let shipped_tbl = Hashtbl.create 64 and made_tbl = Hashtbl.create 16 in
            List.iter
              (fun rel ->
                if not (is_page rel) then (
                  let pixels =
                    if image_file rel then
                      Option.bind
                        (head (Filename.concat dir rel) 65536)
                        (fun b ->
                          match Lfm_check.Image_head.read b with
                          | Some { format; size } when format <> Svg -> size
                          | _ -> None)
                    else None
                  in
                  Hashtbl.replace shipped_tbl (base ^ rel)
                    { Lfm_check.Page.bytes = size rel; pixels };
                  if image_file rel then
                    match Lfm_native.Provenance.of_file (Filename.concat dir rel) with
                    | Unknown -> ()
                    | p -> Hashtbl.replace made_tbl (base ^ rel) p))
              all;
            Ok
              {
                pages;
                file;
                shipped =
                  (fun url ->
                    match Href.parse url with
                    | Ok u -> Hashtbl.find_opt shipped_tbl (Href.href (Href.without_fragment u))
                    | Error _ -> None);
                made =
                  (fun url ->
                    if String.starts_with ~prefix:"data:" url then
                      Lfm_native.Provenance.of_data_url url
                    else
                      Option.value ~default:Lfm_native.Provenance.Unknown
                        (Hashtbl.find_opt made_tbl url));
                styles;
                paths = List.map (fun rel -> base ^ rel) all;
                answer = (fun _ -> None);
                sitemap =
                  (if List.mem "sitemap.xml" all && size "sitemap.xml" <= 50 lsl 20 then
                     read "sitemap.xml"
                   else None);
              }

(* ── What a page loads, and what its stylesheets load ── *)

let attr d i k = Option.value ~default:"" (Lfm_check.Dom.attr d i k)

(* What a page makes the browser load that the checks read, as written: stylesheets, scripts,
   images, share images, preloads. *)
let written bytes =
  match Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes; charset = None }) ] with
  | Ok [ ((), Ok doc) ] ->
      let d = Lfm_check.Dom.build doc.nodes in
      let out = ref [] in
      let add u = if String.trim u <> "" then out := String.trim u :: !out in
      let srcset s =
        List.iter
          (fun part ->
            match List.filter (( <> ) "") (String.split_on_char ' ' (String.trim part)) with
            | u :: _ -> add u
            | [] -> ())
          (String.split_on_char ',' s)
      in
      for i = 0 to Lfm_check.Dom.length d - 1 do
        if not (Lfm_check.Dom.foreign d i) then
          match Lfm_check.Dom.name d i with
          | "link" ->
              let rel = String.lowercase_ascii (attr d i "rel") in
              if
                List.exists
                  (fun r -> Text.contains rel r)
                  [ "stylesheet"; "preload"; "icon"; "modulepreload" ]
              then add (attr d i "href")
          | "script" -> add (attr d i "src")
          | "img" | "source" ->
              add (attr d i "src");
              srcset (attr d i "srcset")
          | "video" -> add (attr d i "poster")
          | "meta" ->
              let k = String.lowercase_ascii (attr d i "property" ^ attr d i "name") in
              if List.mem k [ "og:image"; "twitter:image"; "snapchat:sticker" ] then
                add (attr d i "content")
          | _ -> ()
      done;
      List.rev !out
  | _ -> []

let references bytes base =
  List.filter_map
    (fun u ->
      match Href.parse ~base u with
      | Ok h when h.scheme = "https" || h.scheme = "http" ->
          Some (Href.href (Href.without_fragment h))
      | _ -> None)
    (written bytes)

(* The page's own CSS: every <style> block and style attribute, as one text. *)
let inline_css bytes =
  match Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes; charset = None }) ] with
  | Ok [ ((), Ok doc) ] ->
      let d = Lfm_check.Dom.build doc.nodes in
      let b = Buffer.create 1024 in
      for i = 0 to Lfm_check.Dom.length d - 1 do
        if Lfm_check.Dom.name d i = "style" then Buffer.add_string b (Lfm_check.Dom.raw d i);
        match Lfm_check.Dom.attr d i "style" with
        | Some st -> Buffer.add_string b ("\n*{" ^ st ^ "}")
        | None -> ()
      done;
      Buffer.contents b
  | _ -> ""

(* What a stylesheet loads: imports and fonts (url() and @import), absolute. *)
let css_references css base =
  let out = ref [] in
  let rec from k =
    match Text.find ~from:k css "url(" with
    | None -> ()
    | Some j -> (
        match String.index_from_opt css j ')' with
        | None -> ()
        | Some e ->
            let u = String.trim (String.sub css (j + 4) (e - j - 4)) in
            let n = String.length u in
            let u = if n >= 2 && (u.[0] = '"' || u.[0] = '\'') then String.sub u 1 (n - 2) else u in
            (match Href.parse ~base u with
            | Ok h when h.scheme = "https" || h.scheme = "http" ->
                out := Href.href (Href.without_fragment h) :: !out
            | _ -> ());
            from (e + 1))
  in
  from 0;
  let rec imports k =
    match Text.find ~from:k css "@import" with
    | None -> ()
    | Some j -> (
        match (String.index_from_opt css j '"', String.index_from_opt css j '\'') with
        | Some q, _ | None, Some q -> (
            match String.index_from_opt css (q + 1) css.[q] with
            | Some e ->
                (match Href.parse ~base (String.sub css (q + 1) (e - q - 1)) with
                | Ok h -> out := Href.href h :: !out
                | Error _ -> ());
                imports (e + 1)
            | None -> ())
        | None, None -> ())
  in
  imports 0;
  List.rev !out

(* ── One page file: what it loads, nothing else ── *)

(* The folder a page's root-relative links ("/assets/site.css") resolve in: its own, or the nearest
   above it where most of them exist, so a page deep in an output folder finds its site's files.
   At most eight levels up. *)
let root_of path written =
  let rooted =
    List.filter_map
      (fun u ->
        if String.length u > 1 && u.[0] = '/' && u.[1] <> '/' then
          let p =
            match String.index_from_opt u 0 '?' with Some k -> String.sub u 0 k | None -> u
          in
          let p = match String.index_opt p '#' with Some k -> String.sub p 0 k | None -> p in
          Some (Href.percent_decode p)
        else None)
      written
  in
  let rec candidates dir n =
    let up = Filename.dirname dir in
    if n = 0 || up = dir then [ dir ] else dir :: candidates up (n - 1)
  in
  let found root = List.length (List.filter (fun p -> Sys.file_exists (root ^ p)) rooted) in
  let dir = Filename.dirname path in
  if rooted = [] then
    (* Nothing to resolve: the folder with what only a site's root holds, else the page's own. *)
    let root d =
      List.exists (fun f -> Sys.file_exists (Filename.concat d f)) [ "robots.txt"; "sitemap.xml" ]
    in
    Option.value ~default:dir (List.find_opt root (candidates dir 7))
  else
    fst
      (List.fold_left
         (fun (best, n) r ->
           let m = found r in
           if m > n then (r, m) else (best, n))
         (dir, found dir)
         (candidates (Filename.dirname dir) 7))

let size p = try (Unix.stat p).st_size with Unix.Unix_error _ -> -1

let page_bytes ?origin ?(name = "") ~path bytes =
  let path = Fs.absolute path in
  let root = root_of path (written bytes) in
  let base = match origin with Some o -> with_slash o | None -> "https://lfm.invalid/" in
  let base_h = Result.to_option (Href.parse base) in
  let rel = Fs.relative ~base:root path in
  (* As a check of the whole folder names it. *)
  let name = if name = "" then rel else name in
  (* Each segment percent-encoded: a file name with a space or a "#" is still one URL. *)
  let served =
    base
    ^ String.concat "/"
        (List.map Href.percent_encode_segment (String.split_on_char '/' (served_path rel)))
  in
  (* A URL's file under the root: only below the base, never outside the root. *)
  let path_of url =
    match (base_h, Href.parse url) with
    | Some b, Ok u
      when u.scheme = b.scheme
           && Href.host_string u = Href.host_string b
           && u.port = b.port
           && String.starts_with ~prefix:b.path u.path ->
        let rel =
          Href.percent_decode
            (String.sub u.path (String.length b.path) (String.length u.path - String.length b.path))
        in
        let rel =
          if rel = "" || String.ends_with ~suffix:"/" rel then rel ^ "index.html" else rel
        in
        let full = Filename.concat root rel in
        if List.mem ".." (String.split_on_char '/' rel) || not (Fs.is_under ~dir:root full) then
          None
        else Some full
    | _ -> None
  in
  let read_url url =
    Option.bind (path_of url) (fun p ->
        let n = size p in
        if n < 0 || n > limits.per_file || Sys.is_directory p then None else Fs.read p)
  in
  (* What the page loads: its links, scripts and images, and what its own <style> blocks and
     style attributes load (fonts and backgrounds of an inlined critical stylesheet). *)
  let first =
    match Href.parse served with
    | Ok h -> List.sort_uniq compare (references bytes h @ css_references (inline_css bytes) h)
    | Error _ -> []
  in
  let second =
    List.concat_map
      (fun u ->
        if Ext.styling u then
          match (read_url u, Href.parse u) with Some css, Ok b -> css_references css b | _ -> []
        else [])
      first
    |> List.filter (fun u -> not (List.mem u first))
    |> List.sort_uniq compare
  in
  let loaded = List.filteri (fun k _ -> k < limits.references) (first @ second) in
  let total = ref (String.length bytes) in
  let styles =
    List.filter_map
      (fun u ->
        let p = match String.index_opt u '?' with Some k -> String.sub u 0 k | None -> u in
        if style_file p || image_file p || Ext.scripted p then
          match read_url u with
          | Some data when !total + String.length data <= limits.total ->
              total := !total + String.length data;
              Some { Lfm_native.Style.url = u; data }
          | _ -> None
        else None)
      loaded
  in
  Ok
    {
      pages = [ { file = name; served; bytes; charset = None; fetched = None } ];
      file = read_url;
      shipped =
        (fun url ->
          Option.bind (path_of url) (fun p ->
              let n = size p in
              if n < 0 then None
              else
                Some
                  {
                    Lfm_check.Page.bytes = n;
                    pixels =
                      (if image_file p then
                         Option.bind (head p 65536) (fun b ->
                             match Lfm_check.Image_head.read b with
                             | Some { format; size } when format <> Svg -> size
                             | _ -> None)
                       else None);
                  }));
      made =
        (fun url ->
          if String.starts_with ~prefix:"data:" url then Lfm_native.Provenance.of_data_url url
          else
            match path_of url with
            | Some p when image_file p -> Lfm_native.Provenance.of_file p
            | _ -> Lfm_native.Provenance.Unknown);
      styles;
      (* Which other files exist is known only by asking: a script's request is unverified. *)
      paths = [];
      answer = (fun _ -> None);
      sitemap = None;
    }

let page_file ?origin path =
  let path = Fs.absolute path in
  if size path < 0 then unreadable (path ^ " cannot be read.")
  else if size path > limits.per_file then
    unreadable (path ^ " is larger than the 8 MiB lfm reads per file.")
  else
    match Fs.read path with
    | None -> unreadable (path ^ " cannot be read.")
    | Some bytes -> page_bytes ?origin ~path bytes

type config = Settings.t

(* Each image the pages load at its [src], painted from the smallest candidate of its [srcset]
   (as a compile paints from a source's smallest variant): "LFMIMAGE", the [src]'s natural width and
   height, then the candidate's bytes. The engine decodes that once, shrunk; an image without a
   smaller candidate is handed over as it ships. *)
let previews ~shipped (files : Lfm_native.Style.file list) docs =
  let module H = Lfm_html.Html in
  let data = Hashtbl.create 64 in
  List.iter (fun (f : Lfm_native.Style.file) -> Hashtbl.replace data f.url f.data) files;
  let smallest = Hashtbl.create 32 in
  let rec walk base nodes =
    List.iter
      (function
        | H.Element { name = "img"; attrs; _ } -> (
            let abs u = Result.to_option (Href.parse ~base u) |> Option.map Href.href in
            match (Option.bind (H.Attr.get attrs "src") abs, H.Attr.get attrs "srcset") with
            | Some src, Some set -> (
                let candidates =
                  String.split_on_char ',' set
                  |> List.filter_map (fun c ->
                      match String.split_on_char ' ' (String.trim c) |> List.filter (( <> ) "") with
                      | u :: rest ->
                          let w =
                            match rest with
                            | [ d ] when String.ends_with ~suffix:"w" d ->
                                int_of_string_opt (String.sub d 0 (String.length d - 1))
                            | _ -> None
                          in
                          Option.map (fun u -> (Option.value ~default:max_int w, u)) (abs u)
                      | [] -> None)
                  |> List.filter (fun (_, u) -> Hashtbl.mem data u)
                  |> List.sort compare
                in
                match candidates with
                | (_, u) :: _ when u <> src -> Hashtbl.replace smallest src u
                | _ -> ())
            | _ -> ())
        | H.Element e -> walk base e.children
        | H.Origin (_, l) -> walk base l
        | _ -> ())
      nodes
  in
  List.iter
    (fun ((p : page), (d : Lfm_native.Html5.doc)) ->
      match Href.parse p.served with Ok base -> walk base d.nodes | Error _ -> ())
    docs;
  List.map
    (fun (f : Lfm_native.Style.file) ->
      match
        ( Hashtbl.find_opt smallest f.url,
          Option.bind (shipped f.url) (fun (s : Lfm_check.Page.shipped) -> s.pixels) )
      with
      | Some u, Some (width, height) -> (
          match Hashtbl.find_opt data u with
          | Some bytes -> { f with data = Served.preview ~width ~height bytes }
          | None -> f)
      | _ -> f)
    files

let read ?(par = Lfm_par.sequential) ?(config = fun _ -> None) ?intensity ?select ?(props = []) site
    =
  match
    Lfm_native.Html5.parse ~par
      (List.map
         (fun p -> (p, { Lfm_native.Html5.bytes = p.bytes; charset = p.charset }))
         site.pages)
  with
  | Error e ->
      ( [
          Rule.report Compile_rules.engine e ~fix:"Report this to lfm with the page that caused it.";
        ],
        [],
        [] )
  | Ok parsed ->
      let syntax =
        List.concat_map
          (fun ((p : page), r) ->
            match r with
            | Ok (d : Lfm_native.Html5.doc) when d.error_count > 0 ->
                let line, what = List.hd d.errors in
                [
                  Rule.at Compile_rules.html_syntax p.file ~line
                    (Printf.sprintf
                       "The browser repairs %d parse error%s in this page; the first: %s."
                       d.error_count
                       (if d.error_count = 1 then "" else "s")
                       what)
                    ~fix:"Fix the markup at that line; browsers repair it in different ways.";
                ]
            | Ok _ -> []
            | Error e ->
                [
                  Rule.at Compile_rules.check_read p.file
                    ("The page cannot be parsed: " ^ e)
                    ~fix:"Check that it is an HTML page.";
                ])
          parsed
      in
      let docs =
        List.filter_map
          (fun ((p : page), r) -> match r with Ok d -> Some (p, d) | Error _ -> None)
          parsed
      in
      let styles, engine =
        match
          Lfm_native.Style.compute ~par ?select ~expand:(props <> [])
            ~interact:(fun file ->
              let level =
                match intensity with
                | Some l -> Some l
                | None -> Option.map (fun (c : Settings.t) -> c.intensity) (config file)
              in
              match level with Some l -> Intensity.compare l Balanced >= 0 | None -> false)
            ~files:(previews ~shipped:site.shipped site.styles docs)
            ~paths:site.paths
            ~sizes:
              (List.filter_map
                 (fun u ->
                   Option.map (fun (f : Lfm_check.Page.shipped) -> (u, f.bytes)) (site.shipped u))
                 site.paths)
            ~props:(Lfm_check.Styles.names @ props)
            (List.map
               (fun ((p : page), _) ->
                 (p.file, { Lfm_native.Style.html = p.bytes; base = p.served; sheets = [] }))
               docs)
        with
        | Ok l ->
            ( List.filter_map (fun (k, r) -> match r with Ok d -> Some (k, d) | Error _ -> None) l,
              List.filter_map
                (fun (file, r) ->
                  match r with
                  | Ok _ -> None
                  | Error e ->
                      Some
                        (Rule.at Compile_rules.engine file ("The style engine failed: " ^ e)
                           ~fix:
                             "Report this to lfm with the page; the rules that read styles did not \
                              run."))
                l )
        | Error e ->
            ( [],
              [
                Rule.report Compile_rules.engine ("The style engine failed: " ^ e)
                  ~fix:"Report this to lfm; the rules that read styles did not run.";
              ] )
      in
      let pages =
        List.map
          (fun ((p : page), (d : Lfm_native.Html5.doc)) ->
            let own = config p.file in
            let c = Option.value ~default:Settings.none own in
            Lfm_check.Page.v ~served:p.served ~level:c.level ~budget:c.budget ~offers:c.offers
              ?intensity:
                (match intensity with
                | Some l -> Some l
                | None -> Option.map (fun (c : Settings.t) -> c.intensity) own)
              ~copy:c.copy ?styles:(List.assoc_opt p.file styles) ?fetched:p.fetched
              ~answer:site.answer ~asset:site.file ~shipped:site.shipped ~made:site.made
              ~file:p.file ~bytes:p.bytes d.nodes)
          docs
      in
      let metrics = List.concat_map (fun (file, d) -> Compile_rules.metrics_failed file d) styles in
      (syntax @ engine @ metrics, pages, styles)

let check_scored ?(par = Lfm_par.sequential) ?config ?intensity site =
  let found, pages, _ = read ~par ?config ?intensity site in
  let checked, scores = Lfm_check.Catalogue.run_site_scored ~par ?sitemap:site.sitemap pages in
  (found @ checked, scores)

let check ?par ?config ?intensity site = fst (check_scored ?par ?config ?intensity site)

(* ── Tests ── *)

let%test "a built folder: pages served where their files are, the origin from the home page" =
  Lfm_testkit.with_temp_dir "lfm-foreign" @@ fun dir ->
  let write rel s =
    Fs.mkdir_p (Filename.dirname (Filename.concat dir rel));
    Fs.write_atomic (Filename.concat dir rel) s
  in
  write "index.html"
    {|<!doctype html><html lang="en"><head><link rel="canonical" href="https://x.dev/docs/"><title>Home</title></head><body><p>x</body></html>|};
  write "a/index.html"
    {|<!doctype html><html lang="en"><head><title>Home</title></head><body><p>y</p></i></body></html>|};
  write "s.css" "p{color:red}";
  write ".git/x.html" "<p>";
  match folder dir with
  | Ok s ->
      let findings = check s in
      List.map (fun (p : page) -> p.served) s.pages
      = [ "https://x.dev/docs/a/"; "https://x.dev/docs/" ]
      && s.file "https://x.dev/docs/s.css" = Some "p{color:red}"
      && s.file "https://x.dev/docs/../../etc/passwd" = None
      && List.exists
           (fun (d : Diagnostic.t) ->
             Rule_id.to_string d.rule = "html.syntax" && d.location <> None)
           findings
      && List.exists
           (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "seo.duplicates")
           findings
  | Error _ -> false

let%test "one page of a site is named as a check of the whole folder names it" =
  Lfm_testkit.with_temp_dir "lfm-named" @@ fun root ->
  let w rel s = Fs.write_atomic (Filename.concat root rel) s in
  let name rel =
    match page_file (Filename.concat root rel) with
    | Ok s -> List.map (fun (p : page) -> p.file) s.pages
    | Error _ -> []
  in
  w "out/a/index.html" "<title>a</title><link rel=stylesheet href=/css/s.css>";
  w "out/b/c/index.html" "<title>c</title>";
  let alone = name "out/b/c/index.html" in
  w "out/css/s.css" "a{}";
  w "out/sitemap.xml" "<urlset/>";
  alone = [ "index.html" ]
  && name "out/a/index.html" = [ "a/index.html" ]
  && name "out/b/c/index.html" = [ "b/c/index.html" ]
