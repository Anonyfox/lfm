module V = Lfm_tmpl.Value
module T = Lfm_tmpl
open Lfm_base

type art = Drawn | Owner | Licensed | Generated | No_art
type look = { families : string list; colors : Lfm_palette.Color.t list; art : art option }

type input = {
  dir : string;
  config : Lfm_site.Config.t option;
  page : V.t;
  site : V.t;
  site_shape : T.Check.shape;
  components : T.Component.t list;
  lang : string;
  title : string;
  seller : string option;
  rules : Lfm_base.Json.t option;
  look : look option;
  pictured : bool;
  copy : Lfm_check.Page.copy;
}

type page = { number : int; part : string option; cut : bool; at : Html.at }
type edition = { edition : Edition.t; document : Html.node list; pages : page list }

type t = {
  name : string;
  version : string option;
  editions : edition list;
  calls : string list option;
  findings : Diagnostic.t list;
}

let file = "printable.html"
let folder dir = Filename.concat (Filename.concat dir "deliverables") "printable"
let safe_mm = 6.35

(* What a template may make before it is stopped: it cannot be interrupted from outside. *)
let max_bytes = 64 * 1024 * 1024
let max_seconds = 10.
let mm f = Json.shortest_float f ^ "mm"

let base_css (e : Edition.t) =
  let w = mm e.paper.width and h = mm e.paper.height in
  String.concat "\n"
    [
      Printf.sprintf "@page { size: %s %s; margin: 0 }" w h;
      Printf.sprintf ":root { --paper-width: %s; --paper-height: %s; --safe: %s }" w h (mm safe_mm);
      "*, *::before, *::after { box-sizing: border-box }";
      "html, body { margin: 0; padding: 0 }";
      "body { print-color-adjust: exact }";
      "body > section { position: relative; width: var(--paper-width); height: \
       var(--paper-height); padding: var(--safe); overflow: hidden; break-after: page }";
      "body > section:last-child { break-after: auto }";
      "a { color: inherit; text-decoration: none }";
    ]

(* ── Data: data/*.json as data.<name> ── *)

let rec of_json (j : Json_src.t) : V.t =
  match j.value with
  | Null -> V.None_
  | Bool b -> V.Bool b
  | Int i -> V.Int i
  | Float f -> V.Float f
  | String s -> V.Str s
  | Array l -> V.List (List.map of_json l)
  | Object l -> V.Map (List.map (fun ((k : Json_src.key), v) -> (k.name, of_json v)) l)

let identifier n =
  n <> ""
  && (match n.[0] with 'a' .. 'z' | 'A' .. 'Z' -> true | _ -> false)
  && String.for_all (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false) n

let load_data dir =
  let data = Filename.concat dir "data" in
  let names =
    match Sys.readdir data with
    | a ->
        List.sort compare (List.filter (fun f -> Filename.check_suffix f ".json") (Array.to_list a))
    | exception Sys_error _ -> []
  in
  List.fold_left
    (fun (vals, errs) f ->
      let path = Filename.concat data f in
      let stem = Filename.chop_suffix f ".json" in
      if not (identifier stem) then
        ( vals,
          Rule.at Printable_rules.data path
            (Printf.sprintf "data/%s cannot be read as data.%s." f stem)
            ~fix:
              "Name it with letters, digits and _, starting with a letter: data/temperatures.json."
          :: errs )
      else
        match Fs.read path with
        | None -> (vals, errs)
        | Some text -> (
            match Json_src.parse ~file:path text with
            | Ok j -> (vals @ [ (stem, of_json j) ], errs)
            | Error ds ->
                ( vals,
                  List.map
                    (fun (d : Diagnostic.t) ->
                      Rule.report Printable_rules.data ?at:d.location d.message ~fix:d.fix)
                    ds
                  @ errs )))
    ([], []) names
  |> fun (v, e) -> (V.Map v, List.rev e)

(* ── Pages: the top-level sections, through component output ── *)

let attr name = function
  | Html.Element { attrs; _ } -> (
      match List.assoc_opt name attrs with
      | Some (Some v) -> Some (Html.unescape v)
      | Some None -> Some ""
      | None -> None)
  | _ -> None

let classes n = match attr "class" n with Some c -> String.split_on_char ' ' c | None -> []
let has_class c n = List.mem c (classes n)
let at_of = function Html.Element { at; _ } -> at | _ -> Html.nowhere

(* The pages, in order, and what stands outside them. *)
let rec top acc stray = function
  | [] -> (acc, stray)
  | (Html.Element { name = "section"; _ } as n) :: rest -> top (n :: acc) stray rest
  | Html.Origin (_, kids) :: rest ->
      let acc, stray = top acc stray kids in
      top acc stray rest
  | Html.Text t :: rest when String.trim (Html.unescape t) = "" -> top acc stray rest
  | Html.Comment _ :: rest -> top acc stray rest
  | n :: rest -> top acc (n :: stray) rest

let rec iter f n =
  f n;
  match n with
  | Html.Element { children; _ } | Html.Origin (_, children) -> List.iter (iter f) children
  | _ -> ()

let rec map f n =
  match n with
  | Html.Element { children; _ } -> f (Html.with_children n (List.map (map f) children))
  | Html.Origin (o, kids) -> Html.origin o (List.map (map f) kids)
  | n -> n

let located rule file (at : Html.at) message ~fix =
  if at.file = "" then Rule.at rule file message ~fix
  else Rule.at rule at.file ~line:at.line message ~fix

(* Numbers filled in, and every reference checked: the findings of one edition. *)
let number ~file nodes =
  let sections, stray = top [] [] nodes in
  let sections = List.rev sections and stray = List.rev stray in
  let found = ref [] in
  let report d = found := d :: !found in
  (match stray with
  | [] -> ()
  | n :: _ ->
      report
        (located Printable_rules.pages file (at_of n)
           (match n with
           | Html.Element { name; _ } -> Printf.sprintf "<%s> stands outside a page." name
           | _ -> "Text stands outside a page.")
           ~fix:"Every top-level <section> is a page: move it into one, or remove it."));
  if sections = [] then
    report
      (Rule.at Printable_rules.pages file "This edition has no pages."
         ~fix:"Write each page as a top-level <section>.");
  (* Ids by page, each once, judged as on pages. *)
  let ids = Lfm_check.Ids.seen () in
  let page_of_id = Hashtbl.create 64 in
  List.iteri
    (fun i s ->
      iter
        (fun n ->
          match attr "id" n with
          | Some id -> (
              match Lfm_check.Ids.add ids id with
              | Some (message, fix) ->
                  report (located Printable_rules.refs file (at_of n) message ~fix)
              | None -> Hashtbl.replace page_of_id id (i + 1))
          | None -> ())
        s)
    sections;
  let count = List.length sections in
  let target n =
    match (attr "data-ref" n, attr "href" n) with
    | Some r, _ -> Some r
    | None, Some h when String.starts_with ~prefix:"#" h ->
        Some (String.sub h 1 (String.length h - 1))
    | _ -> None
  in
  let missing n id =
    report
      (located Printable_rules.refs file (at_of n)
         (Printf.sprintf "Nothing has the id %s." (Text.quote id))
         ~fix:(Printf.sprintf "Give the target id=\"%s\", or fix the reference." id))
  in
  (* Parts: a page whose data-part differs from the part before starts one; the same name again
     continues it, so a loop may mark every page. *)
  let starts =
    let prev = ref None in
    List.map
      (fun s ->
        match attr "data-part" s with
        | Some p when String.trim p <> "" && Some (String.trim p) <> !prev ->
            prev := Some (String.trim p);
            Some (String.trim p)
        | _ -> None)
      sections
  in
  let parts = List.length (List.filter Option.is_some starts) in
  let starts = Array.of_list starts in
  let pages =
    List.mapi
      (fun i s ->
        let s =
          map
            (fun n ->
              (match (n, attr "href" n) with
              | Html.Element { name = "a"; _ }, Some h
                when String.length h > 1
                     && h.[0] = '#'
                     && not (Lfm_check.Ids.has ids (String.sub h 1 (String.length h - 1))) ->
                  if not (has_class "page-ref" n) then
                    missing n (String.sub h 1 (String.length h - 1))
              | _ -> ());
              let text t = Html.with_children n [ Html.escaped t ] in
              if has_class "page-number" n then text (string_of_int (i + 1))
              else if has_class "page-count" n then text (string_of_int count)
              else if has_class "part-count" n then text (string_of_int parts)
              else if has_class "page-ref" n then (
                let page id =
                  match Hashtbl.find_opt page_of_id id with
                  | Some k -> Some k
                  | None -> Hashtbl.find_opt page_of_id (Href.percent_decode id)
                in
                match target n with
                | Some id -> (
                    match page id with
                    | Some k -> text (string_of_int k)
                    | None ->
                        missing n id;
                        n)
                | None ->
                    report
                      (located Printable_rules.refs file (at_of n) "A page-ref names no target."
                         ~fix:"Write data-ref=\"id\", or href=\"#id\" on a link.");
                    n)
              else n)
            s
        in
        (s, { number = i + 1; part = starts.(i); cut = attr "data-cut" s <> None; at = at_of s }))
      sections
  in
  (List.map fst pages, List.map snd pages, List.rev !found)

let relative u =
  u <> "" && (not (String.contains u ':')) && u.[0] <> '/' && u.[0] <> '#' && u.[0] <> '?'

let resolve_components nodes =
  let rec go comp = function
    | Html.Origin (c, kids) -> Html.origin c (List.map (go (if c = "" then comp else Some c)) kids)
    | Html.Element { attrs; children; _ } as n ->
        let attrs =
          match comp with
          | None -> attrs
          | Some c ->
              List.map
                (fun (k, v) ->
                  match (k, v) with
                  | ("src" | "href"), Some u when relative (Html.unescape u) ->
                      (k, Some (Html.escape_text ("/_shared/" ^ c ^ "/" ^ Html.unescape u)))
                  | _ -> (k, v))
                attrs
        in
        Html.with_children (Html.with_attrs n attrs) (List.map (go comp) children)
    | n -> n
  in
  List.map (go None) nodes

let document ~lang ~name ~css (e : Edition.t) sections =
  let a k v = (k, Some (Html.escape_text v)) in
  [
    Html.doctype "doctype html";
    Html.el
      ~attrs:[ a "lang" lang; a "class" (String.concat " " (Edition.classes e)) ]
      "html"
      [
        Html.el "head"
          ([
             Html.el ~self_closing:false ~attrs:[ a "charset" "utf-8" ] "meta" [];
             Html.el "title" [ Html.escaped name ];
             Html.el "style" [ Html.raw (base_css e) ];
           ]
          @ match css with Some c -> [ Html.el "style" [ Html.raw c ] ] | None -> []);
        Html.el "body" (resolve_components sections);
      ];
  ]

(* A finding of some editions only says which; one of every edition is said once. *)
(* The editions a finding is in, as few names as say it: a paper whose every edition has it by the
   paper's name ("US Letter"), else each edition's ("A4 · ink-saver"). *)
let named (editions : Edition.t list) (found : Edition.t list) =
  let papers = List.sort_uniq compare (List.map (fun (e : Edition.t) -> e.paper.key) editions) in
  List.concat_map
    (fun key ->
      let of_paper l = List.filter (fun (e : Edition.t) -> e.paper.key = key) l in
      match (of_paper editions, of_paper found) with
      | _, [] -> []
      | every, (e :: _ as here) when List.length every = List.length here -> [ e.paper.label ]
      | _, here -> List.map (fun (e : Edition.t) -> e.label) here)
    papers

let merge editions per =
  let all = List.length editions in
  let tbl = Hashtbl.create 16 and order = ref [] in
  List.iter2
    (fun (e : Edition.t) ds ->
      List.iter
        (fun (d : Diagnostic.t) ->
          match Hashtbl.find_opt tbl d with
          | Some l -> Hashtbl.replace tbl d (e :: l)
          | None ->
              order := d :: !order;
              Hashtbl.replace tbl d [ e ])
        (* Each once per edition, in the order found. *)
        (let seen = Hashtbl.create 8 in
         List.filter
           (fun d ->
             (not (Hashtbl.mem seen d))
             &&
             (Hashtbl.replace seen d ();
              true))
           ds))
    editions per;
  List.rev_map
    (fun (d : Diagnostic.t) ->
      let found = List.rev (Hashtbl.find tbl d) in
      if List.length found = all then d
      else
        let names = Lfm_base.Text.list_and (named editions found) in
        let m = d.message in
        let message =
          (* Into the pages it names: "(page 2, in US Letter)." *)
          if String.ends_with ~suffix:")." m then
            String.sub m 0 (String.length m - 2) ^ ", in " ^ names ^ ")."
          else
            (if String.ends_with ~suffix:"." m then String.sub m 0 (String.length m - 1) else m)
            ^ " (in " ^ names ^ ")."
        in
        { d with message })
    !order

let read_config cfg k =
  match Option.bind cfg (fun c -> Lfm_site.Config.get c [ k ]) with
  | Some { value = String s; _ } -> Some s
  | _ -> None

let build ?(par = Lfm_par.sequential) ?(max_bytes = max_bytes) i =
  let name = Option.value ~default:i.title (read_config i.config "name") in
  let version = read_config i.config "version" in
  let fail ?calls findings = { name; version; editions = []; calls; findings } in
  let path = Filename.concat i.dir file in
  match (Edition.of_config ~lang:i.lang i.config, Fs.read path) with
  | Error ds, _ -> fail ds
  | _, None -> fail []
  | Ok editions, Some src -> (
      let data, data_errs = load_data i.dir in
      let css = Fs.read (Filename.concat i.dir "printable.css") in
      let printable =
        V.Map
          ([ ("name", V.Str name) ]
          @ (match version with
            | Some v -> [ ("version", V.Str v) ]
            | None -> [ ("version", V.None_) ])
          @ [ ("seller", match i.seller with Some s -> V.Str s | None -> V.None_) ])
      in
      let functions = Functions.make ~lang:i.lang in
      let globals e = [ ("edition", Edition.value e); ("printable", printable); ("data", data) ] in
      match Result.bind (T.Parser.parse ~file:path src) T.Structure.build with
      | Error d -> fail (data_errs @ [ d ])
      | Ok nodes when data_errs <> [] -> fail ~calls:(T.Check.calls nodes) data_errs
      | Ok nodes ->
          let checked =
            T.Check.page ~functions
              ~globals:(globals (List.hd editions))
              ~file:path ~page:i.page ~site:i.site_shape ~components:i.components nodes
          in
          let calls = T.Check.calls nodes in
          if checked <> [] then fail ~calls checked
          else
            let one e =
              let bytes = ref 0 and calls = ref 0 in
              let deadline = Unix.gettimeofday () +. max_seconds in
              let limit n =
                bytes := !bytes + n;
                incr calls;
                if !bytes > max_bytes then
                  Some
                    ( Printf.sprintf "The template makes more than %d MB for one edition."
                        (max_bytes / 1024 / 1024),
                      "Check its loops: a printable of hundreds of pages stays far below." )
                else if !calls land 1023 = 0 && Unix.gettimeofday () > deadline then
                  Some
                    ( "The template ran 10 s for one edition without finishing.",
                      "Check its loops: nested ranges multiply." )
                else None
              in
              let warnings = ref [] in
              let env =
                T.Render.make_env ~components:i.components ~functions ~limit
                  ~warn:(fun d -> warnings := d :: !warnings)
                  ~globals:([ ("page", i.page); ("site", i.site) ] @ globals e)
                  ~site:i.site ()
              in
              match T.Render.render env ~file:path nodes with
              | Error d -> (None, d :: !warnings)
              | Ok html ->
                  let sections, pages, found = number ~file:path html in
                  ( Some
                      { edition = e; document = document ~lang:i.lang ~name ~css e sections; pages },
                    found @ List.rev !warnings )
            in
            let results = Lfm_par.map par one editions in
            let findings = merge editions (List.map snd results) in
            let errors =
              List.exists (fun (d : Diagnostic.t) -> d.severity = Severity.Error) findings
            in
            {
              name;
              version;
              editions = (if errors then [] else List.filter_map fst results);
              calls = Some calls;
              findings;
            })

(* ── Tests ── *)

let%fixture run ?(config = "{}") ?(files = []) ?max_bytes src =
  Lfm_testkit.with_temp_dir "printable" (fun dir ->
      List.iter
        (fun (f, body) ->
          Fs.mkdir_p (Filename.dirname (Filename.concat dir f));
          Fs.write_atomic (Filename.concat dir f) body)
        ((file, src) :: files);
      let cfg =
        match Lfm_site.Config.parse ~file:"lfm.json" config with
        | Ok c -> Lfm_site.Config.get c [ "deliverables"; "printable" ]
        | Error _ -> None
      in
      build ?max_bytes
        {
          dir;
          config = cfg;
          page = V.Map [ ("title", V.Str "Kitchen Binder") ];
          site = V.Map [];
          site_shape = T.Check.shape_of (V.Map []);
          components = [];
          lang = "de";
          title = "Kitchen Binder";
          seller = None;
          rules = None;
          look = None;
          pictured = false;
          copy = Lfm_check.Page.no_copy;
        })

let%fixture messages t = List.map (fun (d : Diagnostic.t) -> d.message) t.findings
let%fixture body e = Html.to_string e.document

let%test "every edition renders; sections are pages, numbered, counted and referenced" =
  let t =
    run ~config:{|{"deliverables":{"printable":{"variants":{"ink":["color","ink-saver"]}}}}|}
      {|<section data-part="Start"><a class="page-ref" href="#temps">p</a> of <span class="page-count"></span></section>
<section id="temps" data-part="Temperatures" data-cut><b class="page-number"></b>{{ edition.ink }}</section>|}
  in
  match t.editions with
  | [ a; b ] ->
      t.findings = []
      && Lfm_base.Text.contains (body a)
           {|<a class="page-ref" href="#temps">2</a> of <span class="page-count">2</span>|}
      && Lfm_base.Text.contains (body b) {|<b class="page-number">2</b>ink-saver|}
      && Lfm_base.Text.contains (body b) {|<html lang="de" class="a4 ink-saver">|}
      && List.map (fun p -> (p.number, p.part, p.cut)) b.pages
         = [ (1, Some "Start", false); (2, Some "Temperatures", true) ]
      && t.name = "Kitchen Binder"
  | _ -> false

let%test "a repeated data-part continues its part; part-count counts the parts" =
  let t =
    run
      {|<section><span class="part-count"></span></section><section data-part="A"></section><section data-part="A"></section><section data-part="B"></section>|}
  in
  match t.editions with
  | [ e ] ->
      List.map (fun p -> p.part) e.pages = [ None; Some "A"; None; Some "B" ]
      && Lfm_base.Text.contains (body e) {|<span class="part-count">2</span>|}
  | _ -> false

let%test "data files are data.<name>; the name and version come from config" =
  let t =
    run ~config:{|{"deliverables":{"printable":{"name":"Binder","version":"2.1"}}}|}
      ~files:[ ("data/temps.json", {|{"fridge": 7}|}) ]
      "<section>{{ data.temps.fridge }} {{ printable.name }} {{ printable.version }}</section>"
  in
  t.findings = []
  && List.exists (fun e -> Lfm_base.Text.contains (body e) "7 Binder 2.1") t.editions

let%test "what prints outside a page, a dead reference and a twice-used id are errors" =
  messages (run "<p>loose</p><section></section>") = [ "<p> stands outside a page." ]
  && messages (run "") = [ "This edition has no pages." ]
  && messages
       (run
          {|<section><span class="page-ref" data-ref="nope"></span><a href="#gone">x</a></section>|})
     = [ "Nothing has the id \"nope\"."; "Nothing has the id \"gone\"." ]
  && messages (run {|<section id="a"></section><section id="a"></section>|})
     = [ "The id \"a\" is used more than once." ]
  && messages (run {|<section id="a b"></section>|})
     = [ "The id \"a b\" is empty or contains spaces." ]
  && (run "<p>loose</p>").editions = []

let%test "ids and links are judged as on pages: a percent-encoded link finds its id" =
  messages
    (run
       {|<section><a href="#caf%C3%A9">x</a> <span class="page-ref" data-ref="caf%C3%A9"></span></section><section id="café"></section>|})
  = []

let%test "a finding of some editions names them, a whole paper by its name, inside the pages" =
  let a4 : Edition.paper =
    { key = "a4"; label = "A4"; width = 210.; height = 297.; digital = false }
  and letter : Edition.paper =
    { key = "letter"; label = "US Letter"; width = 216.; height = 279.; digital = false }
  in
  let ed (paper : Edition.paper) ink : Edition.t =
    {
      key = paper.key ^ "-" ^ ink;
      label = paper.label ^ " · " ^ ink;
      paper;
      axes = [ ("ink", ink) ];
    }
  in
  let editions = [ ed a4 "color"; ed a4 "ink-saver"; ed letter "color"; ed letter "ink-saver" ] in
  let d m = Rule.at Printable_rules.overflow "p.html" m ~fix:"f" in
  let only = d "Text runs off the page (page 2)." in
  List.map (fun (d : Diagnostic.t) -> d.message) (merge editions [ []; []; [ only ]; [ only ] ])
  = [ "Text runs off the page (page 2, in US Letter)." ]
  && List.map (fun (d : Diagnostic.t) -> d.message) (merge editions [ [ only ]; []; []; [] ])
     = [ "Text runs off the page (page 2, in A4 · color)." ]

let%test "a finding of one edition only names it" =
  messages
    (run ~config:{|{"deliverables":{"printable":{"variants":{"ink":["color","ink-saver"]}}}}|}
       {|<section>{% if edition.ink == "color" %}<span class="page-ref" data-ref="x"></span>{% endif %}</section>|})
  = [ "Nothing has the id \"x\" (in A4 · color)." ]

let%test "bad data and a template that never ends are findings, not hangs" =
  messages (run ~files:[ ("data/x.json", "{nope}") ] "<section></section>") <> []
  && messages (run ~files:[ ("data/bad-name.json", "{}") ] "<section></section>")
     = [ "data/bad-name.json cannot be read as data.bad-name." ]
  && messages
       (run ~max_bytes:(1024 * 1024)
          {|<section>{% for a in range(10000) %}{% for b in range(10000) %}<i>xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx</i>{% endfor %}{% endfor %}</section>|})
     = [ "The template makes more than 1 MB for one edition." ]
