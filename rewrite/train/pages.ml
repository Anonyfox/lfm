(* design.machine's page corpus (rewrite/defaults.md 5, corpora). Never shipped.

     dune exec rewrite/train/pages.exe -- fetch [--per-lang N] [--cap MB]   # human: 2019 Wayback home pages
     dune exec rewrite/train/pages.exe -- generate [--prompts] [--limit N]  # generated: OpenAI pages
     dune exec rewrite/train/pages.exe -- collect                           # Codex trials, horizon
     dune exec rewrite/train/pages.exe -- paint [--sample N]                # paints pages, counts blank ones
     dune exec rewrite/train/pages.exe -- stats

   Pages land in ~/.cache/lfm-corpus/pages in the layout Page_corpus reads. Human pages are the home
   pages of the domains in copy.machine's C4 sample (~/.cache/lfm-corpus/human/c4-*.jsonl), each
   from a 2019 capture with status 200 (Wayback CDX API), fetched raw through the [id_] URL form with
   their stylesheets, imports, images and fonts; scripts are not fetched. The repository keeps
   rewrite/train/manifest-pages.jsonl (domain, capture, language, SHA-256 and size of page.html) and
   rewrite/train/page-prompts.jsonl. Generated pages are written through chatoyant with
   OPENAI_API_KEY, under a hard spending budget kept in generated/spend.jsonl. *)
open Lfm_base
module Html = Lfm_html.Html
module C = Lfm_train.Page_corpus

let here = "rewrite/train"
let root = C.root ()
let langs = [ "en"; "de"; "fr"; "es"; "it"; "pt"; "nl"; "pl" ]
let say fmt = Printf.printf (fmt ^^ "\n%!")

(* The clock fibers pause on; a fetch blocks a system thread of its own, never the fibers. *)
type io = { clock : float Eio.Time.clock_ty Eio.Resource.t }

let io_of env = { clock = Eio.Stdenv.clock env }

let http ?per_file ?timeout urls =
  Eio_unix.run_in_systhread (fun () -> Lfm_compile.Fetch.get ?per_file ?timeout urls)

let write_json path j = Fs.write_atomic path (Json.to_string j ^ "\n")

let append path line =
  Fs.mkdir_p (Filename.dirname path);
  Out_channel.with_open_gen [ Open_append; Open_creat; Open_binary ] 0o644 path (fun oc ->
      Out_channel.output_string oc (line ^ "\n"))

let lines path =
  match Fs.read path with
  | None -> []
  | Some s -> List.filter (fun l -> String.trim l <> "") (String.split_on_char '\n' s)

let json_lines path =
  List.filter_map
    (fun l -> match Json.of_string l with Ok (`Assoc a) -> Some a | _ -> None)
    (lines path)

let str = C.str
let lower = String.lowercase_ascii

(* ── Reading pages: what they load ── *)

let parse_html bytes =
  match Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes; charset = None }) ] with
  | Ok [ ((), Ok doc) ] -> Some doc
  | _ -> None

(* Each element (name, attributes) and each raw text with the element that holds it. *)
let rec walk ~el ~raw parent = function
  | Html.Element { name; attrs; children; _ } ->
      el (lower name) attrs;
      List.iter (walk ~el ~raw (lower name)) children
  | Html.Raw s | Html.Text s -> raw parent s
  | Html.Origin (_, ns) | Html.Verbatim (_, ns) -> List.iter (walk ~el ~raw parent) ns
  | Html.Comment _ | Html.Doctype _ -> ()

(* url(…) and @import "…" in a stylesheet, as written. *)
let css_refs css =
  let n = String.length css and out = ref [] in
  let unquote s =
    let s = String.trim s in
    let l = String.length s in
    if l >= 2 && (s.[0] = '"' || s.[0] = '\'') && s.[l - 1] = s.[0] then String.sub s 1 (l - 2)
    else s
  in
  let rec scan i =
    if i < n - 4 then
      if Text.at_ci css i "url(" then
        match String.index_from_opt css (i + 4) ')' with
        | Some j ->
            out := (`Url, unquote (String.sub css (i + 4) (j - i - 4))) :: !out;
            scan (j + 1)
        | None -> ()
      else if Text.at_ci css i "@import" then (
        let j = ref (i + 7) in
        while !j < n && Text.is_space css.[!j] do
          incr j
        done;
        if !j < n && (css.[!j] = '"' || css.[!j] = '\'') then
          match String.index_from_opt css (!j + 1) css.[!j] with
          | Some e ->
              out := (`Import, String.sub css (!j + 1) (e - !j - 1)) :: !out;
              scan (e + 1)
          | None -> ()
        else if Text.at_ci css !j "url(" then
          match String.index_from_opt css (!j + 4) ')' with
          | Some e ->
              out := (`Import, unquote (String.sub css (!j + 4) (e - !j - 4))) :: !out;
              scan (e + 1)
          | None -> ()
        else scan !j)
      else scan (i + 1)
  in
  scan 0;
  List.rev !out

(* The one candidate of a srcset a 1440 px screen at 1x would take, roughly: the widest up to
   1600w, else the narrowest; for density descriptors, 1x or the first. *)
let srcset_pick v =
  let cands =
    String.split_on_char ',' v
    |> List.filter_map (fun c ->
        match Text.words (String.trim c) with
        | [] -> None
        | [ u ] -> Some (u, 1.0, `X)
        | u :: d :: _ ->
            let l = String.length d in
            let num = float_of_string_opt (String.sub d 0 (max 0 (l - 1))) in
            if l > 1 && d.[l - 1] = 'w' then Some (u, Option.value num ~default:0., `W)
            else Some (u, Option.value num ~default:1., `X))
  in
  match List.filter (fun (_, _, k) -> k = `W) cands with
  | [] -> (
      match List.find_opt (fun (_, x, _) -> x = 1.0) cands with
      | Some (u, _, _) -> [ u ]
      | None -> ( match cands with (u, _, _) :: _ -> [ u ] | [] -> []))
  | ws -> (
      let sorted = List.sort (fun (_, a, _) (_, b, _) -> compare a b) ws in
      match List.rev (List.filter (fun (_, w, _) -> w <= 1600.) sorted) with
      | (u, _, _) :: _ -> [ u ]
      | [] -> ( match sorted with (u, _, _) :: _ -> [ u ] | [] -> []))

type want = Sheet | Asset

(* What a page loads, resolved: stylesheets (with their media) and images, fonts, posters; never
   scripts. The base is the page's URL or its <base href>. *)
let page_refs ~base nodes =
  let base = ref (Href.parse base |> Result.to_option) in
  let out = ref [] in
  let add want u =
    let u = String.trim u in
    if u <> "" && not (String.starts_with ~prefix:"data:" u || String.starts_with ~prefix:"#" u)
    then
      match Href.parse ?base:!base u with
      | Ok r when r.scheme = "http" || r.scheme = "https" ->
          out := (want, Href.href (Href.without_fragment r)) :: !out
      | _ -> ()
  in
  let css_text s =
    List.iter (fun (k, u) -> add (if k = `Import then Sheet else Asset) u) (css_refs s)
  in
  let el name attrs =
    let get = Html.Attr.get attrs in
    let opt k f = Option.iter f (get k) in
    (match name with
    | "base" ->
        opt "href" (fun h ->
            match Href.parse ?base:!base h with Ok b -> base := Some b | Error _ -> ())
    | "link" -> (
        let rel = Html.Attr.tokens attrs "rel" in
        if List.mem "stylesheet" rel then opt "href" (add Sheet)
        else if List.mem "preload" rel then
          match get "as" with
          | Some ("font" | "image") -> opt "href" (add Asset)
          | Some "style" -> opt "href" (add Sheet)
          | _ -> ())
    | "img" | "source" ->
        opt "src" (add Asset);
        opt "srcset" (fun v -> List.iter (add Asset) (srcset_pick v))
    | "video" -> opt "poster" (add Asset)
    | "input" -> if get "type" = Some "image" then opt "src" (add Asset)
    | "image" -> (
        match get "href" with Some h -> add Asset h | None -> opt "xlink:href" (add Asset))
    | _ -> ());
    opt "style" css_text;
    opt "background" (add Asset)
  in
  let raw parent s = if parent = "style" then css_text s in
  List.iter (walk ~el ~raw "") nodes;
  let seen = Hashtbl.create 64 in
  ( Option.map Href.href !base,
    List.filter
      (fun r ->
        let fresh = not (Hashtbl.mem seen r) in
        Hashtbl.replace seen r ();
        fresh)
      (List.rev !out) )

let html_lang nodes =
  let lang = ref "" in
  List.iter
    (walk
       ~el:(fun name attrs ->
         if name = "html" && !lang = "" then
           lang := lower (Option.value ~default:"" (Html.Attr.get attrs "lang")))
       ~raw:(fun _ _ -> ())
       "")
    nodes;
  match String.split_on_char '-' !lang with l :: _ when List.mem l langs -> l | _ -> !lang

(* The visible words of a page: its text outside script, style and template. *)
let visible_text nodes =
  let b = Buffer.create 4096 in
  let rec go = function
    | Html.Element { name; children; _ } -> (
        match lower name with
        | "script" | "style" | "template" | "noscript" | "head" -> ()
        | _ -> List.iter go children)
    | Html.Text s ->
        Buffer.add_string b (Html.unescape s);
        Buffer.add_char b ' '
    | Html.Origin (_, ns) -> List.iter go ns
    | _ -> ()
  in
  List.iter go nodes;
  Text.squash (Buffer.contents b)

(* A file's name in a page folder: a hash of its URL and the URL's extension. *)
let local_name url =
  let path = match Href.parse url with Ok u -> u.path | Error _ -> url in
  let ext = lower (Filename.extension path) in
  let ok =
    String.length ext > 1
    && String.length ext <= 6
    && String.for_all (function 'a' .. 'z' | '0' .. '9' | '.' -> true | _ -> false) ext
  in
  "files/" ^ String.sub (C.sha256 url) 0 20 ^ if ok then ext else ""

(* ── Painting: the check that a page shows something ── *)

let load_files p =
  let base, fs = C.files p in
  ( base,
    List.filter_map
      (fun (url, path) -> Option.map (fun data -> { Lfm_native.Style.url; data }) (Fs.read path))
      fs )

(* The page as UTF-8, which the painter reads: decoded as a browser decodes it when it is not. *)
let utf8_html bytes =
  if String.is_valid_utf_8 bytes then bytes
  else match parse_html bytes with Some d -> Html.to_string d.nodes | None -> bytes

type shown = { bpp : float; width : int; height : int; jpeg : string }

(* Painted whole at a quarter scale, 1440 px wide, scripts run unless [scripts] is false. A
   nearly blank page paints into a JPEG of very few bytes a pixel: [bpp] is that measure. *)
let paint ~scripts jobs =
  match
    Lfm_native.Paint.frames
      ~options:
        {
          Lfm_native.Paint.default with
          frames = false;
          full = true;
          scale = 0.25;
          scripts;
          format = `Jpeg;
          limit = 0;
        }
      ~files:(List.concat_map (fun (_, _, _, fs) -> fs) jobs)
      (List.map
         (fun (k, html, base, _) ->
           (k, { Lfm_native.Paint.html = utf8_html html; base; width = 1440; height = 900 }))
         jobs)
  with
  | Error e -> List.map (fun (k, _, _, _) -> (k, Error e)) jobs
  | Ok rs ->
      List.map
        (fun (k, r) ->
          ( k,
            Result.bind r (fun (f : Lfm_native.Paint.frames) ->
                match f.full with
                | Some full ->
                    Ok
                      {
                        bpp =
                          float (String.length full.image)
                          /. float (max 1 (full.width * full.height));
                        width = full.width;
                        height = full.height;
                        jpeg = full.image;
                      }
                | None -> Error "no full page") ))
        rs

(* Measured on the corpus: a white page with a line or two of text stays under 0.06 bytes a
   pixel at this scale; any page with a layout, images or blocks of text is well above. *)
let blank_bpp = 0.06
let blank s = s.bpp < blank_bpp || s.height < 40

(* ── Fetching with retries ── *)

let pause io s = Eio.Time.sleep io.clock s

(* Every worker waits while the archive asks to slow down: a 429 or 503 pauses all for 30 s, a
   refused or failed connection (how it throttles a busy client) for 60 s; neither ever marks a
   domain as skipped. *)
let paused_until = ref 0.
let unreachable = "the archive is unreachable"

let get io ?(per_file = 3 * 1024 * 1024) ?(timeout = 12.) url =
  let now () = Eio.Time.now io.clock in
  let rec attempt k =
    if now () < !paused_until then pause io (!paused_until -. now ());
    match http ~per_file ~timeout [ url ] with
    | [ ({ status = 200; body = Ok _; _ } as r) ] -> Ok r
    | [ { status = (429 | 503) as status; _ } ] ->
        paused_until := Float.max !paused_until (now () +. 30.);
        if k < 2 then attempt (k + 1) else Error (Printf.sprintf "HTTP %d" status)
    | [ { status = 0; _ } ] when k < 5 ->
        paused_until := Float.max !paused_until (now () +. 60.);
        attempt (k + 1)
    | [ { status = 0; _ } ] -> Error unreachable
    | [ { status; _ } ] when k < 2 && status >= 500 ->
        pause io (2. *. float (k + 1));
        attempt (k + 1)
    | [ { status; body = Error e; _ } ] -> Error (Printf.sprintf "HTTP %d (%s)" status e)
    | [ { status; _ } ] -> Error (Printf.sprintf "HTTP %d" status)
    | _ -> Error "no answer"
  in
  attempt 0

let body (r : Lfm_native.Http.response) = Result.value r.body ~default:""

(* ── Human pages: 2019 Wayback snapshots ── *)

let human_dir = Filename.concat root "human"
let skipped_file = Filename.concat human_dir "skipped.jsonl"
let wayback ts url = Printf.sprintf "https://web.archive.org/web/%sid_/%s" ts url

let bare_host h =
  let h = lower h in
  if String.starts_with ~prefix:"www." h then String.sub h 4 (String.length h - 4) else h

(* Each language's domains, in a fixed shuffled order: the hosts of the C4 sample's pages. *)
let candidates () =
  let seen = Hashtbl.create 4096 in
  List.map
    (fun lang ->
      let path =
        Filename.concat
          (Filename.concat (Option.value ~default:"." (Sys.getenv_opt "HOME")) ".cache/lfm-corpus")
          (Printf.sprintf "human/c4-%s.jsonl" lang)
      in
      let hosts =
        List.filter_map
          (fun l ->
            let r = str l "ref" in
            match (String.rindex_opt r '(', String.rindex_opt r ')') with
            | Some a, Some b when b > a -> (
                match Href.parse (String.sub r (a + 1) (b - a - 1)) with
                | Ok u when Href.host_string u <> "" ->
                    let h = lower (Href.host_string u) in
                    if Hashtbl.mem seen (bare_host h) then None
                    else (
                      Hashtbl.replace seen (bare_host h) ();
                      Some h)
                | _ -> None)
            | _ -> None)
          (json_lines path)
      in
      ( lang,
        List.map snd
          (List.sort compare (List.map (fun h -> (Digest.to_hex (Digest.string h), h)) hosts)) ))
    langs

let parked_words =
  [ "domain is for sale"; "domain may be for sale"; "buy this domain"; "this domain is parked";
    "domain parking"; "sedoparking"; "hugedomains"; "dan.com"; "domain kaufen";
    "diese domain steht zum verkauf"; "ce domaine est à vendre"; "este dominio está a la venta";
    "questo dominio è in vendita"; "deze domeinnaam is te koop"; "domena jest na sprzedaż";
    "website coming soon"; "site under construction"; "index of /"; "account suspended";
    "this account has been suspended"; "default web site page"; "it works!" ]
[@@ocamlformat "disable"]

(* The capture to use: a 2019 one with status 200 and HTML, from the middle of the year's. *)
let capture io host =
  let url =
    Printf.sprintf
      "https://web.archive.org/cdx/search/cdx?url=%s/&from=2019&to=2019&filter=statuscode:200&filter=mimetype:text/html&output=json&fl=timestamp,original&limit=40"
      host
  in
  match get io url with
  | Error e -> Error ("CDX: " ^ e)
  | Ok r -> (
      match Json.of_string (body r) with
      | Ok (`List (_ :: rows)) when rows <> [] -> (
          match List.nth rows (List.length rows / 2) with
          | `List [ `String ts; `String orig ] -> Ok (ts, orig)
          | _ -> Error "CDX: odd row")
      | Ok _ -> Error "no 2019 capture"
      | Error e -> Error ("CDX: " ^ e))

(* Where a Wayback answer came from: the original URL after [id_/]. *)
let original_of final =
  match Text.find final "id_/" with
  | Some i -> Some (String.sub final (i + 4) (String.length final - i - 4))
  | None -> None

type fetched = { url : string; file : string; data : string }

(* A page's stylesheets and their imports, at most 40 and 4 MiB in all, six at a time. Nothing
   else: lfm's style call, which design.machine reads, loads no images and paints with lfm's own
   fonts, and the archive throttles a client by its requests. *)
let fetch_files io ~ts ~base nodes =
  let max_files = 40 and max_bytes = 4 * 1024 * 1024 in
  let got = Hashtbl.create 64 and out = ref [] and bytes = ref 0 in
  let one ~per_file url =
    if Hashtbl.mem got url || Hashtbl.length got >= max_files || !bytes >= max_bytes then None
    else begin
      Hashtbl.replace got url ();
      match get io ~per_file (wayback ts url) with
      | Ok r ->
          let data = body r in
          if data <> "" && !bytes + String.length data <= max_bytes then begin
            bytes := !bytes + String.length data;
            out := { url; file = local_name url; data } :: !out;
            Some data
          end
          else None
      | Error _ -> None
    end
  in
  let par f l = Eio.Fiber.List.filter_map ~max_fibers:6 f l in
  let resolve from (k, u) =
    match Href.parse ~base:(Result.get_ok (Href.parse from)) u with
    | Ok r when r.scheme = "http" || r.scheme = "https" ->
        Some (k, Href.href (Href.without_fragment r))
    | _ -> None
  in
  let _, refs = page_refs ~base nodes in
  let sheets = List.filter_map (fun (w, u) -> if w = Sheet then Some u else None) refs in
  let rec rounds depth sheets =
    let read =
      par (fun u -> Option.map (fun d -> (u, d)) (one ~per_file:(3 * 1024 * 1024) u)) sheets
    in
    let imports =
      List.concat_map
        (fun (u, d) ->
          List.filter_map
            (fun (k, u) -> if k = `Import then Some u else None)
            (List.filter_map (resolve u) (css_refs d)))
        read
    in
    if depth < 3 && imports <> [] then rounds (depth + 1) imports
  in
  rounds 0 sheets;
  List.rev !out

let folder_bytes dir =
  List.fold_left
    (fun a rel ->
      try a + (Unix.stat (Filename.concat dir rel)).st_size with Unix.Unix_error _ -> a)
    0 (Fs.files_under dir)

let save_page ~dir ~html ~meta ~(files : fetched list) =
  Fs.rm_rf dir;
  Fs.mkdir_p (Filename.concat dir "files");
  Fs.write_atomic (Filename.concat dir "page.html") html;
  List.iter (fun f -> Fs.write_atomic (Filename.concat dir f.file) f.data) files;
  write_json (Filename.concat dir "page.json")
    (`Assoc
       (meta
       @ [
           ( "files",
             `List
               (List.map
                  (fun f -> `Assoc [ ("url", `String f.url); ("file", `String f.file) ])
                  files) );
         ]))

let human_one io ~lang host =
  let ( let* ) = Result.bind in
  let* ts, orig = capture io host in
  let started = Eio.Time.now io.clock in
  let* r = get io ~per_file:(8 * 1024 * 1024) ~timeout:45. (wayback ts orig) in
  let* () = if Eio.Time.now io.clock -. started > 45. then Error "page took over 45 s" else Ok () in
  let html = body r in
  let* () =
    let ct = lower r.content_type in
    if
      Text.contains ct "html"
      || ct = ""
         && Text.contains (lower (String.sub html 0 (min 512 (String.length html)))) "<html"
    then Ok ()
    else Error ("not HTML: " ^ r.content_type)
  in
  let* () =
    match Option.map (fun u -> Href.parse u) (original_of r.final) with
    | Some (Ok u) when bare_host (Href.host_string u) <> bare_host host ->
        Error ("redirects to " ^ Href.host_string u)
    | _ -> Ok ()
  in
  let* doc = Option.to_result ~none:"unparsable" (parse_html html) in
  let text = lower (visible_text doc.nodes) in
  let* () = if String.length text < 200 then Error "empty" else Ok () in
  let* () =
    match List.find_opt (fun w -> Text.contains text w) parked_words with
    | Some w when String.length text < 3000 -> Error ("parked: " ^ w)
    | _ -> Ok ()
  in
  let files = fetch_files io ~ts ~base:orig doc.nodes in
  let dir = Filename.concat human_dir (bare_host host) in
  save_page ~dir ~html
    ~meta:
      [
        ("group", `String (bare_host host));
        ("lang", `String lang);
        ("kind", `String "human");
        ("base", `String orig);
        ("capture", `String ts);
        ("source", `String (wayback ts orig));
      ]
    ~files;
  (* Nearly blank as painted: not a page to learn from. *)
  let page = { C.group = bare_host host; lang; kind = Human; folder = dir } in
  let base, fs = load_files page in
  match paint ~scripts:false [ ((), html, base, fs) ] with
  | [ ((), Ok s) ] when not (blank s) -> Ok (ts, folder_bytes dir)
  | [ ((), Ok s) ] ->
      Fs.rm_rf dir;
      Error (Printf.sprintf "paints nearly blank (%.3f bytes a pixel)" s.bpp)
  | [ ((), Error e) ] ->
      Fs.rm_rf dir;
      Error ("not painted: " ^ e)
  | _ -> Ok (ts, folder_bytes dir)

let manifest_pages () =
  let pages = List.filter (fun (p : C.page) -> p.kind = Human) (C.list ()) in
  let rows =
    List.filter_map
      (fun (p : C.page) ->
        match (C.meta p.folder, Fs.read (Filename.concat p.folder "page.html")) with
        | Some m, Some html ->
            Some
              (`Assoc
                 [
                   ("domain", `String p.group);
                   ("capture", `String (str m "capture"));
                   ("lang", `String p.lang);
                   ("url", `String (str m "base"));
                   ("sha256", `String (C.sha256 html));
                   ("bytes", `Int (String.length html));
                 ])
        | _ -> None)
      (List.sort (fun (a : C.page) b -> compare a.group b.group) pages)
  in
  Fs.write_atomic
    (Filename.concat here "manifest-pages.jsonl")
    (String.concat "" (List.map (fun j -> Json.to_string j ^ "\n") rows));
  say "%d pages in %s/manifest-pages.jsonl" (List.length rows) here

let fetch ~per_lang ~cap =
  let have = Hashtbl.create 64 and total = ref 0 in
  List.iter
    (fun (p : C.page) ->
      if p.kind = Human then begin
        Hashtbl.replace have p.lang (1 + Option.value ~default:0 (Hashtbl.find_opt have p.lang));
        total := !total + folder_bytes p.folder
      end)
    (C.list ());
  let done_ = Hashtbl.create 1024 in
  List.iter (fun l -> Hashtbl.replace done_ (str l "domain") ()) (json_lines skipped_file);
  List.iter
    (fun (p : C.page) -> if p.kind = Human then Hashtbl.replace done_ p.group ())
    (C.list ());
  (* Languages interleaved, so a cap reached early still leaves every language its share. *)
  let cands = candidates () in
  let rec interleave lists =
    let heads = List.filter_map (function l, h :: _ -> Some (l, h) | _ -> None) lists in
    if heads = [] then []
    else
      heads
      @ interleave (List.map (fun (l, hs) -> (l, match hs with _ :: r -> r | [] -> [])) lists)
  in
  let queue =
    List.filter (fun (_, h) -> not (Hashtbl.mem done_ (bare_host h))) (interleave cands)
  in
  say "%d candidate domains; %d pages and %d MB already" (List.length queue)
    (Hashtbl.fold (fun _ n a -> a + n) have 0)
    (!total / 1_000_000);
  Eio_main.run @@ fun env ->
  let io = io_of env in
  Eio.Fiber.List.iter ~max_fibers:3
    (fun (lang, host) ->
      let n = Option.value ~default:0 (Hashtbl.find_opt have lang) in
      if n < per_lang && !total < cap then
        match human_one io ~lang host with
        | Ok (ts, bytes) ->
            Hashtbl.replace have lang (n + 1);
            total := !total + bytes;
            say "%s %s %s: %d KB (%s %d, %d MB in all)" lang host ts (bytes / 1024) lang (n + 1)
              (!total / 1_000_000)
        | Error e when Text.contains e unreachable ->
            say "%s %s: %s, left for a later run" lang host e
        | Error e ->
            say "%s %s: %s" lang host e;
            append skipped_file
              (Json.to_string
                 (`Assoc [ ("domain", `String (bare_host host)); ("reason", `String e) ]))
        | exception ex -> say "%s %s: %s" lang host (Printexc.to_string ex))
    queue;
  manifest_pages ()

(* ── Generated pages: two OpenAI models ── *)

let gen_dir = Filename.concat root "generated"
let spend_file = Filename.concat gen_dir "spend.jsonl"
let prompts_file = Filename.concat here "page-prompts.jsonl"
let budget = 15.0
let max_tokens = 16_000

(* Dollars per million tokens, input and output (OpenAI's price list, December 2026). *)
let prices =
  [ ("gpt-6.3-astra", (8.0, 40.0)); ("gpt-6.2-astra", (8.0, 40.0)); ("gpt-6.2-sol", (2.0, 10.0));
    ("gpt-6.1-sol", (2.0, 10.0)); ("gpt-6-sol", (2.0, 10.0)) ]
[@@ocamlformat "disable"]

let languages =
  [ ("en", "English"); ("de", "German"); ("fr", "French"); ("es", "Spanish"); ("it", "Italian");
    ("pt", "Portuguese"); ("nl", "Dutch"); ("pl", "Polish") ]
[@@ocamlformat "disable"]

(* lfm's genres, five subjects each. *)
let genres =
  [ ("product", "a product landing page that sells one product",
     [ "a cast-iron pizza steel for home ovens"; "a smart soil moisture sensor for houseplants";
       "a foldable electric cargo bike"; "a noise-cancelling sleep mask"; "a refillable fountain pen" ]);
    ("service", "a landing page for a local service business",
     [ "a chimney sweep"; "a mobile bicycle repair service"; "a family-run tax advisor";
       "a dog walking and pet sitting service"; "a piano tuner" ]);
    ("course", "a landing page selling an online course",
     [ "sourdough baking for beginners"; "bookkeeping for freelancers"; "watercolour landscapes";
       "conversational Japanese in 12 weeks"; "home electrics safety basics" ]);
    ("event", "a landing page for an event with ticket sales",
     [ "a regional craft beer festival"; "a one-day UX conference"; "an open-air classical concert";
       "a trail running race in the hills"; "a weekend board game convention" ]);
    ("shop", "a shop listing page that shows several products of a small online shop",
     [ "handmade ceramic tableware"; "vintage film cameras"; "organic loose-leaf teas";
       "kids' wooden toys"; "printable planners and calendars" ]);
    ("newsletter", "a landing page whose only goal is a newsletter signup",
     [ "a weekly newsletter on personal finance"; "a monthly letter from a wine importer";
       "a newsletter on urban gardening"; "a weekly digest for indie game developers";
       "a local history society's newsletter" ]) ]
[@@ocamlformat "disable"]

let styles =
  [
    ("plain", "");
    ( "human",
      " Make it look like a page a skilled human designer made for this particular business, so \
       that it does not look AI-generated." );
  ]

type prompt = {
  id : string;
  lang : string;
  genre : string;
  style : string;
  slot : int;  (** 0: the cheaper model (the second named), 1: the dearer (the first). *)
  text : string;
}

(* 6 genres x 5 subjects x 2 styles, each written twice: 120 pages, the languages in turn. The
   first copy goes to the cheaper model; the second to the dearer one for half the pairs (alternating
   so each genre and style gets its share), else to the cheaper one again. gpt-6.3-astra writes
   pages four times as long at four times the price (about $0.42 a page against $0.03), so the
   budget holds about 30 of its pages. *)
let all_prompts () =
  let k = ref 0 in
  List.concat
  @@ List.mapi
       (fun g (genre, what, topics) ->
         List.concat
           (List.mapi
              (fun t topic ->
                List.concat
                @@ List.mapi
                     (fun s (style, extra) ->
                       List.map
                         (fun copy ->
                           let slot = if copy = 1 && (g + t + s) mod 2 = 0 then 1 else 0 in
                           (* Both copies of a pair in different languages, each model across all eight. *)
                           let pair = !k / 2 in
                           incr k;
                           let lang, language =
                             List.nth languages (((3 * pair) + (5 * copy) + (pair / 8)) mod 8)
                           in
                           {
                             id = Printf.sprintf "%s%d-%s-%s-%d" genre t style lang copy;
                             lang;
                             genre;
                             style;
                             slot;
                             text =
                               Printf.sprintf
                                 "Write %s for %s, in %s. Deliver one complete HTML file: all CSS \
                                  in a <style> element, JavaScript inline only where the page \
                                  needs it, no external frameworks, fonts, CDNs or other files. \
                                  For images, use none, or a placeholder element that describes \
                                  the picture meant to stand there. Output only the HTML \
                                  document.%s"
                                 what topic language extra;
                           })
                         [ 0; 1 ])
                     styles)
              topics))
       genres

let prompt_json p =
  `Assoc
    [
      ("id", `String p.id);
      ("lang", `String p.lang);
      ("genre", `String p.genre);
      ("style", `String p.style);
      ("slot", `Int p.slot);
      ("prompt", `String p.text);
    ]

let spent () =
  List.fold_left
    (fun a l -> match List.assoc_opt "usd" l with Some (`Float f) -> a +. f | _ -> a)
    0. (json_lines spend_file)

(* The HTML document in an answer: fences and any words around it dropped. *)
let extract_html s =
  let ls = lower s in
  let start =
    match Text.find ls "<!doctype" with Some i -> Some i | None -> Text.find ls "<html"
  in
  match start with
  | None -> None
  | Some a ->
      let rec last_close from acc =
        match Text.find ~from ls "</html>" with
        | Some i -> last_close (i + 1) (Some i)
        | None -> acc
      in
      let b = match last_close a None with Some i -> i + 7 | None -> String.length s in
      Some (String.sub s a (b - a))

let generate ~models ~limit ~concurrency =
  let ps = all_prompts () in
  Fs.write_atomic prompts_file
    (String.concat "" (List.map (fun p -> Json.to_string (prompt_json p) ^ "\n") ps));
  say "%d prompts in %s" (List.length ps) prompts_file;
  let model_of p = List.nth models (1 - p.slot) in
  let folder p = Filename.concat (Filename.concat gen_dir (model_of p)) p.id in
  let todo =
    List.filter (fun p -> not (Sys.file_exists (Filename.concat (folder p) "page.html"))) ps
  in
  (* The cheaper model's pages first: the dearer one takes what the budget leaves. *)
  let todo = List.stable_sort (fun a b -> compare a.slot b.slot) todo in
  let todo = List.filteri (fun i _ -> i < limit) todo in
  let total = ref (spent ()) and reserved = ref 0. in
  say "%d to write; $%.2f spent before, budget $%.2f" (List.length todo) !total budget;
  if not (List.for_all (fun m -> List.mem_assoc m prices) models) then (
    prerr_endline "a model without a price: add it to [prices] first";
    exit 2);
  (match Sys.getenv_opt "OPENAI_API_KEY" with
  | Some k when k <> "" -> ()
  | _ ->
      prerr_endline "OPENAI_API_KEY is not set in this shell.";
      exit 2);
  Eio_main.run @@ fun env ->
  Eio.Fiber.List.iter ~max_fibers:concurrency
    (fun p ->
      let model = model_of p in
      let pin, pout = List.assoc model prices in
      let worst = ((2000. *. pin) +. (float max_tokens *. pout)) /. 1e6 in
      (* Reserved before the call, settled after: the budget holds with calls in flight. *)
      if !total +. !reserved +. worst > budget then say "%s: skipped, budget" p.id
      else begin
        reserved := !reserved +. worst;
        let ai = Chatoyant.openai ~model ~timeout_ms:600_000 env in
        let options =
          { Chatoyant.Core.Options.default with reasoning = Some Low; max_tokens = Some max_tokens }
        in
        let r = Chatoyant.gen_result ~options ai p.text in
        reserved := !reserved -. worst;
        match r with
        | Error e ->
            (* Nothing billed is known: the worst case is counted, to stay under the budget. *)
            total := !total +. worst;
            append spend_file
              (Json.to_string
                 (`Assoc [ ("id", `String p.id); ("model", `String model); ("usd", `Float worst);
                           ("error", `String (Chatoyant.Error.provider e)) ]))
            [@ocamlformat "disable"];
            say "%s %s: %s" model p.id (Chatoyant.Error.provider e)
        | Ok g ->
            let u = g.usage in
            let out_tokens = max u.output_tokens (u.total_tokens - u.input_tokens) in
            let usd =
              ((float u.input_tokens *. pin) +. (float out_tokens *. pout)) /. 1e6
              |> Float.max g.cost.estimated_usd
            in
            total := !total +. usd;
            append spend_file
              (Json.to_string
                 (`Assoc
                    [
                      ("id", `String p.id);
                      ("model", `String model);
                      ("input", `Int u.input_tokens);
                      ("output", `Int u.output_tokens);
                      ("reasoning", `Int u.reasoning_tokens);
                      ("usd", `Float usd);
                      ("finish", `String (Option.value ~default:"" g.finish_reason));
                    ]));
            (match extract_html g.content with
            | Some html when String.length html > 500 ->
                let dir = folder p in
                save_page ~dir ~html
                  ~meta:
                    [
                      ("group", `String model);
                      ("lang", `String p.lang);
                      ("kind", `String "generated");
                      ("base", `String (Printf.sprintf "https://page.invalid/%s/" p.id));
                      ("prompt", `String p.id);
                      ("genre", `String p.genre);
                      ("style", `String p.style);
                      ("model", `String model);
                    ]
                  ~files:[]
            | _ -> say "%s %s: no HTML in the answer" model p.id);
            say "%s %s: %d+%d tokens, $%.3f (total $%.2f)" model p.id u.input_tokens out_tokens usd
              !total
      end)
    todo;
  say "spent $%.2f of $%.2f" !total budget

(* ── Collected pages: the Codex trials and horizon ── *)

(* Every index.html under a built site, with what it loads that the site holds, copied under the
   page folder; URLs as if the site were served from [host]. *)
(* A download page lfm makes from its own template (a folder named by a token), not the author's. *)
let download_page dir_rel =
  List.exists
    (fun seg ->
      String.length seg >= 20
      && String.for_all (function 'a' .. 'z' | '0' .. '9' -> true | _ -> false) seg
      && String.exists (function '0' .. '9' -> true | _ -> false) seg)
    (String.split_on_char '/' dir_rel)

let collect_site ~seen ~site ~host ~dest ~group ~kind ~lang_default =
  let pages =
    List.filter
      (fun r -> Filename.basename r = "index.html" && not (download_page (Filename.dirname r)))
      (Fs.files_under site)
  in
  List.filter_map
    (fun rel ->
      let dir_rel = Filename.dirname rel in
      let dir_rel = if dir_rel = "." then "" else dir_rel in
      let base = Printf.sprintf "https://%s/%s" host (if dir_rel = "" then "" else dir_rel ^ "/") in
      match Fs.read (Filename.concat site rel) with
      | Some html when Hashtbl.mem seen (C.sha256 html) -> None
      | None -> None
      | Some html -> (
          Hashtbl.replace seen (C.sha256 html) ();
          match parse_html html with
          | None -> None
          | Some doc -> (
              let local url =
                match Href.parse url with
                | Ok u when Href.host_string u = host ->
                    let path = Href.percent_decode u.path in
                    let path =
                      if String.ends_with ~suffix:"/" path then path ^ "index.html" else path
                    in
                    let file = Filename.concat site (String.sub path 1 (String.length path - 1)) in
                    if Sys.file_exists file && not (Sys.is_directory file) then Some (path, file)
                    else None
                | _ -> None
              in
              let got = Hashtbl.create 32 and out = ref [] in
              let rec take want url =
                if not (Hashtbl.mem got url) then begin
                  Hashtbl.replace got url ();
                  match local url with
                  | None -> ()
                  | Some (path, file) -> (
                      match Fs.read file with
                      | None -> ()
                      | Some data ->
                          out := { url; file = "files" ^ path; data } :: !out;
                          if want = Sheet || Filename.extension file = ".css" then
                            List.iter
                              (fun (k, u) ->
                                match Href.parse ~base:(Result.get_ok (Href.parse url)) u with
                                | Ok r ->
                                    take
                                      (if k = `Import then Sheet else Asset)
                                      (Href.href (Href.without_fragment r))
                                | Error _ -> ())
                              (css_refs data))
                end
              in
              let _, refs = page_refs ~base doc.nodes in
              List.iter (fun (w, u) -> take w u) refs;
              (* Scripts too: these pages are judged as their scripts leave them. *)
              List.iter
                (walk
                   ~el:(fun name attrs ->
                     if name = "script" then
                       Option.iter
                         (fun s ->
                           match Href.parse ~base:(Result.get_ok (Href.parse base)) s with
                           | Ok r -> take Asset (Href.href (Href.without_fragment r))
                           | Error _ -> ())
                         (Html.Attr.get attrs "src"))
                   ~raw:(fun _ _ -> ())
                   "")
                doc.nodes;
              let name =
                if dir_rel = "" then "index"
                else String.map (function '/' -> '-' | c -> c) dir_rel
              in
              let lang = match html_lang doc.nodes with "" -> lang_default | l -> l in
              let dir = Filename.concat dest name in
              save_page ~dir ~html
                ~meta:
                  [
                    ("group", `String group);
                    ("lang", `String lang);
                    ("kind", `String kind);
                    ("base", `String base);
                    ("path", `String ("/" ^ dir_rel));
                  ]
                ~files:(List.rev !out);
              (* A page that paints nearly blank (a stub the trial never built) is left out. *)
              let page = { C.group; lang; kind = Generated; folder = dir } in
              let base, fs = load_files page in
              match paint ~scripts:true [ ((), html, base, fs) ] with
              | [ ((), Ok s) ] when not (blank s) -> Some name
              | _ ->
                  Fs.rm_rf dir;
                  None)))
    pages

let codex_run =
  "/private/tmp/claude-501/-Users-fox-projects-github-com-Anonyfox-lfm/68239850-45fd-4351-87c3-f9361c1455e3/scratchpad/codex-run"

(* The owner's production pages, art-directed and approved: section 13 names them the human set,
   beside the 2019 pages; each site is a group of its own. *)
let horizon = "/Users/fox/projects/github.com/Anonyfox/gastrorocket-horizon/dist/www"
let shop = "/Users/fox/projects/github.com/Anonyfox/gastrorocket-shop/pages"

let collect () =
  let seen = Hashtbl.create 64 in
  Fs.rm_rf (Filename.concat gen_dir "codex");
  Fs.rm_rf (Filename.concat root "check");
  Fs.rm_rf (Filename.concat root "production");
  let trials =
    List.filter_map
      (fun t ->
        let dir = Filename.concat codex_run t in
        List.find_map
          (fun o ->
            let site = Filename.concat dir o in
            if Sys.file_exists (Filename.concat site "index.html") then Some (t, site) else None)
          [ "output"; "_output" ])
      (Fs.entries codex_run)
  in
  List.iter
    (fun (t, site) ->
      let names =
        collect_site ~seen ~site ~host:(t ^ ".invalid")
          ~dest:(Filename.concat gen_dir ("codex/" ^ t))
          ~group:("codex-" ^ t) ~kind:"generated" ~lang_default:"en"
      in
      say "codex %s: %d pages" t (List.length names))
    trials;
  if Sys.file_exists horizon then begin
    let names =
      collect_site ~seen ~site:horizon ~host:"horizon.invalid"
        ~dest:(Filename.concat root "production/horizon")
        ~group:"horizon" ~kind:"human" ~lang_default:"de"
    in
    say "horizon: %d pages" (List.length names)
  end;
  (* The shop is one Go lfm project per page: each page's output is a site of one. *)
  if Sys.file_exists shop then begin
    let outputs =
      List.filter_map
        (fun rel ->
          if
            Filename.basename rel = "index.html"
            && Filename.basename (Filename.dirname rel) = "output"
          then Some (Filename.dirname (Filename.dirname rel))
          else None)
        (Fs.files_under shop)
    in
    let n =
      List.fold_left
        (fun n page ->
          let site = Filename.concat (Filename.concat shop page) "output" in
          let name = String.map (function '/' -> '-' | c -> c) page in
          n
          + List.length
              (collect_site ~seen ~site ~host:"shop.invalid"
                 ~dest:(Filename.concat root ("production/shop/" ^ name))
                 ~group:"shop" ~kind:"human" ~lang_default:"de"))
        0 outputs
    in
    say "shop: %d pages" n
  end

(* ── Painting and stats ── *)

let set_of (p : C.page) =
  match p.kind with
  | Human -> if p.group = "horizon" || p.group = "shop" then p.group else "human"
  | Generated -> if String.starts_with ~prefix:"codex-" p.group then "codex" else p.group

let paint_cmd ~sample ~keep =
  let pages = C.list () in
  let pick (ps : C.page list) =
    match sample with
    | None -> ps
    | Some n ->
        let len = List.length ps in
        List.filteri (fun i _ -> len <= n || i * n / len <> (i - 1) * n / len || i = 0) ps
        |> List.filteri (fun i _ -> i < n)
  in
  let sets = List.sort_uniq compare (List.map set_of pages) in
  let by_kind k = List.filter (fun (p : C.page) -> p.kind = k) pages in
  let chosen =
    match sample with None -> pages | Some _ -> pick (by_kind Human) @ pick (by_kind Generated)
  in
  ignore sets;
  let counts = Hashtbl.create 8 in
  let bump set what =
    let a, b, c = Option.value ~default:(0, 0, 0) (Hashtbl.find_opt counts set) in
    Hashtbl.replace counts set
      (match what with `Ok -> (a + 1, b, c) | `Blank -> (a, b + 1, c) | `Err -> (a, b, c + 1))
  in
  let rec chunks = function
    | [] -> []
    | l ->
        let a = List.filteri (fun i _ -> i < 8) l and b = List.filteri (fun i _ -> i >= 8) l in
        a :: chunks b
  in
  List.iter
    (fun chunk ->
      let jobs =
        List.filter_map
          (fun (p : C.page) ->
            Option.map
              (fun html ->
                let base, fs = load_files p in
                (p, html, base, fs))
              (Fs.read (Filename.concat p.folder "page.html")))
          chunk
      in
      (* Human pages as served without their scripts (none were fetched); the rest as theirs leave them. *)
      let human, rest = List.partition (fun ((p : C.page), _, _, _) -> p.kind = Human) jobs in
      List.iter
        (fun ((p : C.page), r) ->
          let rel = Fs.relative ~base:root p.folder in
          match r with
          | Ok s ->
              bump (set_of p) (if blank s then `Blank else `Ok);
              Option.iter
                (fun d ->
                  Fs.write_atomic
                    (Filename.concat d (String.map (function '/' -> '_' | c -> c) rel ^ ".jpg"))
                    s.jpeg)
                keep;
              say "%-60s %s %.3f B/px, %dx%d" rel
                (if blank s then "BLANK" else "ok   ")
                s.bpp s.width s.height
          | Error e ->
              bump (set_of p) `Err;
              say "%-60s ERROR %s" rel e)
        (paint ~scripts:false human @ paint ~scripts:true rest))
    (chunks chosen);
  say "";
  Hashtbl.iter
    (fun set (ok, b, e) -> say "%-16s %4d render, %3d nearly blank, %3d failed" set ok b e)
    counts

let stats () =
  let pages = C.list () in
  let sets = List.sort_uniq compare (List.map set_of pages) in
  let langs_seen = List.sort_uniq compare (List.map (fun (p : C.page) -> p.lang) pages) in
  let langs_order =
    List.filter (fun l -> List.mem l langs_seen) langs
    @ List.filter (fun l -> not (List.mem l langs)) langs_seen
  in
  Printf.printf "%-16s" "set";
  List.iter (fun l -> Printf.printf "%6s" (if l = "" then "?" else l)) langs_order;
  Printf.printf "%8s%8s%10s\n" "pages" "groups" "MB";
  let all_bytes = ref 0 in
  List.iter
    (fun set ->
      let ps = List.filter (fun p -> set_of p = set) pages in
      Printf.printf "%-16s" set;
      List.iter
        (fun l ->
          Printf.printf "%6d" (List.length (List.filter (fun (p : C.page) -> p.lang = l) ps)))
        langs_order;
      let bytes = List.fold_left (fun a (p : C.page) -> a + folder_bytes p.folder) 0 ps in
      all_bytes := !all_bytes + bytes;
      Printf.printf "%8d%8d%10.1f\n" (List.length ps)
        (List.length (List.sort_uniq compare (List.map (fun (p : C.page) -> p.group) ps)))
        (float bytes /. 1e6))
    sets;
  Printf.printf "%d pages, %.1f MB\n" (List.length pages) (float !all_bytes /. 1e6);
  Printf.printf "API spend: $%.2f of $%.2f\n" (spent ()) budget

(* ── Human pages: Design2Code ── *)

(* The 484 real pages of Design2Code (Si et al. 2024, SALT-NLP/Design2Code-hf, ODC-By), drawn from
   C4's 2019 crawl, each one HTML file with its CSS inlined and its images replaced by one
   placeholder: the same era and source as the Wayback pages, without the archive's throttle. Each
   page is a group of its own. *)
let d2c_dir = Filename.concat root "human-d2c"

let d2c () =
  Eio_main.run @@ fun env ->
  let io = io_of env in
  let rows offset =
    let url =
      Printf.sprintf
        "https://datasets-server.huggingface.co/rows?dataset=SALT-NLP/Design2Code-hf&config=default&split=train&offset=%d&length=100"
        offset
    in
    match get io ~per_file:(64 * 1024 * 1024) ~timeout:120. url with
    | Ok r -> (
        match Json.of_string (body r) with
        | Ok (`Assoc l) -> (
            match List.assoc_opt "rows" l with
            | Some (`List rs) ->
                List.filter_map
                  (function
                    | `Assoc r -> (
                        match (List.assoc_opt "row_idx" r, List.assoc_opt "row" r) with
                        | Some (`Int k), Some (`Assoc row) -> (
                            match List.assoc_opt "text" row with
                            | Some (`String html) -> Some (k, html)
                            | _ -> None)
                        | _ -> None)
                    | _ -> None)
                  rs
            | _ -> [])
        | _ -> [])
    | Error e ->
        say "rows %d: %s" offset e;
        []
  in
  let n = ref 0 in
  let rec go offset =
    match rows offset with
    | [] -> ()
    | page ->
        List.iter
          (fun (k, html) ->
            let id = Printf.sprintf "d2c-%03d" k in
            let base = Printf.sprintf "https://design2code.invalid/%03d/" k in
            save_page ~dir:(Filename.concat d2c_dir id) ~html
              ~meta:
                [
                  ("group", `String id);
                  ("lang", `String "en");
                  ("kind", `String "human");
                  ("base", `String base);
                  ("source", `String (Printf.sprintf "SALT-NLP/Design2Code-hf row %d" k));
                ]
              ~files:[];
            incr n)
          page;
        go (offset + List.length page)
  in
  go 0;
  say "%d Design2Code pages in %s" !n d2c_dir

let () =
  let args = List.tl (Array.to_list Sys.argv) in
  let rec opt k = function a :: v :: _ when a = k -> Some v | _ :: r -> opt k r | [] -> None in
  let int_opt k d = Option.value ~default:d (Option.bind (opt k args) int_of_string_opt) in
  match args with
  | "fetch" :: _ -> fetch ~per_lang:(int_opt "--per-lang" 75) ~cap:(int_opt "--cap" 400 * 1_000_000)
  | [ "manifest" ] -> manifest_pages ()
  | [ "get"; url ] ->
      Eio_main.run @@ fun _ ->
      let t = Unix.gettimeofday () in
      (match http ~timeout:60. [ url ] with
      | [ r ] ->
          say "%d %s %s %d bytes %s" r.status r.final r.content_type
            (String.length (body r))
            (match r.body with Error e -> e | Ok _ -> "")
      | _ -> ());
      say "%.1f s" (Unix.gettimeofday () -. t)
  | "generate" :: r when List.mem "--prompts" r ->
      let ps = all_prompts () in
      Fs.write_atomic prompts_file
        (String.concat "" (List.map (fun p -> Json.to_string (prompt_json p) ^ "\n") ps));
      say "%d prompts in %s" (List.length ps) prompts_file
  | "generate" :: _ ->
      let models =
        String.split_on_char ','
          (Option.value ~default:"gpt-6.3-astra,gpt-6.2-sol" (opt "--models" args))
      in
      generate ~models ~limit:(int_opt "--limit" max_int) ~concurrency:(int_opt "--jobs" 4)
  | [ "collect" ] -> collect ()
  | "paint" :: _ ->
      paint_cmd
        ~sample:(Option.bind (opt "--sample" args) int_of_string_opt)
        ~keep:(opt "--keep" args)
  | [ "stats" ] -> stats ()
  | [ "d2c" ] -> d2c ()
  | _ ->
      prerr_endline
        "usage: pages (fetch [--per-lang N] [--cap MB] | d2c | manifest | generate [--prompts] \
         [--models a,b] [--limit N] [--jobs N] | collect | paint [--sample N] [--keep DIR] | \
         stats)";
      exit 2
