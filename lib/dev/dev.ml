(* lfm dev (section 9): the site compiled on every change through the compile service the agent hook
   shares, served from its output on 127.0.0.1 with a reload client, an error overlay and /_dev/.
   Browsers reload only when their page changed; a change to a page's stylesheets alone swaps them in
   place. A failed compile publishes nothing, so pages keep their last good version, under the
   overlay. *)
open Lfm_base
module D = Lfm_site.Discover
module Verdict = Lfm_agent.Verdict
module State = Lfm_agent.State

(* ── What a change did to the pages ── *)

(* Every page the output serves: its URL path and its HTML. *)
let page_at rel read =
  if Filename.basename rel <> "index.html" then None
  else
    let dir = Filename.dirname rel in
    let path = if dir = "." then "/" else "/" ^ dir ^ "/" in
    Option.map (fun html -> (path, html)) (read ())

let published outputs =
  List.filter_map
    (fun (o : Lfm_compile.Output.t) -> page_at o.path (fun () -> Lfm_compile.Output.read o.body))
    outputs

(* A failed first compile may have a last good version from a previous process. *)
let existing output =
  List.filter_map
    (fun rel -> page_at rel (fun () -> Fs.read (Filename.concat output rel)))
    (Fs.files_under output)

(* A page without its stylesheets: what must stay equal for a change to be a stylesheet swap. *)
let without_styles html =
  let lower = String.lowercase_ascii html in
  let b = Buffer.create (String.length html) in
  let n = String.length html in
  let rec go i =
    if i >= n then ()
    else if Text.at lower i "<style" then
      match Text.find ~from:i lower "</style>" with
      | Some j -> go (j + 8)
      | None -> Buffer.add_substring b html i (n - i)
    else if Text.at lower i "<link" then
      match String.index_from_opt html i '>' with
      | Some j ->
          let tag = String.sub lower i (j - i) in
          if Text.contains tag "stylesheet" then go (j + 1)
          else (
            Buffer.add_substring b html i (j + 1 - i);
            go (j + 1))
      | None -> Buffer.add_substring b html i (n - i)
    else (
      Buffer.add_char b html.[i];
      go (i + 1))
  in
  go 0;
  Buffer.contents b

type change = { reload : string list; css : string list }

(* Pages that are new, gone or changed reload; a page whose change is all in its stylesheets swaps
   them. *)
let diff before after =
  let old = Hashtbl.create 64 in
  List.iter (fun (p, h) -> Hashtbl.replace old p h) before;
  let reload = ref [] and css = ref [] in
  List.iter
    (fun (p, h) ->
      match Hashtbl.find_opt old p with
      | Some h' when h' = h -> ()
      | Some h' when without_styles h' = without_styles h -> css := p :: !css
      | _ -> reload := p :: !reload)
    after;
  let now = Hashtbl.create 64 in
  List.iter (fun (p, _) -> Hashtbl.replace now p ()) after;
  List.iter (fun (p, _) -> if not (Hashtbl.mem now p) then reload := p :: !reload) before;
  { reload = List.sort compare !reload; css = List.sort compare !css }

(* ── Findings, by page, for the overlay and /_dev/ ── *)

let finding_json root (d : Diagnostic.t) : Json.t =
  `Assoc
    [
      ("rule", `String (Rule_id.to_string d.rule));
      ( "where",
        `String
          (match d.location with
          | Some { file; at } -> (
              let f = if Fs.is_under ~dir:root file then Fs.relative ~base:root file else file in
              match at with Some p -> Printf.sprintf "%s:%d" f p.line | None -> f)
          | None -> "") );
      ("message", `String d.message);
      ("fix", `String d.fix);
    ]

(* Each page's findings (those in its folder), the rest the site's. *)
let findings project (v : Verdict.t option) =
  let root = State.root project in
  let pages = match project with D.Standalone p -> [ p ] | D.Site { pages; _ } -> pages in
  let page_of (d : Diagnostic.t) =
    match d.location with
    | Some { file; _ } ->
        (* The deepest page folder that holds the file. *)
        List.fold_left
          (fun best (p : D.page) ->
            if Fs.is_under ~dir:p.dir file then
              match best with
              | Some (b : D.page) when String.length b.dir >= String.length p.dir -> best
              | _ -> Some p
            else best)
          None pages
    | None -> None
  in
  let all = match v with Some v -> v.findings | None -> [] in
  let is_error (d : Diagnostic.t) = d.severity = Severity.Error in
  let url (p : D.page) = if p.path = "/" then "/" else p.path ^ "/" in
  let per =
    List.map
      (fun (p : D.page) ->
        let mine =
          List.filter (fun d -> match page_of d with Some q -> q.dir = p.dir | None -> false) all
        in
        ( url p,
          `Assoc
            [
              ("errors", `List (List.map (finding_json root) (List.filter is_error mine)));
              ( "warnings",
                `List (List.map (finding_json root) (List.filter (fun d -> not (is_error d)) mine))
              );
            ] ))
      pages
  in
  let site = List.filter (fun d -> page_of d = None) all in
  `Assoc
    [
      ("pages", `Assoc per);
      ( "site",
        `Assoc [ ("errors", `List (List.map (finding_json root) (List.filter is_error site))) ] );
    ]

(* ── Deliverables: download pages and store packages, found where the compile wrote them ── *)

(* Store packages are written beside the output, never deployed; dev serves them here. *)
let distribution_prefix = "/_dev/distribution/"

(* Previews of deliverables (a spreadsheet's editions as grids), from the project's .lfm/. *)
let preview_prefix = "/_dev/preview/"
let ext f = String.lowercase_ascii (Filename.extension f)

(* Links to every download page (an output folder that holds PDFs or workbooks), every preview and
   every file of the distribution, images shown as thumbnails. Empty when the site sells no
   deliverable. *)
let deliverables ?(previews = "") ~output ~distribution () =
  let esc s = Lfm_html.Html.escape_text s in
  let by_dir files =
    List.fold_left
      (fun acc f ->
        let d = Filename.dirname f in
        match acc with
        | (d', fs) :: rest when d' = d -> (d, f :: fs) :: rest
        | _ -> (d, [ f ]) :: acc)
      [] (List.sort compare files)
    |> List.rev_map (fun (d, fs) -> (d, List.rev fs))
  in
  let link href name = Printf.sprintf "<a href=\"%s\">%s</a>" (esc href) (esc name) in
  let downloads =
    by_dir (List.filter (fun f -> ext f = ".pdf" || ext f = ".xlsx") (Fs.files_under output))
    |> List.map (fun (d, pdfs) ->
        let base = if d = "." then "/" else "/" ^ d ^ "/" in
        Printf.sprintf "<li>%s · %s</li>" (link base base)
          (String.concat " · " (List.map (fun f -> link ("/" ^ f) (Filename.basename f)) pdfs)))
  in
  let shipped =
    by_dir (Fs.files_under distribution)
    |> List.map (fun (d, fs) ->
        let images, rest = List.partition (fun f -> List.mem (ext f) [ ".png"; ".jpg" ]) fs in
        Printf.sprintf "<li>%s/%s%s</li>" (esc d)
          (String.concat ""
             (List.map (fun f -> " · " ^ link (distribution_prefix ^ f) (Filename.basename f)) rest))
          (match images with
          | [] -> ""
          | _ ->
              "<div class=shots>"
              ^ String.concat ""
                  (List.map
                     (fun f ->
                       let u = esc (distribution_prefix ^ f) in
                       Printf.sprintf "<a href=\"%s\"><img src=\"%s\" alt=\"%s\" loading=lazy></a>"
                         u u
                         (esc (Filename.basename f)))
                     images)
              ^ "</div>"))
  in
  let shown =
    if previews = "" then []
    else
      by_dir (List.filter (fun f -> ext f = ".html") (Fs.files_under previews))
      |> List.map (fun (d, fs) ->
          Printf.sprintf "<li>%s%s</li>" (esc d)
            (String.concat ""
               (List.map
                  (fun f ->
                    " · "
                    ^ link (preview_prefix ^ f) (Filename.remove_extension (Filename.basename f)))
                  fs)))
  in
  let section title = function
    | [] -> ""
    | items -> Printf.sprintf "<h2>%s</h2><ul>%s</ul>" title (String.concat "" items)
  in
  section "Download pages" downloads ^ section "Previews" shown ^ section "Store packages" shipped

(* ── /_dev/: every page with its findings, Lighthouse scores and intensity ── *)

(* One page's row. A score is coloured as Lighthouse colours it: below 50 red, below 90 amber. *)
let page_row ~url ~errors ~warnings (s : Verdict.score option) =
  let esc s = Lfm_html.Html.escape_text s in
  let count n cls = Printf.sprintf "<td class=%s>%d</td>" (if n > 0 then cls else "z") n in
  let score = function
    | Some n ->
        Printf.sprintf "<td%s>%d</td>"
          (if n < 50 then " class=e" else if n < 90 then " class=w" else "")
          n
    | None -> "<td class=z>–</td>"
  in
  let cells =
    match s with
    | Some s ->
        score s.performance ^ score s.accessibility ^ score s.best_practices ^ score s.seo
        ^ Printf.sprintf "<td>%s</td>" (Lfm_base.Intensity.to_string s.intensity)
    | None -> String.concat "" (List.init 5 (fun _ -> "<td class=z>–</td>"))
  in
  Printf.sprintf "<tr><td><a href=\"%s\">%s</a></td>%s%s%s</tr>" (esc url) (esc url)
    (count errors "e") (count warnings "w") cells

let overview ~output project (v : Verdict.t option) ~compiling =
  let pages = match project with D.Standalone p -> [ p ] | D.Site { pages; _ } -> pages in
  let f = findings project v in
  let count url k =
    match f with
    | `Assoc [ ("pages", `Assoc per); _ ] -> (
        match List.assoc_opt url per with
        | Some (`Assoc l) -> (
            match List.assoc_opt k l with Some (`List x) -> List.length x | _ -> 0)
        | _ -> 0)
    | _ -> 0
  in
  let esc s = Lfm_html.Html.escape_text s in
  let scores = match v with Some v -> v.scores | None -> [] in
  let rows =
    String.concat ""
      (List.map
         (fun (p : D.page) ->
           let url = if p.path = "/" then "/" else p.path ^ "/" in
           page_row ~url ~errors:(count url "errors") ~warnings:(count url "warnings")
             (List.find_opt (fun (s : Verdict.score) -> s.path = p.path) scores))
         pages)
  in
  let status =
    match v with
    | None -> "not compiled yet"
    | Some v ->
        Printf.sprintf "%d pages · %d errors · %d warnings · compiled in %.0f ms%s" v.pages
          (Verdict.errors v) (Verdict.warnings v) v.ms
          (if compiling then " · compiling…" else "")
  in
  Printf.sprintf
    {|<!doctype html><html lang=en><meta charset=utf-8><meta name=viewport content="width=device-width, initial-scale=1"><title>lfm dev</title><style>:root{color-scheme:light;background:#fff}body{font:15px/1.5 system-ui,sans-serif;max-width:860px;margin:40px auto;padding:0 16px;color:#18181b}table{border-collapse:collapse;width:100%%}td,th{padding:6px 10px;border-bottom:1px solid #e4e4e7;text-align:left}td.e{color:#b91c1c;font-weight:600}td.w{color:#a16207}td.z{color:#a1a1aa}h2{font-size:17px;margin-top:32px}li{margin:6px 0}.shots{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:8px;margin-top:8px}.shots img{width:100%%;display:block;border:1px solid #e4e4e7}.t{overflow-x:auto}</style><h1>lfm dev</h1><p>%s · <a href="/_dev/frames/">Frames</a></p><div class=t><table><tr><th>Page</th><th>Errors</th><th>Warnings</th><th>Performance</th><th>Accessibility</th><th>Best practices</th><th>SEO</th><th>Intensity</th></tr>%s</table></div>%s%s|}
    (esc status) rows
    (deliverables
       ~previews:(Lfm_compile.Build.preview_dir project)
       ~output
       ~distribution:(Lfm_compile.Build.distribution_dir project)
       ())
    Client.script

(* ── The server ── *)

type t = {
  mutable project : D.project;
  output : string;
  port : int;
  mutable verdict : Verdict.t option;
  mutable compiling : bool;
  mutable served : (string * string) list;  (** The pages as browsers last got them. *)
  mutable listeners : string Eio.Stream.t list;
}

let answer t (r : Http.request) =
  let path = Http.path_of r.target in
  let json j =
    Http.respond ~headers:[ ("Content-Type", "application/json") ] 200 (Json.to_string j)
  in
  if not (match r.host with Some h -> Http.local_host ~port:t.port h | None -> false) then
    Http.text 403 "lfm dev answers requests for 127.0.0.1 and localhost only."
  else if r.meth <> "GET" && r.meth <> "HEAD" then Http.text 405 "lfm dev serves GET and HEAD only."
  else if path = "/_dev" then Http.respond ~headers:[ ("Location", "/_dev/") ] 301 ""
  else if path = "/_dev/" then
    Http.respond
      ~headers:[ ("Content-Type", "text/html; charset=utf-8") ]
      200
      (overview ~output:t.output t.project t.verdict ~compiling:t.compiling)
  else if path = "/_dev/findings.json" then json (findings t.project t.verdict)
  else if String.starts_with ~prefix:distribution_prefix path then
    let n = String.length distribution_prefix in
    let rel = String.sub path n (String.length path - n) in
    match Http.resolve ~output:(Lfm_compile.Build.distribution_dir t.project) ("/" ^ rel) with
    | Http.File f ->
        Http.respond
          ~headers:[ ("Content-Type", Http.mime f) ]
          200
          (Option.value ~default:"" (Fs.read f))
    | Http.Redirect _ | Http.Missing -> Http.text 404 (path ^ " is not in the store packages.")
  else if String.starts_with ~prefix:preview_prefix path then
    let n = String.length preview_prefix in
    let rel = String.sub path n (String.length path - n) in
    match Http.resolve ~output:(Lfm_compile.Build.preview_dir t.project) ("/" ^ rel) with
    | Http.File f ->
        let body = Option.value ~default:"" (Fs.read f) in
        Http.respond
          ~headers:[ ("Content-Type", Http.mime f) ]
          200
          (if Filename.check_suffix f ".html" then Http.inject body Client.script else body)
    | Http.Redirect _ | Http.Missing -> Http.text 404 (path ^ " is not among the previews.")
  else if path = "/_dev/frames" then Http.respond ~headers:[ ("Location", "/_dev/frames/") ] 301 ""
  else if String.starts_with ~prefix:"/_dev/frames/" path then
    let page = String.sub path 12 (String.length path - 12) in
    let q = Http.query r.target in
    match
      ( Option.bind (List.assoc_opt "w" q) int_of_string_opt,
        Option.bind (List.assoc_opt "k" q) int_of_string_opt )
    with
    | Some width, None when List.assoc_opt "full" q = Some "1" -> (
        match Frames_view.full ~path:page ~width with
        | Some jpeg ->
            Http.respond
              ~headers:[ ("Content-Type", "image/jpeg"); ("Cache-Control", "no-store") ]
              200 jpeg
        | None -> Http.text 404 "No such image: open the page's frames first.")
    | Some width, Some k -> (
        match Frames_view.shot ~path:page ~width k with
        | Some jpeg ->
            Http.respond
              ~headers:[ ("Content-Type", "image/jpeg"); ("Cache-Control", "no-store") ]
              200 jpeg
        | None -> Http.text 404 "No such frame: open the page's frames first.")
    | _ -> (
        let html = Http.respond ~headers:[ ("Content-Type", "text/html; charset=utf-8") ] in
        let pages = List.map fst t.served in
        (* Painting takes a while on a long page: off the event loop, as compiles are. *)
        match
          Eio_unix.run_in_systhread (fun () -> Frames_view.view ~output:t.output ~pages page)
        with
        | Ok body -> html 200 (body ^ Client.script)
        | Error body -> html 404 (body ^ Client.script))
  else
    match Http.resolve ~output:t.output path with
    | Http.File f ->
        let body = Option.value ~default:"" (Fs.read f) in
        let mime = Http.mime f in
        let body =
          if String.starts_with ~prefix:"text/html" mime then Http.inject body Client.script
          else body
        in
        Http.respond ~headers:[ ("Content-Type", mime) ] 200 body
    | Http.Redirect p -> Http.respond ~headers:[ ("Location", p) ] 301 ""
    | Http.Missing when path = "/" -> Http.respond ~headers:[ ("Location", "/_dev/") ] 302 ""
    | Http.Missing -> Http.text 404 (path ^ " is not in the site's output.")

let write_head flow status headers =
  Eio.Flow.copy_string
    (Printf.sprintf "HTTP/1.1 %d %s\r\n%sConnection: close\r\n\r\n" status (Http.reason status)
       (String.concat "" (List.map (fun (k, v) -> k ^ ": " ^ v ^ "\r\n") headers)))
    flow

(* One connection: one request, answered, closed; /_dev/events stays open for the change stream. *)
let connection t flow =
  let r = Eio.Buf_read.of_flow ~max_size:65536 flow in
  let rec head acc = match Eio.Buf_read.line r with "" -> List.rev acc | l -> head (l :: acc) in
  match Http.parse_head (head []) with
  | None -> write_head flow 400 []
  | Some req
    when Http.path_of req.target = "/_dev/events"
         && match req.host with Some h -> Http.local_host ~port:t.port h | None -> false ->
      write_head flow 200 [ ("Content-Type", "text/event-stream"); ("Cache-Control", "no-store") ];
      let s = Eio.Stream.create 16 in
      t.listeners <- s :: t.listeners;
      Fun.protect
        ~finally:(fun () -> t.listeners <- List.filter (fun x -> x != s) t.listeners)
        (fun () ->
          Eio.Flow.copy_string ": lfm dev\n\n" flow;
          let rec loop () =
            Eio.Flow.copy_string (Eio.Stream.take s) flow;
            loop ()
          in
          loop ())
  | Some req ->
      let resp = answer t req in
      write_head flow resp.status
        (("Content-Length", string_of_int (String.length resp.body)) :: resp.headers);
      if req.meth <> "HEAD" then Eio.Flow.copy_string resp.body flow

let broadcast t (c : change) =
  let data =
    Json.to_string
      (`Assoc
         [
           ("reload", `List (List.map (fun p -> `String p) c.reload));
           ("css", `List (List.map (fun p -> `String p) c.css));
         ])
  in
  (* A browser that stopped reading keeps only the newest changes: its queue never blocks the others. *)
  List.iter
    (fun s ->
      if Eio.Stream.length s >= 16 then ignore (Eio.Stream.take_nonblocking s);
      Eio.Stream.add s ("data: " ^ data ^ "\n\n"))
    t.listeners

(* ── The terminal ── *)

let clock () =
  let tm = Unix.localtime (Unix.time ()) in
  Printf.sprintf "%02d:%02d:%02d" tm.tm_hour tm.tm_min tm.tm_sec

(* Paths and messages from the site, as one terminal line: nothing in them can steer the terminal,
   and a line break would throw off the pinned region's line count. *)
let shown s = String.map (fun c -> if c = '\n' then ' ' else c) (Lfm_tty.Tty.printable s)

let what_changed root paths =
  match
    List.map (fun p -> if Fs.is_under ~dir:root p then Fs.relative ~base:root p else p) paths
  with
  | [] -> "nothing"
  | [ one ] -> shown one
  | first :: rest -> Printf.sprintf "%s and %d more" (shown first) (List.length rest)

let line t ~root ~paths (c : change) (v : Verdict.t) =
  let result =
    match (c.reload, c.css) with
    | [], [] -> "no page changed"
    | r, css ->
        String.concat " · "
          (List.filter (( <> ) "")
             [
               (if r = [] then ""
                else
                  Printf.sprintf "%d page%s reloaded" (List.length r)
                    (if List.length r = 1 then "" else "s"));
               (if css = [] then "" else Printf.sprintf "css swapped on %d" (List.length css));
             ])
  in
  Printf.sprintf "%s  %s → %s · %d browser%s · %.0f ms%s" (clock ()) (what_changed root paths)
    result (List.length t.listeners)
    (if List.length t.listeners = 1 then "" else "s")
    v.ms
    (match Verdict.errors v with
    | 0 -> ""
    | n ->
        Printf.sprintf " · %d error%s (pages keep their last good version)" n
          (if n = 1 then "" else "s"))

(* ── The running server, for a second lfm dev ── *)

let running_file root = State.file root "dev.json"

let running root =
  match
    Option.bind (Fs.read (running_file root)) (fun s -> Result.to_option (Json.of_string s))
  with
  | Some (`Assoc l) -> (
      match (List.assoc_opt "url" l, List.assoc_opt "pid" l) with
      | Some (`String url), Some (`Int pid) when pid <> Unix.getpid () -> (
          match Unix.kill pid 0 with () -> Some url | exception Unix.Unix_error _ -> None)
      | _ -> None)
  | _ -> None

(* ── The loop ── *)

(* Events name real paths (/private/var, not /var): the root and what is skipped are compared so. *)
let real p = try Unix.realpath p with Unix.Unix_error _ -> p

let skipped project =
  let root = real (State.root project) and out = Lfm_compile.Build.output_dir project in
  let out = Filename.concat root (Filename.basename out) in
  [
    out;
    out ^ ".next";
    out ^ ".old";
    Filename.concat root ".git";
    Filename.concat root "node_modules";
    Filename.concat root "distribution";
    Filename.concat root "_distribution";
  ]

(* A change is to files: a folder's own event and a file gone again (an editor's temporary) are not
   worth naming. *)
let files paths =
  List.filter
    (fun p ->
      match Unix.stat p with
      | { st_kind = S_REG; _ } -> true
      | _ | (exception Unix.Unix_error _) -> false)
    paths

let listen ~sw net port =
  let at p = `Tcp (Eio.Net.Ipaddr.V4.loopback, p) in
  if port = 0 then Eio.Net.listen ~sw ~backlog:64 ~reuse_addr:true net (at 0)
  else
    (* The port asked for, else the next free one. *)
    let rec try_ p =
      match Eio.Net.listen ~sw ~backlog:64 ~reuse_addr:true net (at p) with
      | l -> l
      | exception (Eio.Io _ as e) -> if p < port + 20 then try_ (p + 1) else raise e
    in
    try_ port

type outcome = Served | Already of string | Failed of string

(* ── The terminal: what is open now, pinned below the log ── *)

(* Each error on a line of its own, then how many there are and where all of them are listed. *)
let pinned ~url caps root (v : Verdict.t) =
  let module T = Lfm_tty.Tty in
  let errors = List.filter (fun (d : Diagnostic.t) -> d.severity = Severity.Error) v.findings in
  let e = List.length errors and w = Verdict.warnings v in
  if e = 0 && w = 0 then []
  else
    let where (d : Diagnostic.t) =
      match d.location with
      | Some { file; at } -> (
          let f = if Fs.is_under ~dir:root file then Fs.relative ~base:root file else file in
          match at with Some p -> Printf.sprintf "%s:%d" f p.line | None -> f)
      | None -> ""
    in
    let plural = Human.plural in
    T.styled caps T.Dim (String.concat "" (List.init 40 (fun _ -> "\xe2\x94\x80")))
    :: List.map
         (fun (d : Diagnostic.t) ->
           String.concat "  "
             (List.filter (( <> ) "")
                [
                  T.styled caps T.Red "error";
                  Rule_id.to_string d.rule;
                  shown (where d);
                  shown d.message;
                ]))
         (List.filteri (fun i _ -> i < 5) errors)
    @ [
        String.concat " \xc2\xb7 "
          (List.filter (( <> ) "")
             [
               (if e > 5 then Printf.sprintf "+%d more" (e - 5) else "");
               (if e > 0 then plural e "error" else "");
               (if w > 0 then T.styled caps T.Yellow (plural w "warning") else "");
               T.styled caps T.Dim (url ^ "/_dev/ lists them");
             ]);
      ]

let run ?(par = Lfm_par.sequential) ?(port = 8080) ?(open_ = false) ~log project =
  let print = Lfm_tty.Log.line log in
  let problems url v = pinned ~url (Lfm_tty.Log.caps log) (real (State.root project)) v in
  let pin url v = Lfm_tty.Log.pin log (problems url v) in
  let root = State.root project in
  match running root with
  | Some url -> Already url
  | None -> (
      Eio_main.run @@ fun env ->
      Eio.Switch.run @@ fun sw ->
      match listen ~sw (Eio.Stdenv.net env) port with
      | exception Eio.Io (e, _) ->
          Failed (Fmt.str "cannot listen on 127.0.0.1:%d: %a" port Eio.Exn.pp_err e)
      | listening -> (
          let port = match Eio.Net.listening_addr listening with `Tcp (_, p) -> p | _ -> port in
          let url = Printf.sprintf "http://127.0.0.1:%d" port in
          let t =
            {
              project;
              output = Lfm_compile.Build.output_dir project;
              port;
              verdict = None;
              compiling = true;
              served = [];
              listeners = [];
            }
          in
          let cleanup () = try Sys.remove (running_file root) with Sys_error _ -> () in
          Fs.write_atomic (running_file root)
            (Json.to_string (`Assoc [ ("url", `String url); ("pid", `Int (Unix.getpid ())) ]));
          (* Interrupted as every lfm command is (section 7): 130 for Ctrl-C, 143 for SIGTERM. The
             lock is the system's and goes with the process. *)
          let stop code =
            Sys.Signal_handle
              (fun _ ->
                cleanup ();
                Unix._exit code)
          in
          Sys.set_signal Sys.sigint (stop 130);
          Sys.set_signal Sys.sigterm (stop 143);
          Fun.protect ~finally:cleanup @@ fun () ->
          let day () = int_of_float (Unix.gettimeofday () /. 86400.) in
          let last = ref (day ()) in
          let skip = skipped project in
          match Lfm_native.Watch.start ~root:(real root) ~skip with
          | Error e -> Failed ("cannot watch the site: " ^ e)
          | Ok w -> (
              Fun.protect ~finally:(fun () -> Lfm_native.Watch.stop w) @@ fun () ->
              let compile paths =
                let snapshot = Snapshot.events ~root ~skip paths in
                let after = ref None in
                let on_publish outputs = after := Some (published outputs) in
                Result.map
                  (fun (project, v) -> (project, v, !after))
                  (Lfm_agent.Service.live ~par ~snapshot ~on_publish root)
              in
              match compile [] with
              | Error why -> Failed ("cannot compile the site: " ^ why)
              | Ok (current, v, after) ->
                  Option.iter (fun project -> t.project <- project) current;
                  t.verdict <- Some v;
                  t.compiling <- false;
                  t.served <- (match after with None -> existing t.output | Some pages -> pages);
                  let pages =
                    match project with
                    | D.Standalone _ -> 1
                    | D.Site { pages; _ } -> List.length pages
                  in
                  print
                    (Printf.sprintf "lfm dev  %s  ·  %d page%s  ·  compiled in %.0f ms%s" url pages
                       (if pages = 1 then "" else "s")
                       v.ms
                       (match Verdict.errors v with
                       | 0 -> ""
                       | n -> Printf.sprintf "  ·  %d error%s" n (if n = 1 then "" else "s")));
                  pin url v;
                  (if open_ then
                     let opener = if Sys.file_exists "/usr/bin/open" then "open" else "xdg-open" in
                     try
                       ignore
                         (Unix.create_process opener [| opener; url |] Unix.stdin Unix.stdout
                            Unix.stderr)
                     with Unix.Unix_error _ -> ());
                  Eio.Fiber.fork_daemon ~sw (fun () ->
                      Eio.Net.run_server listening ~on_error:ignore (fun flow _ ->
                          try connection t flow with _ -> ()));
                  (* A comment line every few seconds: a browser gone (a reload, a closed tab) is noticed and
             dropped, so the count of browsers is the count of pages open. *)
                  Eio.Fiber.fork_daemon ~sw (fun () ->
                      let rec ping () =
                        Eio.Time.sleep (Eio.Stdenv.clock env) 5.;
                        List.iter
                          (fun s -> if Eio.Stream.length s < 16 then Eio.Stream.add s ": ping\n\n")
                          t.listeners;
                        ping ()
                      in
                      ping ());
                  (* Writes into the cache invalidate readers on the next save. They must
                     never schedule a compile of their own. *)
                  let state = Filename.concat (real root) ".lfm" in
                  let images = Filename.concat state "img" in
                  let pending = ref [] in
                  let rec loop () =
                    match
                      Eio_unix.run_in_systhread (fun () ->
                          (* Including timer slack and dispatch this coalesces saves for
                             about 16–20 ms on macOS. *)
                          Lfm_native.Watch.next ~quiet:0.012 ~timeout:1.0 w)
                    with
                    | Error e -> Failed ("the watch ended: " ^ e)
                    | Ok paths ->
                        let generated, paths = List.partition (Fs.is_under ~dir:state) paths in
                        pending :=
                          List.rev_append (List.filter (Fs.is_under ~dir:images) generated) !pending;
                        if
                          List.for_all (fun p -> Fs.temporary (Filename.basename p)) paths
                          && !last = day ()
                        then loop ()
                        else
                          let changes = List.rev_append paths !pending in
                          pending := [];
                          last := day ();
                          t.compiling <- true;
                          (* The site as it is now (a page added or removed since start included),
                           compiled off the event loop: pages, /_dev/ and the event stream keep
                           answering, and /_dev/ can show the compile running. *)
                          let result = Eio_unix.run_in_systhread (fun () -> compile changes) in
                          t.compiling <- false;
                          (match result with
                          | Error why -> print ("not compiled: " ^ why)
                          | Ok (current, v, after) ->
                              Option.iter (fun project -> t.project <- project) current;
                              t.verdict <- Some v;
                              let c =
                                match after with
                                | None -> { reload = []; css = [] }
                                | Some pages ->
                                    let c = diff t.served pages in
                                    t.served <- pages;
                                    c
                              in
                              broadcast t c;
                              Lfm_tty.Log.line log ~pin:(problems url v)
                                (line t ~root:(real root) ~paths:(files paths) c v));
                          loop ()
                  in
                  loop ())))

(* ── Tests ── *)

let%test "a change reloads the pages it changed, swaps stylesheets where only they changed" =
  let page css body = "<head>" ^ css ^ "</head><body>" ^ body ^ "</body>" in
  let before =
    [
      ("/", page {|<link rel=stylesheet href=/_assets/a-1.css>|} "home");
      ("/b/", page "<style>p{color:red}</style>" "b");
      ("/c/", page "" "c");
      ("/gone/", page "" "g");
    ]
  in
  let after =
    [
      ("/", page {|<link rel=stylesheet href=/_assets/a-2.css>|} "home");
      ("/b/", page "<style>p{color:blue}</style>" "b changed");
      ("/c/", page "" "c");
      ("/new/", page "" "n");
    ]
  in
  diff before after = { reload = [ "/b/"; "/gone/"; "/new/" ]; css = [ "/" ] }
  && diff after after = { reload = []; css = [] }

let%test "the pinned lines: each error with its place, then the counts and where all are listed" =
  let at file line = Some { Diagnostic.file; at = Some { line; column = 1 } } in
  let finding severity rule location message =
    { Diagnostic.rule = Rule_id.v rule; severity; location; message; fix = "f" }
  in
  let v findings =
    {
      Verdict.digest = "d";
      pages = 1;
      ms = 1.;
      findings;
      published = false;
      time = 0.;
      next = "";
      progress = "";
      unfinished = "";
      scores = [];
    }
  in
  let caps = Lfm_tty.Tty.plain in
  let lines =
    pinned ~url:"http://127.0.0.1:8080" caps "/site"
      (v
         [
           finding Severity.Error "html.syntax" (at "/site/pricing/page.html" 88)
             "A link holds a link.";
           finding Severity.Warning "copy.machine" (at "/site/page.html" 3) "Reads as generated.";
         ])
  in
  List.tl lines
  = [
      "error  html.syntax  pricing/page.html:88  A link holds a link.";
      "1 error \xc2\xb7 1 warning \xc2\xb7 http://127.0.0.1:8080/_dev/ lists them";
    ]
  && pinned ~url:"u" caps "/site" (v []) = []

let%test "the deliverables: each download page with its PDFs, each store package with its images" =
  Lfm_testkit.with_temp_dir "dev" @@ fun dir ->
  let put rel = Fs.write_atomic (Filename.concat dir rel) "x" in
  List.iter put
    [
      "out/k7m2/index.html";
      "out/k7m2/plan-a4.pdf";
      "out/index.html";
      "dist/plan/printable/plan-a4.pdf";
      "dist/plan/printable/listing-01.png";
      "dist/plan/printable/stores/etsy.md";
      "out/s9q4/budget-en.xlsx";
      "prev/plan/spreadsheet/en.html";
    ];
  let html =
    deliverables ~previews:(Filename.concat dir "prev") ~output:(Filename.concat dir "out")
      ~distribution:(Filename.concat dir "dist") ()
  in
  let has s = Text.contains html s in
  has {|<a href="/k7m2/">/k7m2/</a> · <a href="/k7m2/plan-a4.pdf">plan-a4.pdf</a>|}
  && has {|<a href="/_dev/distribution/plan/printable/plan-a4.pdf">|}
  && has {|<img src="/_dev/distribution/plan/printable/listing-01.png"|}
  && has {|<a href="/_dev/distribution/plan/printable/stores/etsy.md">etsy.md</a>|}
  && has {|<a href="/s9q4/">/s9q4/</a> · <a href="/s9q4/budget-en.xlsx">budget-en.xlsx</a>|}
  && has {|<a href="/_dev/preview/plan/spreadsheet/en.html">en</a>|}
  && deliverables ~output:(Filename.concat dir "out/none") ~distribution:(Filename.concat dir "no")
       ()
     = ""

let%test
    "a page's row: its counts, the four Lighthouse scores coloured as Lighthouse does, its \
     intensity" =
  let s =
    {
      Verdict.path = "/pricing";
      intensity = Lfm_base.Intensity.Balanced;
      performance = Some 97;
      accessibility = Some 72;
      best_practices = Some 40;
      seo = None;
    }
  in
  page_row ~url:"/pricing/" ~errors:1 ~warnings:0 (Some s)
  = {|<tr><td><a href="/pricing/">/pricing/</a></td><td class=e>1</td><td class=z>0</td><td>97</td><td class=w>72</td><td class=e>40</td><td class=z>–</td><td>balanced</td></tr>|}
  && Text.contains
       (page_row ~url:"/" ~errors:0 ~warnings:2 None)
       {|<td class=w>2</td><td class=z>–</td>|}
