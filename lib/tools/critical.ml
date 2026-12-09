(* lfm tools critical (rewrite/tools.md): the rules a page's first screen needs at phone, tablet and
   desktop width, verified by laying the page out again with only them. The CSS on stdout, or with
   --inline the page itself, changed only where its head links its stylesheets. *)
open Lfm_base
module F = Lfm_compile.Foreign
module S = Lfm_native.Style

(* ── The page's own bytes, changed only where they must be ── *)

let lower = String.lowercase_ascii

(* Where the head ends in the bytes: </head>, else the body's start, else the end. *)
let head_end html =
  let l = lower html in
  match Text.find l "</head" with
  | Some k -> k
  | None -> ( match Text.find l "<body" with Some k -> k | None -> String.length html)

(* The attributes of a start tag's text (after its name, before its ">"): names lowercased, values
   unquoted, entity-free values as written. *)
let attributes s =
  let n = String.length s in
  let i = ref 0 and out = ref [] in
  let space c = c = ' ' || c = '\t' || c = '\n' || c = '\r' || c = '\012' || c = '/' in
  while !i < n do
    while !i < n && space s.[!i] do
      incr i
    done;
    let start = !i in
    while !i < n && (not (space s.[!i])) && s.[!i] <> '=' && s.[!i] <> '>' do
      incr i
    done;
    let name = lower (String.sub s start (!i - start)) in
    while !i < n && (s.[!i] = ' ' || s.[!i] = '\t' || s.[!i] = '\n' || s.[!i] = '\r') do
      incr i
    done;
    if !i < n && s.[!i] = '=' then begin
      incr i;
      while !i < n && (s.[!i] = ' ' || s.[!i] = '\t' || s.[!i] = '\n' || s.[!i] = '\r') do
        incr i
      done;
      let v =
        if !i < n && (s.[!i] = '"' || s.[!i] = '\'') then begin
          let q = s.[!i] in
          let j = match String.index_from_opt s (!i + 1) q with Some j -> j | None -> n in
          let v = String.sub s (!i + 1) (max 0 (j - !i - 1)) in
          i := min n (j + 1);
          v
        end
        else begin
          (* An unquoted value runs to white space or the tag's end: a "/" is part of it. *)
          let ws c = c = ' ' || c = '\t' || c = '\n' || c = '\r' || c = '\012' in
          let j = ref !i in
          while !j < n && not (ws s.[!j] || s.[!j] = '>') do
            incr j
          done;
          let v = String.sub s !i (!j - !i) in
          i := !j;
          v
        end
      in
      if name <> "" then out := (name, Some (Lfm_html.Html.unescape v)) :: !out
    end
    else if name <> "" then out := (name, None) :: !out;
    if !i < n && s.[!i] = '>' then i := n
  done;
  List.rev !out

(* Each <link> start tag of the head, with its byte span, outside comments and raw text. *)
let head_links html =
  let stop = head_end html in
  let l = lower html in
  let rec go k acc =
    if k >= stop then List.rev acc
    else
      match String.index_from_opt html k '<' with
      | None -> List.rev acc
      | Some i when i >= stop -> List.rev acc
      | Some i ->
          let at p =
            i + String.length p <= String.length l && String.sub l i (String.length p) = p
          in
          if at "<!--" then
            match Text.find ~from:(i + 4) html "-->" with
            | Some j -> go (j + 3) acc
            | None -> List.rev acc
          else if at "<script" || at "<style" || at "<noscript" || at "<template" then
            let name =
              if at "<script" then "script"
              else if at "<style" then "style"
              else if at "<noscript" then "noscript"
              else "template"
            in
            match Text.find ~from:(i + 1) l ("</" ^ name) with
            | Some j -> go (j + 2) acc
            | None -> List.rev acc
          else if
            at "<link"
            && i + 5 < String.length html
            && List.mem html.[i + 5] [ ' '; '\t'; '\n'; '\r'; '/'; '>' ]
          then
            match String.index_from_opt html i '>' with
            | Some j ->
                go (j + 1) ((i, j + 1, attributes (String.sub html (i + 5) (j - i - 5))) :: acc)
            | None -> List.rev acc
          else go (i + 1) acc
  in
  go 0 []

let quote v =
  "\"" ^ Text.replace_all (Text.replace_all v ~sub:"&" ~by:"&amp;") ~sub:"\"" ~by:"&quot;" ^ "\""

let tag attrs =
  "<link"
  ^ String.concat ""
      (List.map
         (fun (k, v) -> match v with Some v -> " " ^ k ^ "=" ^ quote v | None -> " " ^ k)
         attrs)
  ^ ">"

(* The page with the critical rules before its first split stylesheet, each split stylesheet loaded
   without blocking, and for readers without scripts as it was. Everything else byte for byte. *)
let inline ~base ~sheets css html =
  let resolve h = match Href.parse ~base h with Ok u -> Some (Href.href u) | Error _ -> None in
  let split =
    List.filter
      (fun (_, _, attrs) ->
        match List.assoc_opt "href" attrs with
        | Some (Some h) -> (
            List.mem "stylesheet"
              (String.split_on_char ' '
                 (lower (Option.value ~default:"" (Option.join (List.assoc_opt "rel" attrs)))))
            && match resolve h with Some u -> List.mem u sheets | None -> false)
        | _ -> false)
      (head_links html)
  in
  let b = Buffer.create (String.length html + String.length css + 256) in
  let pos = ref 0 and first = ref true in
  List.iter
    (fun (i, j, attrs) ->
      Buffer.add_string b (String.sub html !pos (i - !pos));
      if !first then begin
        first := false;
        Buffer.add_string b
          ("<style>" ^ Lfm_compile.Assets.safe_inline ~tag:"style" css ^ "</style>")
      end;
      let async =
        List.filter (fun (k, _) -> k <> "media" && k <> "onload") attrs
        @ [ ("media", Some "print"); ("onload", Some Lfm_compile.Critical_css.onload) ]
      in
      Buffer.add_string b (tag async);
      Buffer.add_string b ("<noscript>" ^ String.sub html i (j - i) ^ "</noscript>");
      pos := j)
    split;
  Buffer.add_string b (String.sub html !pos (String.length html - !pos));
  (Buffer.contents b, List.length split)

(* A stylesheet --css names, linked at the end of the head as the page would link it. *)
let add_link ~href html =
  let k = head_end html in
  String.sub html 0 k ^ "<link rel=\"stylesheet\" href=" ^ quote href ^ ">"
  ^ String.sub html k (String.length html - k)

(* ── The tool ── *)

let kb n =
  if n < 1024 then Printf.sprintf "%d B" n else Printf.sprintf "%.1f KB" (Float.of_int n /. 1024.)

type split = { css : string; html : string option; whole : int; sheets : int }

type page_result =
  | Split of split
  | Unblocked of string (* nothing blocks its first paint already: why, for the summary *)
  | Unsplit of string (* why it could not be split, as a finding's message *)

let fail_finding message =
  Rule.report Tool_rules.critical message
    ~fix:
      "Give the page's first screen a layout of its own: the sizes it depends on set by its own \
       elements' rules, not by rules for content further down."

let href_of_served (p : F.page) =
  match Href.parse p.served with
  | Ok h -> h
  | Error _ -> Result.get_ok (Href.parse "https://lfm.invalid/")

let run ~par ?origin ?base ?(css = []) ?(inline_out = false) ?out input =
  let t0 = Unix.gettimeofday () in
  match Input.pages ?origin ?base input with
  | Error ds ->
      Tool.failed ~pipes:true "tools critical" ds
        ~next:"give lfm tools critical a page, a folder, a URL or -"
  | Ok (site, notes) -> (
      (* --css: each stylesheet read (a file or a URL), served where the page links it. *)
      let extra, extra_errors =
        List.fold_left
          (fun (ok, bad) arg ->
            let body =
              if Input.is_url arg then
                match Lfm_compile.Inspect.with_io (fun io -> Lfm_net.Http.get io [ arg ]) with
                | [ { body = Ok b; status; _ } ] when status >= 200 && status < 300 -> Ok b
                | [ { body = Error e; _ } ] -> Error e
                | [ { status; _ } ] -> Error (Printf.sprintf "HTTP %d" status)
                | _ -> Error "no answer"
              else match Fs.read arg with Some b -> Ok b | None -> Error "it cannot be read"
            in
            match body with
            | Ok b -> (ok @ [ (arg, b) ], bad)
            | Error e ->
                ( ok,
                  bad
                  @ [
                      Rule.report Tool_rules.input
                        (Printf.sprintf "--css %s did not load: %s." arg e)
                        ~fix:"Name a stylesheet file or URL that exists.";
                    ] ))
          ([], []) css
      in
      if extra_errors <> [] then
        Tool.failed ~pipes:true "tools critical" extra_errors ~next:"fix --css and run it again"
      else
        (* How the page links an extra stylesheet: a URL as it is; a file by its path from the
           page's folder, as the page would link it. *)
        let href_of (p : F.page) arg =
          if Input.is_url arg then arg
          else
            let page_dir =
              if input <> "-" && Sys.file_exists input && not (Sys.is_directory input) then
                Filename.dirname (Fs.absolute input)
              else if Sys.file_exists input && Sys.is_directory input then
                Filename.dirname (Filename.concat (Fs.absolute input) p.file)
              else
                match base with
                | Some d when (not (Input.is_url d)) && Sys.file_exists d -> Fs.absolute d
                | _ -> Sys.getcwd ()
            in
            Fs.relative ~base:page_dir (Fs.absolute arg)
        in
        let absolute (p : F.page) h =
          match Href.parse ~base:(href_of_served p) h with Ok u -> Href.href u | Error _ -> h
        in
        let pages =
          List.map
            (fun (p : F.page) ->
              {
                p with
                bytes =
                  List.fold_left
                    (fun html (arg, _) -> add_link ~href:(href_of p arg) html)
                    p.bytes extra;
              })
            site.pages
        in
        let extra_files =
          List.concat_map
            (fun (p : F.page) -> List.map (fun (arg, b) -> (absolute p (href_of p arg), b)) extra)
            site.pages
        in
        let file u =
          match List.assoc_opt u extra_files with Some b -> Some b | None -> site.file u
        in
        let styles =
          site.styles
          @ List.map (fun (u, data) -> { S.url = u; data }) (List.sort_uniq compare extra_files)
        in
        let parsed =
          match
            Lfm_native.Html5.parse
              (List.map
                 (fun (p : F.page) ->
                   (p, { Lfm_native.Html5.bytes = p.bytes; charset = p.charset }))
                 pages)
          with
          | Ok l ->
              List.filter_map (fun (p, r) -> match r with Ok d -> Some (p, d) | Error _ -> None) l
          | Error _ -> []
        in
        (* Each page's blocking stylesheets that loaded; the ones that did not keep blocking. *)
        let inputs =
          List.map
            (fun ((p : F.page), (d : Lfm_native.Html5.doc)) ->
              let base_h = href_of_served p in
              let all =
                Lfm_compile.Critical_css.blocking ~base:base_h ~local:(fun _ -> true) d.nodes
              in
              let sheets = List.filter (fun u -> file u <> None) all in
              (p, d, sheets, List.filter (fun u -> file u = None) all))
            parsed
        in
        let styled =
          match
            S.compute ~par ~split_any:true
              ~files:
                (F.previews ~shipped:site.shipped styles
                   (List.map (fun (p, d, _, _) -> (p, d)) inputs))
              ~paths:site.paths ~props:[ "display" ]
              (List.filter_map
                 (fun ((p : F.page), _, sheets, _) ->
                   if sheets = [] then None
                   else Some (p.file, { S.html = p.bytes; base = p.served; sheets }))
                 inputs)
          with
          | Ok l -> Ok l
          | Error e -> Error e
        in
        match styled with
        | Error e ->
            Tool.failed ~pipes:true "tools critical"
              [
                Rule.report Lfm_compile.Compile_rules.engine ("The style engine failed: " ^ e)
                  ~fix:"Report this to lfm with the page.";
              ]
              ~next:"report it to lfm"
        | Ok styled ->
            let results =
              List.map
                (fun ((p : F.page), _, sheets, unloaded) ->
                  let whole =
                    List.fold_left
                      (fun n u -> n + match file u with Some b -> String.length b | None -> 0)
                      0 sheets
                  in
                  let result =
                    match (sheets, unloaded, List.assoc_opt p.file styled) with
                    | [], [], _ ->
                        (* Stylesheets loaded without blocking already (as lfm builds them, or a
                           preload switched to a stylesheet), or none at all. *)
                        let async =
                          List.exists
                            (fun (_, _, attrs) ->
                              let get k = Option.join (List.assoc_opt k attrs) in
                              let rel =
                                String.split_on_char ' '
                                  (lower (Option.value ~default:"" (get "rel")))
                              in
                              List.mem "stylesheet" rel
                              && get "media" <> None
                              && not
                                   (List.mem
                                      (lower (Option.value ~default:"" (get "media")))
                                      [ "all"; "screen" ])
                              || (List.mem "preload" rel && get "as" = Some "style"))
                            (head_links p.bytes)
                        in
                        Unblocked
                          (if async then "loads its stylesheets without blocking already"
                           else "links no stylesheet: its CSS is in the page already")
                    | [], u :: _, _ -> Unsplit (Printf.sprintf "links %s, which did not load" u)
                    | _, _, Some (Error e) -> Unsplit ("could not be styled: " ^ e)
                    | _, _, None -> Unsplit "could not be styled"
                    | _, _, Some (Ok d) -> (
                        match S.critical d with
                        | Some (S.Split css) ->
                            let html =
                              if inline_out then
                                Some (fst (inline ~base:(href_of_served p) ~sheets css p.bytes))
                              else None
                            in
                            Split { css; html; whole; sheets = List.length sheets }
                        | Some (S.Kept why) -> Unsplit ("cannot drop its stylesheets: " ^ why)
                        | Some (S.Failed why) -> Unsplit ("could not be split: " ^ why)
                        | None -> Unsplit "could not be split")
                  in
                  (p, result, unloaded))
                inputs
            in
            let single = match results with [ _ ] -> true | _ -> false in
            let name (p : F.page) =
              if input = "-" then "stdin"
              else if Input.is_url input then p.served
              else if single then Human.relative input
              else p.file
            in
            (* A page where nothing blocks the first paint has what the tool is for: a note. A page
               that blocks and could not be split is an error. *)
            let findings =
              List.filter_map
                (fun ((p : F.page), r, _) ->
                  match r with
                  | Unsplit why -> Some (fail_finding (Printf.sprintf "%s %s." (name p) why))
                  | _ -> None)
                results
            in
            let unblocked =
              List.filter_map
                (fun ((p : F.page), r, _) ->
                  match r with Unblocked why -> Some (p, why) | _ -> None)
                results
            in
            let split =
              List.filter_map
                (fun (p, r, _) -> match r with Split x -> Some (p, x) | _ -> None)
                results
            in
            (* Where each result goes: one page's to stdout or the -o file; several pages' into the
               -o folder, by their own paths. *)
            let ext_for = if inline_out then ".html" else ".css" in
            let payload, place_errors =
              match (split, out) with
              | [], _ when single && inline_out && unblocked <> [] -> (
                  let html = (fst (List.hd unblocked)).bytes in
                  match out with
                  | None | Some "-" -> (Tool.Text html, [])
                  | Some f -> (Tool.Files [ (f, html) ], []))
              | [], _ -> (Tool.Nothing, [])
              | [ (_, x) ], _ when single -> (
                  let text = match x.html with Some h -> h | None -> x.css ^ "\n" in
                  match out with
                  | None | Some "-" -> (Tool.Text text, [])
                  | Some f when Sys.file_exists f && Sys.is_directory f ->
                      let n =
                        if input = "-" || Input.is_url input then "index" ^ ext_for
                        else if inline_out then Filename.basename input
                        else Filename.remove_extension (Filename.basename input) ^ ".critical.css"
                      in
                      (Tool.Files [ (Filename.concat f n, text) ], [])
                  | Some f -> (Tool.Files [ (f, text) ], []))
              | _, None | _, Some "-" ->
                  ( Tool.Nothing,
                    [
                      Rule.report Tool_rules.output
                        (Printf.sprintf "%d pages each have their own %s." (List.length results)
                           (if inline_out then "page" else "critical CSS"))
                        ~fix:
                          (Printf.sprintf "Add -o <folder>: %s"
                             (if inline_out then
                                "the pages are written there by their paths (the input folder \
                                 itself rewrites them in place)."
                              else "each page's CSS is written there as <page>.critical.css."));
                    ] )
              | _, Some dir ->
                  ( Tool.Files
                      (List.map
                         (fun ((p : F.page), x) ->
                           match x.html with
                           | Some h -> (Filename.concat dir p.file, h)
                           | None ->
                               ( Filename.concat dir
                                   (Filename.remove_extension p.file ^ ".critical.css"),
                                 x.css ^ "\n" ))
                         split),
                    [] )
            in
            let body =
              List.map
                (fun ((p : F.page), x) ->
                  Printf.sprintf "%s%s of %s (%.0f %%) · verified at 390, 768 and 1440 px%s"
                    (if single then "" else name p ^ "  ")
                    (kb (String.length x.css))
                    (kb x.whole)
                    (100. *. Float.of_int (String.length x.css) /. Float.of_int (max 1 x.whole))
                    (if inline_out then
                       Printf.sprintf " · %d stylesheet%s loaded without blocking" x.sheets
                         (if x.sheets = 1 then "" else "s")
                     else ""))
                split
              @ List.concat_map
                  (fun ((p : F.page), r, unloaded) ->
                    match (r, unloaded) with
                    | Split _, u :: rest ->
                        [
                          Printf.sprintf "%s%s did not load%s and keeps blocking"
                            (if single then "" else name p ^ "  ")
                            u
                            (if rest = [] then ""
                             else Printf.sprintf " (and %d more)" (List.length rest));
                        ]
                    | _ -> [])
                  results
              @ List.filter_map
                  (fun ((_ : F.page), x) ->
                    if x.whole > 0 && String.length x.css * 10 >= x.whole * 9 then
                      Some
                        "the first screen needs nearly all of the CSS: inlining it gains little \
                         over the stylesheet"
                    else None)
                  (match split with [ s ] -> [ s ] | _ -> [])
              @ (match unblocked with
                | [] -> []
                | [ (_, why) ] when single ->
                    [
                      Printf.sprintf "nothing blocks the first paint: the page %s%s" why
                        (if inline_out then ", so it is given as it is" else "");
                    ]
                | [ (p, why) ] -> [ Printf.sprintf "%s %s, and is left as it is" (name p) why ]
                | (p, _) :: rest ->
                    [
                      Printf.sprintf
                        "%s and %d more pages block nothing already, and are left as they are"
                        (name p) (List.length rest);
                    ])
              @ List.filter_map
                  (fun ((_ : F.page), x) ->
                    if String.length x.css > 50 * 1024 then
                      Some
                        (Printf.sprintf
                           "%s inline makes every page's HTML that much heavier: the first screen \
                            matches rules meant for most of the site; a stylesheet split by page \
                            would shrink it"
                           (kb (String.length x.css)))
                    else None)
                  (match split with [ s ] -> [ s ] | _ -> [])
              @ notes
            in
            let headline =
              Printf.sprintf "critical CSS of %s in %.0f ms"
                (if single then match results with [ (p, _, _) ] -> name p | _ -> input
                 else Printf.sprintf "%d pages, %d split" (List.length results) (List.length split))
                ((Unix.gettimeofday () -. t0) *. 1000.)
            in
            let next =
              if place_errors <> [] then "add -o <folder> and run it again"
              else if split = [] && findings = [] then
                "nothing to do: the first paint waits for no stylesheet"
              else if split = [] then "nothing was written: the finding above says why"
              else if inline_out then
                "deploy the page; its first screen paints before the stylesheet arrives"
              else
                "put the CSS in a <style> in the head, and load the stylesheet without blocking \
                 (or use --inline)"
            in
            Tool.make ~pipes:true ~body ~payload
              (Report.make "tools critical" ~headline ~findings:(findings @ place_errors)
                 ~data:
                   [
                     ( "pages",
                       `List
                         (List.map
                            (fun ((p : F.page), r, _) ->
                              `Assoc
                                ([ ("page", `String (name p)) ]
                                @
                                match r with
                                | Split x ->
                                    [
                                      ("critical", `Int (String.length x.css));
                                      ("stylesheets", `Int x.whole);
                                      ("verified", `Bool true);
                                    ]
                                | Unblocked why ->
                                    [ ("blocking", `Bool false); ("why", `String why) ]
                                | Unsplit why -> [ ("verified", `Bool false); ("why", `String why) ]
                                ))
                            results) );
                   ]
                 ~next))

(* ── Tests ── *)

let%test "attributes as browsers read them: quoted, unquoted with slashes, boolean, any case" =
  attributes " rel=stylesheet href=./css/a.css MEDIA='all' disabled data-x=\"a&amp;b\" /"
  = [
      ("rel", Some "stylesheet");
      ("href", Some "./css/a.css");
      ("media", Some "all");
      ("disabled", None);
      ("data-x", Some "a&b");
    ]

let%test "the head's links, never those in comments, scripts or noscript" =
  let html =
    "<html><head><!-- <link rel=stylesheet href=c.css> --><script>'<link rel=stylesheet \
     href=s.css>'</script><noscript><link rel=stylesheet href=n.css></noscript><link \
     rel=stylesheet href=a.css></head><body><link rel=stylesheet href=b.css>"
  in
  List.map (fun (_, _, a) -> Option.join (List.assoc_opt "href" a)) (head_links html)
  = [ Some "a.css" ]

let%test
    "inline: the style before the first split link, each split link async with a noscript, every \
     other byte as written" =
  let html =
    "<!doctype html>\n\
     <html><head>\n\
    \  <meta charset=utf-8>\n\
    \  <link rel=stylesheet href=./a.css>\n\
    \  <link rel=stylesheet href=print.css media=print>\n\
     </head>\n\
     <body><p class=x>Hi</p></body></html>\n"
  in
  let base = Result.get_ok (Href.parse "https://x.dev/p/") in
  let out, n = inline ~base ~sheets:[ "https://x.dev/p/a.css" ] "p{color:red}" html in
  n = 1
  && out
     = "<!doctype html>\n\
        <html><head>\n\
       \  <meta charset=utf-8>\n\
       \  <style>p{color:red}</style><link rel=\"stylesheet\" href=\"./a.css\" media=\"print\" \
        onload=\"this.media='all'\"><noscript><link rel=stylesheet href=./a.css></noscript>\n\
       \  <link rel=stylesheet href=print.css media=print>\n\
        </head>\n\
        <body><p class=x>Hi</p></body></html>\n"

let%test
    "a page split end to end: the first screen's rules, its hidden parts and the skip link before \
     it, rebased; the rest out [budget 400ms: a page styled twice]" =
  Lfm_testkit.with_temp_dir "lfm-tools-critical" (fun dir ->
      let write f s =
        Fs.mkdir_p (Filename.dirname (Filename.concat dir f));
        Out_channel.with_open_bin (Filename.concat dir f) (fun oc -> output_string oc s)
      in
      write "css/site.css"
        ".skip{position:absolute;top:-4rem}.hero{height:300px;background:#123}.icon \
         span{display:none}@font-face{font-family:X;src:url(../fonts/x.woff2)}.hero h1{font:700 \
         32px X,sans-serif}.far{color:red}.footer{padding:80px}";
      write "index.html"
        ("<!doctype html><html lang=en><head><meta charset=utf-8><meta name=viewport \
          content=\"width=device-width\"><title>T</title><link rel=stylesheet \
          href=css/site.css></head><body><a class=skip href=#m>Skip</a><div class=hero><h1>Title \
          <span class=icon><span>x</span></span></h1></div>"
        ^ String.concat "" (List.init 40 (fun _ -> "<p>text</p>"))
        ^ "<p class=far>far</p><div class=footer>f</div></body></html>");
      let t = run ~par:Lfm_par.sequential (Filename.concat dir "index.html") in
      match t.payload with
      | Tool.Text css ->
          Text.contains css ".skip{"
          && Text.contains css ".icon span{display:none}"
          && Text.contains css ".hero{"
          && Text.contains css "url(\"fonts/x.woff2\")"
          && (not (Text.contains css ".far"))
          && not (Text.contains css ".footer")
      | _ -> false)
