(* A Go page's deliverables in the new formats. What has one right answer is rewritten: the
   printable's template and the editions and look of its concept, document and deck papers by
   language, dash rules that were slide breaks, a book's store listing in the shared shop format,
   the AI statement no listing has any more. What needs a decision is a migrate.deliverable finding;
   what Go said that cannot be said here stops the write as migrate.template or migrate.config. *)

open Lfm_base
module J = Json
module C = Lfm_concept.Concept
module R = Migrate_rules

type op = Write of string * string | Remove of string

type result = {
  ops : op list;
  config : (string * J.t) list;
  findings : (Rule.t * Translate.finding) list;
}

let empty = { ops = []; config = []; findings = [] }

let join rs =
  {
    ops = List.concat_map (fun r -> r.ops) rs;
    config = List.concat_map (fun r -> r.config) rs;
    findings = List.concat_map (fun r -> r.findings) rs;
  }

let note rule ?(line = 1) file message fix = (rule, { Translate.file; line; message; fix })
let ( // ) = Filename.concat
let read dir rel = Fs.read (dir // rel)
let is_dir p = Sys.file_exists p && Sys.is_directory p
let member k = function `Assoc l -> List.assoc_opt k l | _ -> None
let str k j = match member k j with Some (`String s) -> Some s | _ -> None

let line_of src k =
  let n = ref 1 in
  for i = 0 to min k (String.length src) - 1 do
    if src.[i] = '\n' then incr n
  done;
  !n

(* ── Listings ── *)

(* The listing's lines split at its "## " headings: the lines before the first, then each section's
   name and lines, heading excluded. *)
let sections text =
  let lines = String.split_on_char '\n' text in
  let pre, secs =
    List.fold_left
      (fun (pre, secs) l ->
        match Text.drop_prefix ~prefix:"## " l with
        | Some name -> (pre, (String.trim name, []) :: secs)
        | None -> (
            match secs with (n, ls) :: rest -> (pre, (n, l :: ls) :: rest) | [] -> (l :: pre, secs)))
      ([], []) lines
  in
  (List.rev pre, List.rev_map (fun (n, ls) -> (n, List.rev ls)) secs)

let unsections (pre, secs) =
  String.concat "\n" (pre @ List.concat_map (fun (n, ls) -> ("## " ^ n) :: ls) secs)

let statement l =
  let t = String.trim l in
  let t = Option.value ~default:t (Text.drop_prefix ~prefix:"- " t) in
  String.starts_with ~prefix:"Statement:" t

(* The listing answers shops' AI questions in their own forms: the free statement is gone. *)
let without_statement (pre, secs) =
  ( pre,
    List.map
      (fun (n, ls) ->
        if n = "AI" then (n, List.filter (fun l -> not (statement l)) ls) else (n, ls))
      secs )

let listing_ops ~dir base =
  let file = base // "listing.md" in
  match read dir file with
  | None -> []
  | Some text ->
      let text' = unsections (without_statement (sections text)) in
      if text' = text then [] else [ Write (file, text') ]

(* Go built a product's own shop packages whenever it had a listing and was not sold in a bundle,
   beside its download page; the new lfm sells each product one way. *)
let both_ways ~dir ~kind ~base cfg fix =
  let sell = Option.value ~default:"page" (Option.bind cfg (str "sell")) in
  if sell = "page" && Sys.file_exists (dir // base // "listing.md") then
    [
      note R.deliverable (base // "listing.md")
        (Printf.sprintf
           "Go sold the %s on the page and, from this listing, in shops; the new lfm sells it one \
            way and reads listing.md only when it sells in shops."
           kind)
        fix;
    ]
  else []

(* ── The printable ── *)

let printable_specs : C.spec list =
  List.map
    (fun (name, optional) -> { C.name; optional })
    [
      ("Buyer", false);
      ("Promise", false);
      ("Contents", false);
      ("Editions", false);
      ("Look", false);
      ("Changelog", true);
    ]

let go_sizes = [ "a4"; "letter"; "a5"; "half-letter"; "tablet" ]

(* An axis's name as lfm names it in edition.<axis> and the variants key: "Start day" → start_day. *)
let axis_key name =
  let s =
    String.map
      (fun c -> match Char.lowercase_ascii c with ('a' .. 'z' | '0' .. '9') as c -> c | _ -> '_')
      (String.trim name)
  in
  String.split_on_char '_' s |> List.filter (( <> ) "") |> String.concat "_"

type plan = {
  name : string;
  sizes : string list;
  axes : (string * string list) list;
  body : string;
  headings : string;
  accent : string;
  planned : bool;  (** Buyer, Promise or Contents say something. *)
}

let read_plan ~file text =
  let doc, _, _ =
    C.parse_format ~heading:"# Printable: " ~what:"<product name>" ~specs:printable_specs ~file text
  in
  let found = ref [] in
  let items name =
    match C.find doc name with
    | Some s -> List.map (fun (l : C.line) -> (l.n, l.text)) (C.items s)
    | None -> []
  in
  let sizes, axes =
    List.fold_left
      (fun (sizes, axes) (n, t) ->
        match String.index_opt t ':' with
        | None -> (sizes, axes)
        | Some i ->
            let key = String.trim (String.sub t 0 i) in
            let values =
              String.sub t (i + 1) (String.length t - i - 1)
              |> String.split_on_char ','
              |> List.map (fun v -> String.lowercase_ascii (String.trim v))
              |> List.filter (( <> ) "")
            in
            if String.lowercase_ascii key = "sizes" then
              (sizes @ List.filter (fun v -> List.mem v go_sizes) values, axes)
            else
              let k = axis_key key in
              if k = "" || (k.[0] >= '0' && k.[0] <= '9') then (
                found :=
                  note R.config ~line:n file
                    (Printf.sprintf "The variant %s has no name lfm can use." (Text.quote key))
                    "Name the axis with letters, such as \"Ink: color, ink-saver\", then migrate."
                  :: !found;
                (sizes, axes))
              else if values = [] then (sizes, axes)
              else (sizes, axes @ [ (k, values) ]))
      ([], []) (items "Editions")
  in
  let look label =
    match C.find doc "Look" with
    | Some s -> Option.fold ~none:"" ~some:fst (C.field s label)
    | None -> ""
  in
  let said name = match C.find doc name with Some s -> s.lines <> [] | None -> false in
  ( {
      name = doc.title;
      sizes;
      axes;
      body = look "Body";
      headings = look "Headings";
      (* Go read no accent that is not #rrggbb, and printed its own. *)
      accent =
        (let v = look "Accent" in
         if
           String.length v = 7
           && v.[0] = '#'
           && String.for_all
                (function '0' .. '9' | 'a' .. 'f' | 'A' .. 'F' -> true | _ -> false)
                (String.sub v 1 6)
         then v
         else "");
      planned = said "Buyer" || said "Promise" || said "Contents";
    },
    List.rev !found )

(* Go's eight page roles: only cut changes what lfm does with a page; the rest named pages for
   checks the new lfm does not make. A role written by an action cannot be read before rendering. *)
let roles ~file src =
  let key = "data-role=" in
  let n = String.length src in
  let b = Buffer.create n in
  let found = ref [] in
  let space c = c = ' ' || c = '\t' || c = '\n' || c = '\r' in
  let rec go i =
    match Text.find ~from:i src key with
    | None -> Buffer.add_substring b src i (n - i)
    | Some k when k = 0 || not (space src.[k - 1]) ->
        let e = k + String.length key in
        Buffer.add_substring b src i (e - i);
        go e
    | Some k -> (
        let v0 = k + String.length key in
        let value, stop =
          if v0 < n && (src.[v0] = '"' || src.[v0] = '\'') then
            match String.index_from_opt src (v0 + 1) src.[v0] with
            | Some e -> (Some (String.sub src (v0 + 1) (e - v0 - 1)), e + 1)
            | None -> (None, v0)
          else
            let e = ref v0 in
            while !e < n && (not (space src.[!e])) && src.[!e] <> '>' do
              incr e
            done;
            (Some (String.sub src v0 (!e - v0)), !e)
        in
        match value with
        | Some v when Text.find ~from:0 v "{{" = None ->
            let ws = ref k in
            while !ws > i && (src.[!ws - 1] = ' ' || src.[!ws - 1] = '\t') do
              decr ws
            done;
            Buffer.add_substring b src i (!ws - i);
            if String.trim v = "cut" then (
              Buffer.add_substring b src !ws (k - !ws);
              Buffer.add_string b "data-cut");
            go stop
        | _ ->
            found :=
              note R.template ~line:(line_of src k) file
                "A page's data-role is written by an action; lfm marks a page to cut out with \
                 data-cut and has no other roles."
                "Write data-role=\"cut\" or no role in the Go template, then migrate."
              :: !found;
            Buffer.add_substring b src i (v0 - i);
            go v0)
  in
  go 0;
  (Buffer.contents b, List.rev !found)

(* A font stack as Go's base CSS wrote it. *)
let stack s =
  if String.trim s = "" then "system-ui, sans-serif"
  else String.of_seq (Seq.filter (fun c -> not (String.contains ";{}<>" c)) (String.to_seq s))

(* Where rules may start in a stylesheet: after its @charset and @import statements. *)
let after_imports css =
  let n = String.length css in
  let rec skip i =
    if i < n && (css.[i] = ' ' || css.[i] = '\n' || css.[i] = '\t' || css.[i] = '\r') then
      skip (i + 1)
    else if i + 1 < n && css.[i] = '/' && css.[i + 1] = '*' then
      match Text.find ~from:(i + 2) css "*/" with Some e -> skip (e + 2) | None -> n
    else i
  in
  let rec go i =
    let j = skip i in
    let at p = j + String.length p <= n && String.sub css j (String.length p) = p in
    if at "@charset" || at "@import" then
      match String.index_from_opt css j ';' with Some e -> go (e + 1) | None -> i
    else i
  in
  go 0

(* What Go's base gave every page and the new base does not: the Look's faces on body and headings,
   and the variables the printable reads. *)
let prelude plan ~css ~html =
  let reads v =
    Text.find ~from:0 css ("var(" ^ v) <> None || Text.find ~from:0 html ("var(" ^ v) <> None
  in
  let body = stack plan.body and headings = stack plan.headings in
  let vars =
    List.filter
      (fun (v, _) -> reads v)
      [
        ("--page-width", "var(--paper-width)");
        ("--page-height", "var(--paper-height)");
        ("--accent", if plan.accent = "" then "#222222" else plan.accent);
        ("--body-font", body);
        ("--heading-font", headings);
      ]
  in
  String.concat "\n"
    ([
       "/* Go lfm's base for printables and the Look of the printable's concept, kept by lfm \
        migrate. */";
     ]
    @ (if vars = [] then []
       else [ ":root { " ^ String.concat "; " (List.map (fun (v, x) -> v ^ ": " ^ x) vars) ^ " }" ])
    @ [
        "body { font-family: " ^ body ^ " }";
        "h1, h2, h3, h4, h5, h6 { font-family: " ^ headings ^ " }";
      ])

let json_files dir =
  if not (is_dir dir) then []
  else
    List.filter_map
      (fun f ->
        if Filename.check_suffix f ".json" then
          match Fs.read (dir // f) with
          | Some s -> (
              match J.of_string s with
              | Ok j -> Some (Filename.chop_suffix f ".json", j)
              | Error _ -> None)
          | None -> None
        else None)
      (Fs.entries dir)

let printable ~dir ~title cfg =
  let base = "deliverables/printable" in
  let tmpl_file = base // "printable.html.tmpl" in
  match read dir tmpl_file with
  | None -> empty
  | Some src ->
      let concept_file = base // "concept.md" in
      let concept = read dir concept_file in
      let plan, plan_findings =
        match concept with
        | Some text -> read_plan ~file:concept_file text
        | None ->
            ( {
                name = "";
                sizes = [];
                axes = [];
                body = "";
                headings = "";
                accent = "";
                planned = false;
              },
              [] )
      in
      let src, role_findings = roles ~file:tmpl_file src in
      let out =
        Translate.page
          ~inline:(fun _ -> true)
          {
            file = tmpl_file;
            source = src;
            partial = (fun _ -> None);
            templates = [];
            data = `Assoc (json_files (dir // base // "data"));
            urls = [];
            browser_data = [];
            renames = [];
            offer_details = [];
            printable = true;
            variants = plan.axes;
          }
      in
      let css_file = base // "printable.css" in
      let css = Option.value ~default:"" (read dir css_file) in
      let pre = prelude plan ~css ~html:out.html in
      let css' =
        let k = after_imports css in
        let head = String.sub css 0 k and tail = String.sub css k (String.length css - k) in
        if css = "" then pre ^ "\n"
        else if k = 0 then pre ^ "\n\n" ^ css
        else (* the statement's own line ends, the rules' line starts with a line break *)
          head ^ "\n" ^ pre ^ "\n" ^ tail
      in
      let config =
        (if plan.sizes = [] then []
         else [ ("papers", `List (List.map (fun s -> `String s) plan.sizes)) ])
        @ (if plan.axes = [] then []
           else
             [
               ( "variants",
                 `Assoc
                   (List.map
                      (fun (k, vs) -> (k, `List (List.map (fun v -> `String v) vs)))
                      plan.axes) );
             ])
        @ if plan.name <> "" && plan.name <> title then [ ("name", `String plan.name) ] else []
      in
      let concept_note =
        if plan.planned then
          [
            note R.deliverable concept_file
              "The printable's concept.md is gone in the new format: its editions are config and \
               its Look's faces are in printable.css, but its Buyer, Promise, Contents and the \
               Look's notes plan the product in the page's concept.md now."
              (Printf.sprintf
                 "Plan it as a ### Printable block in concept.md's Deliverables section (Spark, \
                  Better, the obvious versions struck), from the removed file: git show HEAD:%s."
                 concept_file);
          ]
        else []
      in
      {
        ops =
          ([ Write (base // "printable.html", out.html); Write (css_file, css') ]
          @ listing_ops ~dir base @ [ Remove tmpl_file ]
          @ if concept = None then [] else [ Remove concept_file ]);
        config = (if config = [] then [] else [ ("printable", `Assoc config) ]);
        findings =
          plan_findings @ role_findings
          @ List.map (fun f -> (R.template, f)) out.findings
          @ concept_note
          @ both_ways ~dir ~kind:"printable" ~base cfg
              "Set \"sell\": \"shops\" to sell it in shops, or keep it on the page and remove \
               listing.md, or add it to a bundle of two or more products that sells in shops.";
      }

(* ── Documents and decks: one folder per language ── *)

(* Go read the folders named like ^[a-z]{2,3}(-[a-z0-9]{2,8})?$ and passed over the rest. *)
let go_language n =
  let l = String.length n in
  let lower c = c >= 'a' && c <= 'z' in
  let alnum c = lower c || (c >= '0' && c <= '9') in
  let primary k = k >= 2 && k <= 3 && String.for_all lower (String.sub n 0 k) in
  match String.index_opt n '-' with
  | None -> primary l
  | Some k ->
      primary k
      && l - k - 1 >= 2
      && l - k - 1 <= 8
      && String.for_all alnum (String.sub n (k + 1) (l - k - 1))

let languages ~dir base =
  let full = dir // base in
  let dirs = List.filter (fun n -> is_dir (full // n)) (Fs.entries full) in
  let langs = List.filter go_language dirs in
  let strays =
    List.filter_map
      (fun n ->
        if List.mem n [ "fonts"; "images" ] || go_language n then None
        else
          Some
            (note R.deliverable (base // n)
               (Printf.sprintf
                  "Go passed over the folder %s; the new lfm reads every folder here but fonts and \
                   images as a language."
                  (Text.quote n))
               (Printf.sprintf "Move %s out of %s." n base)))
      dirs
  in
  (langs, strays)

(* Go's papers held for every language; the new config says them per language. *)
let papers_by_language ~language langs cfg =
  match Option.bind cfg (member "papers") with
  | Some (`List _ as ps) ->
      let langs = if langs = [] then [ language ] else langs in
      [ ("papers", `Assoc (List.map (fun l -> (l, ps)) langs)) ]
  | _ -> []

(* A slide break was any rule of dashes Go's parser read as a page break; the new lfm reads only a
   line "---", outside fences and ::: blocks. A dashed line right below text stays: Go read it as a
   heading's underline. *)
let dash_rule t =
  String.length t >= 3
  && t.[0] = '-'
  && String.for_all (fun c -> c = '-' || c = ' ' || c = '\t') t
  && List.length (List.filter (( = ) '-') (List.of_seq (String.to_seq t))) >= 3

let slide_breaks src =
  let lines = String.split_on_char '\n' src in
  let fence = ref None and depth = ref 0 and prev_blank = ref true in
  let indent l =
    let rec go i = if i < String.length l && l.[i] = ' ' then go (i + 1) else i in
    go 0
  in
  let lines =
    List.map
      (fun l ->
        let t = String.trim l in
        let out =
          match !fence with
          | Some c ->
              if String.length t >= 3 && String.for_all (( = ) c) t then fence := None;
              l
          | None ->
              if String.starts_with ~prefix:"```" t || String.starts_with ~prefix:"~~~" t then (
                fence := Some t.[0];
                l)
              else if
                String.starts_with ~prefix:":::" t
                && String.trim (String.sub t 3 (String.length t - 3)) <> ""
              then (
                incr depth;
                l)
              else if t = ":::" && !depth > 0 then (
                decr depth;
                l)
              else if !depth = 0 && t <> "---" && indent l <= 3 && dash_rule t && !prev_blank then
                "---"
              else l
        in
        prev_blank := t = "" || out = "---";
        out)
      lines
  in
  String.concat "\n" lines

(* Look lines a deck never used: the new reader reports them. *)
let deck_unused = [ "Paragraphs"; "Line height"; "Ornament" ]

let without_deck_look text =
  let pre, secs = sections text in
  let secs =
    List.map
      (fun (n, ls) ->
        if n = "Look" then
          ( n,
            List.filter
              (fun l ->
                let t = String.trim l in
                let t = Option.value ~default:t (Text.drop_prefix ~prefix:"- " t) in
                not (List.exists (fun k -> String.starts_with ~prefix:(k ^ ":") t) deck_unused))
              ls )
        else (n, ls))
      secs
  in
  unsections (pre, secs)

let office ~dir ~language ~kind cfg =
  let base = "deliverables" // kind in
  if not (is_dir (dir // base)) then empty
  else
    let langs, strays = languages ~dir base in
    let sources =
      if kind <> "deck" then []
      else
        List.concat_map
          (fun l ->
            List.filter_map
              (fun f ->
                let rel = base // l // f in
                if not (Filename.check_suffix f ".md") then None
                else
                  match read dir rel with
                  | Some src ->
                      let src' = slide_breaks src in
                      if src' = src then None else Some (Write (rel, src'))
                  | None -> None)
              (Fs.entries (dir // base // l)))
          langs
    in
    let concept =
      let rel = base // "concept.md" in
      match (kind, read dir rel) with
      | "deck", Some text ->
          let text' = without_deck_look text in
          if text' = text then [] else [ Write (rel, text') ]
      | _ -> []
    in
    let config = papers_by_language ~language langs cfg in
    {
      ops = sources @ concept @ listing_ops ~dir base;
      config = (if config = [] then [] else [ (kind, `Assoc config) ]);
      findings =
        strays
        @ both_ways ~dir ~kind ~base cfg
            "Set \"sell\": \"shops\" to sell it in shops, or keep it on the page and remove \
             listing.md, or add it to a bundle of two or more products that sells in shops.";
    }

let spreadsheet ~dir cfg =
  let base = "deliverables/spreadsheet" in
  if not (is_dir (dir // base)) then empty
  else
    {
      empty with
      ops = listing_ops ~dir base;
      findings =
        both_ways ~dir ~kind:"spreadsheet" ~base cfg
          "Set \"sell\": \"shops\" to sell it in shops, or keep it on the page and remove \
           listing.md, or add it to a bundle of two or more products that sells in shops.";
    }

(* ── The bundle ── *)

let bundle ~dir cfg =
  let base = "deliverables/bundle" in
  if not (is_dir (dir // base)) then empty
  else
    {
      empty with
      ops = listing_ops ~dir base;
      findings =
        both_ways ~dir ~kind:"bundle" ~base cfg
          "To keep both, add a second bundle \"bundle-shops\" with the same name, units and offer \
           and \"sell\": \"shops\", and move listing.md to deliverables/bundle-shops/; otherwise \
           remove listing.md.";
    }

(* ── The book ── *)

(* Go's store listing (Description, Short description, Back cover, Author, Keywords, Tags,
   Categories, Prices, AI) in the shared shop format (Title, Description, Back cover, Tags, Price,
   AI): the title from the heading, the ebook's first price; what only Go's own store files used
   goes. *)
let book_listing ~file text =
  let pre, secs = without_statement (sections text) in
  if List.mem_assoc "Title" secs then (unsections (pre, secs), [])
  else
    let title =
      List.find_map (fun l -> Option.map String.trim (Text.drop_prefix ~prefix:"# Listing:" l)) pre
      |> Option.value ~default:""
    in
    let price =
      Option.bind (List.assoc_opt "Prices" secs) (fun ls ->
          let of_line edition =
            List.find_map
              (fun l ->
                let t = String.trim l in
                let t = Option.value ~default:t (Text.drop_prefix ~prefix:"- " t) in
                Option.map
                  (fun v -> String.trim (List.hd (String.split_on_char ',' v)))
                  (Text.drop_prefix ~prefix:(edition ^ ":") t))
              ls
          in
          match of_line "Ebook" with Some p -> Some p | None -> of_line "Paperback")
    in
    let keep n = Option.map (fun ls -> (n, ls)) (List.assoc_opt n secs) in
    let secs' =
      [ ("Title", [ title; "" ]) ]
      @ List.filter_map keep [ "Description"; "Back cover"; "Tags" ]
      @ (match price with Some p -> [ ("Price", [ p; "" ]) ] | None -> [])
      @ List.filter_map keep [ "AI" ]
    in
    ( unsections (pre, secs'),
      if price = None then
        [
          note R.deliverable file "The listing names no ebook or paperback price."
            "Write the price under ## Price, such as 7.99 EUR.";
        ]
      else [] )

let cover_names = [ "cover.jpg"; "cover.jpeg"; "cover.png"; "cover.webp" ]

let book ~dir cfg =
  let base = "deliverables/book" in
  if not (is_dir (dir // base)) then empty
  else
    let concept_file = base // "concept.md" in
    let concept = read dir concept_file in
    (* The cover: the Imagery row whose Job is cover, under the one name the new book reads. *)
    let cover_ops, cover_findings =
      match concept with
      | None -> ([], [])
      | Some text -> (
          let cells l =
            let t = String.trim l in
            let t =
              if String.ends_with ~suffix:"|" t then String.sub t 0 (String.length t - 1) else t
            in
            match String.split_on_char '|' t with _ :: cs -> List.map String.trim cs | [] -> []
          in
          let file =
            Option.bind
              (List.assoc_opt "Imagery" (snd (sections text)))
              (fun ls ->
                List.find_map
                  (fun l ->
                    match cells l with
                    | [ _; _; job; _; f ] when String.lowercase_ascii job = "cover" -> (
                        match (String.index_opt f '(', String.rindex_opt f ')') with
                        | Some a, Some b when b > a -> Some (String.sub f (a + 1) (b - a - 1))
                        | _ -> Some f)
                    | _ -> None)
                  (List.filter (fun l -> String.starts_with ~prefix:"|" (String.trim l)) ls))
          in
          match file with
          | None -> ([], [])
          | Some f when List.mem (Filename.basename f) cover_names -> ([], [])
          | Some f -> (
              let ext = String.lowercase_ascii (Filename.extension f) in
              match (read dir (base // f), List.mem ext [ ".jpg"; ".jpeg"; ".png"; ".webp" ]) with
              | Some bytes, true ->
                  ([ Write (base // "images" // ("cover" ^ ext), bytes); Remove (base // f) ], [])
              | Some _, false ->
                  ( [],
                    [
                      note R.deliverable (base // f)
                        "The book's cover is not a JPEG, PNG or WebP; the new book reads \
                         images/cover.jpg or .png."
                        "Shoot the cover as images/cover.jpg: lfm tools shot cover.html --width \
                         1600 -o images/cover.jpg.";
                    ] )
              | None, _ -> ([], [])))
    in
    let listing_file = base // "listing.md" in
    let listing_ops, listing_findings =
      match read dir listing_file with
      | None -> ([], [])
      | Some text ->
          let text', found = book_listing ~file:listing_file text in
          ((if text' = text then [] else [ Write (listing_file, text') ]), found)
    in
    let fonts = base // "fonts" in
    let fonts_ops, fonts_findings =
      if not (is_dir (dir // fonts)) then ([], [])
      else
        ( [ Remove fonts ],
          match read dir (base // "book.css") with
          | Some css when Text.find ~from:0 css "fonts/" <> None ->
              [
                note R.deliverable (base // "book.css")
                  "book.css names files in fonts/, which the new book does not read: its EPUB and \
                   print set their own faces."
                  "Remove the @font-face rules from book.css.";
              ]
          | _ -> [] )
    in
    let go_key k = Option.is_some (Option.bind cfg (member k)) in
    let config =
      List.filter_map
        (fun k -> if go_key k then Some (k, `Null) else None)
        [ "kind"; "formats"; "paper"; "isbn" ]
      @ if go_key "sell" then [] else [ ("sell", `String "page") ]
    in
    (* Go's default was nonfiction; its fiction concept has sections of its own, which say so when
       the key is already gone. *)
    let story =
      Option.fold ~none:false concept ~some:(fun c ->
          List.exists
            (fun l -> List.mem (String.trim l) [ "## Premise"; "## Cast"; "## World" ])
            (String.split_on_char '\n' c))
    in
    let kind =
      match Option.bind cfg (str "kind") with
      | Some k -> k
      | None -> if story then "fiction" else "nonfiction"
    in
    let isbns =
      match Option.bind cfg (member "isbn") with
      | Some (`Assoc l) ->
          List.filter_map
            (function k, `String v when String.trim v <> "" -> Some (k ^ " " ^ v) | _ -> None)
            l
      | _ -> []
    in
    {
      ops = cover_ops @ listing_ops @ fonts_ops;
      config = (if cfg = None then [] else [ ("book", `Assoc config) ]);
      findings =
        (cover_findings @ listing_findings @ fonts_findings
        @ (if isbns = [] then []
           else
             [
               note R.deliverable "lfm.json"
                 (Printf.sprintf "The book's ISBNs leave the config: %s." (String.concat ", " isbns))
                 "Keep them with your records: they are entered in each store's own form.";
             ])
        @
        if concept = None then []
        else
          [
            note R.deliverable concept_file
              "The book's concept is in Go's sections; the new book reads Book, Reader, Promise, \
               Change, Spark, Cast, Canon, Arc, Voice, Chapters, Matter, Imagery, Look and \
               Changelog, and needs voice.md and ledger.md."
              (Printf.sprintf
                 "Rewrite it as lfm skills book says: Kind: %s and the Title from Hooks under ## \
                  Book, the Chapters table as | # | Title | Change | Resists | On stage | Words | \
                  File | Status | with done or draft for every written chapter, a Voice Sample in \
                  voice.md, and a ledger row per written chapter."
                 kind);
          ]);
    }

(* ── The page ── *)

let page ~dir ~language =
  let go =
    match read dir "lfm.json" with
    | Some s -> ( match J.of_string s with Ok j -> j | Error _ -> `Null)
    | None -> `Null
  in
  let cfg kind = Option.bind (member "deliverables" go) (member kind) in
  let title = Option.value ~default:"" (str "title" go) in
  join
    [
      printable ~dir ~title (cfg "printable");
      office ~dir ~language ~kind:"document" (cfg "document");
      office ~dir ~language ~kind:"deck" (cfg "deck");
      spreadsheet ~dir (cfg "spreadsheet");
      book ~dir (cfg "book");
      bundle ~dir (cfg "bundle");
    ]

(* ── Tests ── *)

let%fixture migrate ?(config = {|{"title":"T"}|}) files =
  Lfm_testkit.with_temp_dir "lfm-migrate-deliverables" (fun dir ->
      List.iter (fun (p, c) -> Fs.write_atomic (dir // p) c) (("lfm.json", config) :: files);
      page ~dir ~language:"de")

let%fixture rule_ids r =
  List.map
    (fun (rule, (f : Translate.finding)) -> (Rule_id.to_string (Rule.id rule), f.line))
    r.findings

let%fixture written r p =
  List.find_map (function Write (q, c) when q = p -> Some c | _ -> None) r.ops

let%fixture concept =
  "# Printable: Bar binder\n\n\
   ## Buyer\n\
   Bars.\n\
   - Not for: kitchens\n\n\
   ## Promise\n\
   A year.\n\n\
   ## Contents\n\
   | Part | Pages | Job |\n\
   | --- | --- | --- |\n\
   | Cover | 1 | shows the binder |\n\n\
   ## Editions\n\
   - Sizes: a4, letter\n\
   - Ink: Color, ink-saver\n\n\
   ## Look\n\
   Body: \"Nexa\", sans-serif\n\
   Headings: Nexa; serif\n\
   Accent: #DC0F1D\n\
   A ring on every page.\n"

let%test "a printable: template translated, roles to data-cut, editions to config, the Look to CSS"
    =
  let r =
    migrate
      [
        ("deliverables/printable/concept.md", concept);
        ( "deliverables/printable/printable.html.tmpl",
          "<section class=\"page\" data-part=\"Cover\" data-role=\"cover\">{{len .Parts}} parts, \
           v{{.Version}}{{if .Edition.Is \"ink-saver\"}} ink{{end}}</section>\n\
           <section class=\"page\" data-role=\"cut\" data-part=\"Labels\"></section>" );
        ( "deliverables/printable/printable.css",
          "@import \"fonts.css\";\nh1 { color: var(--accent) }\n" );
        ( "deliverables/printable/listing.md",
          "# Listing: X\n## AI\nText: assisted\nStatement: Made with AI.\nTools: Claude\n" );
      ]
  in
  written r "deliverables/printable/printable.html"
  = Some
      "<section class=\"page\" data-part=\"Cover\"><span class=\"part-count\"></span> parts, v{{ \
       printable.version }}{% if edition.ink == \"ink-saver\" %} ink{% endif %}</section>\n\
       <section class=\"page\" data-cut data-part=\"Labels\"></section>"
  && written r "deliverables/printable/printable.css"
     = Some
         "@import \"fonts.css\";\n\
          /* Go lfm's base for printables and the Look of the printable's concept, kept by lfm \
          migrate. */\n\
          :root { --accent: #DC0F1D }\n\
          body { font-family: \"Nexa\", sans-serif }\n\
          h1, h2, h3, h4, h5, h6 { font-family: Nexa serif }\n\n\
          h1 { color: var(--accent) }\n"
  && written r "deliverables/printable/listing.md"
     = Some "# Listing: X\n## AI\nText: assisted\nTools: Claude\n"
  && List.filter (function Remove _ -> true | Write _ -> false) r.ops
     = [
         Remove "deliverables/printable/printable.html.tmpl";
         Remove "deliverables/printable/concept.md";
       ]
  && r.config
     = [
         ( "printable",
           `Assoc
             [
               ("papers", `List [ `String "a4"; `String "letter" ]);
               ("variants", `Assoc [ ("ink", `List [ `String "color"; `String "ink-saver" ]) ]);
               ("name", `String "Bar binder");
             ] );
       ]
  (* The concept's plan is the agent's; the listing serves the page and shops at once in Go. *)
  && rule_ids r = [ ("migrate.deliverable", 1); ("migrate.deliverable", 1) ]

let%test "a printable already in the new format, or none, is left alone" =
  let r =
    migrate
      [
        ("deliverables/printable/printable.html", "<section>{{ printable.version }}</section>");
        ("deliverables/printable/listing.md", "# Listing: X\n## AI\nText: none\n");
      ]
      ~config:{|{"title":"T","deliverables":{"printable":{"sell":"bundle"}}}|}
  in
  r = empty

let%test "a role an action writes stops the write at its line; the Go view's gone fields too" =
  let r =
    migrate
      [
        ( "deliverables/printable/printable.html.tmpl",
          "<section class=\"page\">\n\
           <p data-role=\"{{if .Version}}cut{{end}}\">{{.Promise}}</p></section>" );
      ]
  in
  rule_ids r = [ ("migrate.template", 2); ("migrate.template", 2) ]

let%test "an axis lfm cannot name is a config error at its line; a plain one is quiet" =
  let r =
    migrate
      [
        ( "deliverables/printable/concept.md",
          "# Printable: X\n## Editions\n- Sizes: a4\n- 2nd: a, b\n- Start day: monday, sunday\n" );
        ("deliverables/printable/printable.html.tmpl", "<section></section>");
      ]
  in
  rule_ids r = [ ("migrate.config", 4) ]
  && List.assoc_opt "printable" r.config
     = Some
         (`Assoc
            [
              ("papers", `List [ `String "a4" ]);
              ("variants", `Assoc [ ("start_day", `List [ `String "monday"; `String "sunday" ]) ]);
              ("name", `String "X");
            ])

let%fixture deck_src =
  "---\n\
   title: Briefing\n\
   ---\n\
   # Hygiene\n\n\
   - - -\n\n\
   ## Why\n\n\
   ----\n\n\
   ::: notes\n\
   Say why.\n\
   :::\n\n\
   ```\n\
   - - -\n\
   ```\n\
   Text\n\
   ----\n"

let%test "documents and decks: papers by language, dash rules as slide breaks, unused Look lines go"
    =
  let r =
    migrate
      ~config:
        {|{"title":"T","deliverables":{"deck":{"sell":"bundle","papers":["a4"]},"document":{"sell":"bundle","papers":{"de":["a4"]}}}}|}
      [
        ("deliverables/deck/de/briefing.md", deck_src);
        ("deliverables/deck/en/briefing.md", "# Briefing\n");
        ( "deliverables/deck/concept.md",
          "# Decks: X\n\
           ## Look\n\
           Text font: Nexa\n\
           Paragraphs: spaced\n\
           - Line height: 1.2\n\
           Accent: #000000\n" );
        ("deliverables/deck/drafts/old.md", "x");
        ("deliverables/document/de/letter.md", "# Letter\n\n- - -\n");
      ]
  in
  written r "deliverables/deck/de/briefing.md"
  = Some
      "---\n\
       title: Briefing\n\
       ---\n\
       # Hygiene\n\n\
       ---\n\n\
       ## Why\n\n\
       ---\n\n\
       ::: notes\n\
       Say why.\n\
       :::\n\n\
       ```\n\
       - - -\n\
       ```\n\
       Text\n\
       ----\n"
  && written r "deliverables/deck/concept.md"
     = Some "# Decks: X\n## Look\nText font: Nexa\nAccent: #000000\n"
  && written r "deliverables/document/de/letter.md" = None
  && r.config
     = [
         ( "deck",
           `Assoc
             [
               ("papers", `Assoc [ ("de", `List [ `String "a4" ]); ("en", `List [ `String "a4" ]) ]);
             ] );
       ]
  && rule_ids r = [ ("migrate.deliverable", 1) ]

let%test
    "a bundle that sold on the page and in shops is the agent's choice; in a bundle it is quiet" =
  let listing = "# Listing: Kit\n## Title\nKit\n## AI\nText: none\n" in
  let r =
    migrate
      ~config:
        {|{"title":"T","deliverables":{"bundle":{"name":"Kit"},"spreadsheet":{"sell":"bundle"}}}|}
      [
        ("deliverables/bundle/listing.md", listing); ("deliverables/spreadsheet/listing.md", listing);
      ]
  in
  r.ops = [] && rule_ids r = [ ("migrate.deliverable", 1) ]

let%test "a book: its listing in the shop format, its config without Go's keys, its cover by name" =
  let r =
    migrate
      ~config:
        {|{"title":"T","deliverables":{"book":{"kind":"fiction","formats":["epub"],"author":"A"}}}|}
      [
        ( "deliverables/book/concept.md",
          "# Book: X\n\
           ## Imagery\n\
           | Image | Chapter | Job | Art direction | File |\n\
           | --- | --- | --- | --- | --- |\n\
           | Front | - | cover | dark | [front](images/front.png) |\n" );
        ("deliverables/book/images/front.png", "PNG");
        ("deliverables/book/fonts/a.woff2", "W");
        ( "deliverables/book/listing.md",
          "# Listing: The Ledger\n\n\
           ## Description\n\
           A story.\n\n\
           ## Short description\n\
           Short.\n\n\
           ## Keywords\n\
           - k\n\n\
           ## Tags\n\
           - t\n\n\
           ## Prices\n\
           - Ebook: 7.99 EUR, 8.99 USD\n\
           - Paperback: 14.99 EUR\n\n\
           ## AI\n\
           Text: none\n\
           Statement: none.\n" );
      ]
  in
  written r "deliverables/book/listing.md"
  = Some
      "# Listing: The Ledger\n\n\
       ## Title\n\
       The Ledger\n\n\
       ## Description\n\
       A story.\n\n\
       ## Tags\n\
       - t\n\n\
       ## Price\n\
       7.99 EUR\n\n\
       ## AI\n\
       Text: none\n"
  && written r "deliverables/book/images/cover.png" = Some "PNG"
  && List.mem (Remove "deliverables/book/images/front.png") r.ops
  && List.mem (Remove "deliverables/book/fonts") r.ops
  && r.config
     = [ ("book", `Assoc [ ("kind", `Null); ("formats", `Null); ("sell", `String "page") ]) ]
  && rule_ids r = [ ("migrate.deliverable", 1) ]

(* The owner's shop, beside this repository, when it is there: every page's deliverables migrate
   without an exception. *)
let%test_unit
    "every deliverable of the shop migrates [budget 600ms: 23 pages, 23 printables of up to 72 \
     pages translated]" =
  let cwd = Sys.getcwd () in
  let root =
    match Text.find ~from:0 cwd "/_build/" with Some k -> String.sub cwd 0 k | None -> cwd
  in
  let shop = Filename.dirname root // "gastrorocket-shop" // "pages" in
  if is_dir shop then begin
    let rec pages d acc =
      if List.mem (Filename.basename d) [ "qa"; "deliverables"; "output"; "node_modules" ] then acc
      else
        let acc =
          if Sys.file_exists (d // "lfm.json") && is_dir (d // "deliverables") then d :: acc
          else acc
        in
        List.fold_left
          (fun acc n -> if is_dir (d // n) then pages (d // n) acc else acc)
          acc (Fs.entries d)
    in
    let failed = ref [] and counts = Hashtbl.create 8 in
    List.iter
      (fun d ->
        match page ~dir:d ~language:"de" with
        | r ->
            List.iter
              (fun (rule, (f : Translate.finding)) ->
                let kind =
                  match String.split_on_char '/' f.file with _ :: k :: _ -> k | _ -> f.file
                in
                let key = kind ^ " " ^ Rule_id.to_string (Rule.id rule) in
                Hashtbl.replace counts key
                  (1 + Option.value ~default:0 (Hashtbl.find_opt counts key)))
              r.findings
        | exception e -> failed := (d ^ ": " ^ Printexc.to_string e) :: !failed)
      (pages shop []);
    if !failed <> [] then
      failwith
        (String.concat "\n"
           (List.rev !failed
           @ List.map
               (fun (k, n) -> Printf.sprintf "%s: %d" k n)
               (List.sort compare (List.of_seq (Hashtbl.to_seq counts)))))
  end
