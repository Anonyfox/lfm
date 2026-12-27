(* The copy family on pages (section 13): the shared engine's rules over the page's copy, read block
   by block from the browser's tree; the project's bans and requirements; placeholders left in; and
   actions named by a generic label. Quotations, code, hidden and inert content and everything under
   data-reason are not the page's own copy. *)
open Lfm_base

(* ── Rules ── *)

let engine_rules =
  List.map
    (fun (r : Copy_data.rule) ->
      let help =
        Printf.sprintf "%s when %scopy shows this: %s. %s"
          (if r.error then "Errors" else "Warns")
          (match r.kind with Dash -> "German " | _ -> "")
          r.reason r.fix
      in
      let summary = r.reason ^ "." in
      ( r.id,
        ( (if r.error then Rule.define r.id summary ~help
           else Rule.define r.id ~severity:Severity.Warning summary ~help),
          r ) ))
    Copy_data.rules

let tells =
  Rule.define "copy.tells" ~severity:Severity.Warning
    "Copy avoids stock phrases and repeated sales constructions."
    ~help:
      "Warns for English and German stock phrases of generated copy (\"unlock your full \
       potential\", \"in der heutigen schnelllebigen Welt\"), constructions it repeats (not just … \
       but, nicht nur … sondern) from their second use, and four or more prose em dashes above one \
       per hundred words outside German copy. Visitors recognise these as unedited machine text. \
       Say the concrete fact instead. copyAllow in lfm.json justifies a phrase with a reason."

let config =
  Rule.define "copy.config" "copyBans, copyRequires and copyAllow say what they mean."
    ~help:
      "Errors for a copyBans, copyRequires or copyAllow entry lfm cannot apply: a missing or \
       doubled phrase, regex or snippet, a regex or selector lfm cannot read, a count that \
       contradicts itself, an unknown severity or rule. An entry that cannot be applied would \
       silently check nothing. Fix the entry at the key the finding names; docs/config.md lists \
       every field."

let allowable = "copy.tells" :: List.map (fun (r : Copy_data.rule) -> r.id) Copy_data.rules

let banned =
  Rule.define "copy.banned" "Copy avoids the wording the project bans."
    ~help:
      "Errors for copy that matches a copyBans entry in lfm.json with severity error: a phrase \
       (whole words) or a regex, optionally only inside a CSS selector. The project decided it \
       never wants this wording. Replace it, using the entry's hint, or change copyBans."

let avoided =
  Rule.define "copy.avoided" ~severity:Severity.Warning
    "Copy avoids the wording the project discourages."
    ~help:
      "Warns for copy that matches a copyBans entry in lfm.json with severity warning. The project \
       prefers other wording here. Replace it, using the entry's hint, or change copyBans."

let ban_rule (b : Page.ban) = if b.error then banned else avoided

let ban_message (b : Page.ban) found =
  ( Printf.sprintf "The project %s this wording: %s."
      (if b.error then "bans" else "discourages")
      (Text.quote found),
    if b.hint <> "" then b.hint else "Replace it with a concrete fact." )

let required =
  Rule.define "copy.required" "Each page holds the copy and markup the project requires."
    ~help:
      "Errors when a page does not hold a copyRequires entry of lfm.json, with severity error, the \
       number of times it asks for: a phrase or regex in the copy (optionally inside a selector), \
       or a snippet or regex in the HTML (optionally before </head> or </body>). Required copy and \
       integrations must survive every change to the page. Add or remove occurrences, or change \
       copyRequires."

let wanted =
  Rule.define "copy.wanted" ~severity:Severity.Warning
    "Each page holds the copy and markup the project asks for."
    ~help:
      "Warns when a page does not hold a copyRequires entry of lfm.json with severity warning the \
       number of times it asks for. Add or remove occurrences, or change copyRequires."

let placeholder =
  Rule.define "copy.placeholder" ~severity:Severity.Warning
    "No template filler is left in the page."
    ~help:
      "Warns for lorem ipsum, TODO, TBD and FIXME markers, \"your headline here\", [insert …] \
       filler and labels of a picture still to come (\"Photo placeholder: …\", \"Foto folgt\", in \
       8 languages) in visible text, alternative text, the title and the description metadata. \
       Filler that ships reads as an unfinished or generated page, and search and share previews \
       show it first. Replace each with the real content, or remove the empty frame; code and file \
       names are left alone."

let cadence =
  Rule.define "copy.cadence" ~severity:Severity.Warning
    "Headings do not repeat the \"Two words. Two more.\" beat."
    ~help:
      "Warns when two or more different headings of a page are built only of short sentences with \
       full stops: two or more sentences of at most six words each. One such heading can be a \
       decision; repeated, it is the slogan rhythm generated pages share, and it says little about \
       the offer. Say in one sentence what the section holds, and keep the beat for the one line \
       that earns it. Mark a deliberate one with data-reason."

let actions =
  Rule.define "copy.actions" ~severity:Severity.Warning
    "Links and buttons say what happens, not just \"Learn more\"."
    ~help:
      "Warns for links, buttons and summaries whose whole name is a generic label such as \"Learn \
       more\", \"Click here\", \"Get started\", \"Submit\", \"Mehr erfahren\" or \"Absenden\"; \
       longer names that include such words pass. Visitors scanning the page and assistants \
       choosing an action cannot tell what these do or cost. Name the next step and its outcome, \
       and say when it leads to payment."

let rules =
  (config :: tells :: List.map (fun (_, (r, _)) -> r) engine_rules)
  @ [ banned; avoided; required; wanted; placeholder; cadence; actions ]

(* ── Segments: the page's copy, block by block ── *)

(* The first element that satisfies [p], in document order. *)
let first d p =
  let n = Dom.length d in
  let rec go i = if i >= n then None else if p i then Some i else go (i + 1) in
  go 0

type segment = {
  el : int;
  text : string;
  timed : bool;  (** Holds a dated <time>: a record, not prose. *)
}

let blocks =
  [
    "address";
    "article";
    "aside";
    "button";
    "caption";
    "dd";
    "details";
    "dialog";
    "div";
    "dl";
    "dt";
    "fieldset";
    "figcaption";
    "figure";
    "footer";
    "form";
    "h1";
    "h2";
    "h3";
    "h4";
    "h5";
    "h6";
    "header";
    "label";
    "legend";
    "li";
    "main";
    "nav";
    "ol";
    "option";
    "p";
    "section";
    "summary";
    "table";
    "td";
    "th";
    "tr";
    "ul";
  ]

let roles d i = Text.words (String.lowercase_ascii (Option.value ~default:"" (Dom.attr d i "role")))

(* Not the page's own copy: hidden, inert, an image's presentational content, someone else's words
   or code. Justified copy (data-reason) is read apart: some rules cannot be exempted. *)
let skip ~quotes d i =
  Dom.foreign d i
  || (match Dom.name d i with
    | "script" | "style" | "template" | "noscript" | "code" | "pre" | "kbd" | "samp" | "textarea"
    | "select" ->
        true
    | "blockquote" | "q" -> not quotes
    | _ -> false)
  || Readable.never_shown (Dom.name d i) (Dom.attrs d i)
  || Dom.has d i "inert"
  || Strings.mem "img" (roles d i)

(* Furniture every page repeats, left out of the site rules and copy.machine: what a _shared
   component wrote, header, footer and navigation landmarks, and data-lfm-shared. *)
let shared d i =
  (let f = (Dom.at d i).file in
   Text.contains f "/_shared/" || String.starts_with ~prefix:"_shared/" f)
  || Text.one_of (Dom.name d i) [ "header"; "footer"; "nav" ]
  || Dom.has d i "data-lfm-shared"
  || List.exists (fun r -> Text.one_of r [ "banner"; "contentinfo"; "navigation" ]) (roles d i)

let segments ?(quotes = false) ?(tables = false) ?(furniture = true) ?(reasoned = false) ?scope d =
  match first d (fun i -> Dom.name d i = "body" && not (Dom.foreign d i)) with
  | None -> []
  | Some body ->
      let out = ref [] and b = Buffer.create 256 and owner = ref body and timed = ref false in
      let flush () =
        let t = Text.squash (Buffer.contents b) in
        if t <> "" then out := { el = !owner; text = t; timed = !timed } :: !out;
        Buffer.clear b;
        timed := false
      in
      (* Text is kept where it is in scope and, by [reasoned], inside or outside data-reason. *)
      let rec walk i included =
        let keep = included && Dom.reasoned d i = reasoned in
        let next = ref (Dom.first_child d i) in
        let rec nodes = function
          | [] -> ()
          | n :: rest ->
              (match n with
              | Lfm_html.Html.Text s -> if keep then Buffer.add_string b (Lfm_html.Html.unescape s)
              | Lfm_html.Html.Origin (_, kids) -> nodes kids
              | Lfm_html.Html.Element _ ->
                  let c = !next in
                  if c >= 0 then begin
                    next := Dom.next_sibling d c;
                    let table =
                      tables
                      && (Dom.name d c = "table"
                         || List.exists (fun r -> r = "table" || r = "grid") (roles d c))
                    in
                    if (not furniture) && shared d c then Buffer.add_char b ' '
                    else if not (skip ~quotes d c || table) then begin
                      let selected =
                        included
                        || match scope with Some s -> Selector.matches d s c | None -> false
                      in
                      if Dom.name d c = "time" && Dom.has d c "datetime" && selected then
                        timed := true;
                      if
                        Strings.mem (Dom.name d c) blocks
                        || selected <> included
                        || Dom.reasoned d c <> Dom.reasoned d i
                      then begin
                        Buffer.add_char b ' ';
                        flush ();
                        let parent = !owner in
                        owner := c;
                        walk c selected;
                        flush ();
                        owner := parent
                      end
                      else begin
                        if Dom.name d c = "br" && keep then Buffer.add_char b ' ';
                        walk c selected
                      end
                    end
                  end
              | _ -> ());
              nodes rest
        in
        nodes (Dom.children d i)
      in
      let included =
        match scope with
        | None -> true
        | Some s ->
            let rec up i = i >= 0 && (Selector.matches d s i || up (Dom.parent d i)) in
            up body
      in
      if (not (skip ~quotes d body)) && (furniture || not (shared d body)) then walk body included;
      flush ();
      List.rev !out

(* The page's own copy as the copy rules read it, walked once per page for every rule that needs it. *)
(* The copy as written. On paper a loop prints the same text on many pages, written once: each
   distinct text counts once, as the author wrote it. *)
let written c segs =
  if Ctx.paper c = None then segs
  else
    let seen = Hashtbl.create 64 in
    List.filter
      (fun s ->
        (not (Hashtbl.mem seen s.text))
        &&
        (Hashtbl.replace seen s.text ();
         true))
      segs

let page_segments = Ctx.Fact.v "copy.segments" (fun c -> written c (segments (Ctx.dom c)))

(* Whether any element is under data-reason: justified copy is walked for only where there is some. *)
let any_reasoned d =
  let n = Dom.length d in
  let rec go i = i < n && (Dom.reasoned d i || go (i + 1)) in
  go 0

(* ── The engine's rules, bans and requirements ── *)

let times = function
  | 0 -> "0 times"
  | 1 -> "once"
  | 2 -> "twice"
  | n -> Printf.sprintf "%d times" n

(* HTML elements by interned tag: an integer compare, and a misspelt name fails at start-up. *)
let t_title = Tag.v "title"
let t_a = Tag.v "a"
let page_language = Head.lang

(* A hit of the shared engine as a finding: its rule, message and fix. *)
(* The copy engine's answer; one it could not give is a finding, never a clean page. *)
let answered c = function
  | Ok l -> l
  | Error e ->
      Ctx.report c Base_rules.internal
        ("The copy rules could not run: " ^ e)
        ~fix:"Report this to lfm with the page.";
      []

let engine_finding (h : Copy_engine.hit) =
  match Strings.assoc_opt h.rule engine_rules with
  | Some (r, data) -> (r, Printf.sprintf "%s: %s." data.reason (Text.quote h.text), data.fix)
  | None -> (tells, h.text, "Say the concrete fact, capability or situation instead.")

(* A hit in copy whose author documented a reason (data-reason) that still counts: a leaked prompt
   or model disclaimer, which no reason excuses. *)
let unexcused (h : Copy_engine.hit) =
  if h.rule = "copy.internal-leak" then
    let r, data = Strings.assoc h.rule engine_rules in
    Some
      ( r,
        Printf.sprintf "%s, and data-reason cannot excuse it: %s." data.reason (Text.quote h.text),
        data.fix )
  else None

let engine_check =
  Check.page "copy" ~media:Check.Both
    (rules |> List.filter (fun r -> r != placeholder && r != cadence && r != actions && r != config))
    (fun c ->
      let d = Ctx.dom c in
      let copy = (Ctx.page c).copy in
      let segs = Ctx.Fact.get c page_segments in
      (* The title and description metadata are copy too, but not prose for rhythm and repeats. *)
      let metas ~reasoned =
        let seen = Hashtbl.create 4 in
        (* The titles, then the metas that carry copy, in document order. *)
        let carriers =
          List.filter_map
            (fun i -> if Dom.is d i t_title then Some (i, Dom.text d i) else None)
            (List.init (Dom.length d) Fun.id)
          @ List.filter_map
              (fun (k, i) ->
                if Text.one_of k [ "description"; "og:description"; "og:title" ] then
                  Option.map (fun t -> (i, t)) (Dom.attr d i "content")
                else None)
              (Head.metas c)
          |> List.sort (fun (a, _) (b, _) -> compare a b)
        in
        List.filter_map
          (fun (i, t) ->
            if String.trim t <> "" && (not (Hashtbl.mem seen t)) && Dom.reasoned d i = reasoned then (
              Hashtbl.replace seen t ();
              Some { el = i; text = Text.squash t; timed = false })
            else None)
          carriers
      in
      let all = Array.of_list (segs @ metas ~reasoned:false) in
      let texts = Array.map (fun s -> s.text) all in
      let prose = List.length segs in
      let sentence_blocks = Array.mapi (fun k s -> k < prose && not s.timed) all in
      let lang = Copy_engine.language (page_language c) (String.concat " " (Array.to_list texts)) in
      List.iter
        (fun (h : Copy_engine.hit) ->
          let r, message, fix = engine_finding h in
          Ctx.report c r ~el:all.(h.block).el message ~fix)
        (answered c (Copy_engine.analyze ~allow:copy.allow ~sentence_blocks ~lang texts));
      (* data-reason cannot excuse a leaked prompt or model disclaimer. *)
      let justified =
        if any_reasoned d then Array.of_list (segments ~reasoned:true d @ metas ~reasoned:true)
        else [||]
      in
      if justified <> [||] then
        List.iter
          (fun (h : Copy_engine.hit) ->
            Option.iter
              (fun (r, message, fix) -> Ctx.report c r ~el:justified.(h.block).el message ~fix)
              (unexcused h))
          (answered c (Copy_engine.analyze ~lang (Array.map (fun s -> s.text) justified)));
      (* Bans: each over the copy, or over the copy inside its selector. *)
      List.iter
        (fun (b : Page.ban) ->
          let segs =
            match b.scope with
            | Some s -> Array.of_list (written c (segments ~scope:s d))
            | None -> all
          in
          List.iter
            (fun (_, block, found) ->
              let message, fix = ban_message b found in
              Ctx.report c (ban_rule b) ~el:segs.(block).el message ~fix)
            (answered c (Copy_engine.bans [ b.ban ] (Array.map (fun s -> s.text) segs))))
        copy.bans;
      (* Requirements: counted in the copy, or in the page's bytes; each page of the site holds them,
         a printed document is none. *)
      if Ctx.paper c = None then
        List.iter
          (fun (r : Page.require) ->
            let count =
              match r.target with
              | Markup { what; before } -> (
                  let raw = (Ctx.page c).bytes in
                  let raw =
                    match before with
                    | Some at -> (
                        let tag = match at with `Head -> "</head>" | `Body -> "</body>" in
                        match Text.find (String.lowercase_ascii raw) tag with
                        | Some k -> String.sub raw 0 k
                        | None -> raw)
                    | None -> raw
                  in
                  match what with
                  | `Snippet s | `Phrase s ->
                      let rec n k acc =
                        match Text.find ~from:k raw s with
                        | Some j -> n (j + String.length s) (acc + 1)
                        | None -> acc
                      in
                      if s = "" then 0 else n 0 0
                  | `Regex re -> (
                      match Lfm_native.Regex.scan [ re ] [ raw ] with
                      | Ok [| Ok [| ms |] |] -> List.length ms
                      | _ -> 0))
              | Copy { what; scope } ->
                  let segs =
                    match scope with
                    | Some s -> Array.of_list (written c (segments ~scope:s d))
                    | None -> all
                  in
                  let ban =
                    match what with
                    | `Regex re -> { Copy_engine.phrase = ""; regex = re }
                    | `Phrase p -> { phrase = p; regex = "" }
                  in
                  List.length
                    (answered c (Copy_engine.bans [ ban ] (Array.map (fun s -> s.text) segs)))
            in
            let ok, expected =
              match r.count with
              | Exactly e -> (count = e, "exactly " ^ times e)
              | Range { min; max = Some hi } ->
                  (count >= min && count <= hi, Printf.sprintf "between %d and %d times" min hi)
              | Range { min; max = None } -> (count >= min, "at least " ^ times min)
            in
            if not ok then
              let kind, entry =
                match r.target with
                | Copy { what = `Phrase p; _ } | Markup { what = `Phrase p; _ } -> ("phrase", p)
                | Copy { what = `Regex x; _ } | Markup { what = `Regex x; _ } -> ("regex", x)
                | Markup { what = `Snippet s; _ } -> ("snippet", s)
              in
              Ctx.report c
                (if r.error then required else wanted)
                (Printf.sprintf "The project %s the %s %s %s on each page; this page has it %s."
                   (if r.error then "requires" else "asks for")
                   kind (Text.quote entry) expected (times count))
                ~fix:
                  (if r.hint <> "" then r.hint
                   else "Add or remove occurrences, or change copyRequires in lfm.json."))
          copy.requires)

(* ── copy.placeholder ── *)

(* File names (hero.jpg, a/b.css) are no filler, whatever their letters spell. *)
let without_file_names s =
  let n = String.length s in
  let b = Buffer.create n and i = ref 0 in
  let word c =
    (c >= 'a' && c <= 'z')
    || (c >= 'A' && c <= 'Z')
    || (c >= '0' && c <= '9')
    || c = '_' || c = '-' || c = '/'
    || Char.code c >= 128
  in
  while !i < n do
    if word s.[!i] then begin
      let a = !i in
      while !i < n && (word s.[!i] || (s.[!i] = '.' && !i + 1 < n && word s.[!i + 1])) do
        incr i
      done;
      let token = String.sub s a (!i - a) in
      if not (String.contains token '.') then Buffer.add_string b token
    end
    else (
      Buffer.add_char b s.[!i];
      incr i)
  done;
  Buffer.contents b

(* Matched folded to ASCII, so in any case (Lfm_lang.Fold); TODO, TBD and FIXME count only in
   capitals, which [placeholders] checks in the text itself. *)
let placeholder_patterns =
  let any l = "(?:" ^ String.concat "|" l ^ ")" in
  let open Lfm_lang.Placeholder in
  [
    {|\b|} ^ any (phrases ~names:true) ^ {|\b|};
    {|\b|} ^ any unfinished ^ {|\b|};
    {|\[|} ^ any bracketed ^ {|\b[^\]]{0,40}\]|};
    Lfm_lang.Pack.(pattern "photo-to-come" (entries ~lang:"" "photo-to-come"));
  ]

let folded_placeholders = Lfm_lang.Fold.once placeholder_patterns
let marker = 1
let photo = 3

(* What follows the label of a picture still to come: nothing, a mark, or the description it labels
   ("Photo placeholder A line of runners"), which markup may join to it without a space. More words
   of the same phrase are something else: "Image placeholders", "Image placeholder generator". *)
let labels_a_photo text stop =
  let n = String.length text in
  let rec skip i = if i < n && text.[i] = ' ' then skip (i + 1) else i in
  let i = skip stop in
  i = n
  ||
  let cp = Utf8.code text i in
  (not (Utf8.word cp))
  || (cp >= 0x30 && cp <= 0x39)
  || (Utf8.lower_cp cp <> cp && List.length (Lfm_lang.Split.words (String.sub text i (n - i))) >= 3)

let placeholder_fix =
  "Replace it with the real content; filler reads as an unfinished page, and search and share \
   previews show it."

(* Each text's first placeholder, by index; a placeholder already found in an earlier text is not
   told again. *)
let placeholders ?(photos = true) (texts : string array) =
  let texts = Array.map without_file_names texts in
  match Lfm_lang.Fold.scan (folded_placeholders ()) (Array.to_list texts) with
  | Error _ -> []
  | Ok found ->
      let found =
        Array.mapi
          (fun i r ->
            let only keep = Result.map (Array.mapi (fun k -> List.filter (keep texts.(k)))) r in
            if i = marker then
              only (fun text (a, b) ->
                  let m = String.sub text a (b - a) in
                  String.uppercase_ascii m = m)
            else if i = photo then only (fun text (_, b) -> photos && labels_a_photo text b)
            else r)
          found
      in
      let seen = Hashtbl.create 4 in
      List.filter_map
        (fun k ->
          match
            Array.find_map
              (function
                | Ok per -> (
                    match per.(k) with
                    | (a, b) :: _ -> Some (String.sub texts.(k) a (b - a))
                    | [] -> None)
                | Error _ -> None)
              found
          with
          | Some m when not (Hashtbl.mem seen m) ->
              Hashtbl.replace seen m ();
              Some (k, m)
          | _ -> None)
        (List.init (Array.length texts) Fun.id)

let placeholder_check =
  Check.page "copy.placeholder" ~media:Check.Both [ placeholder ] (fun c ->
      let d = Ctx.dom c in
      let places =
        List.map (fun s -> (s.el, "text", s.text)) (Ctx.Fact.get c page_segments)
        @ List.filter_map
            (fun i ->
              if Dom.in_template d i || Dom.foreign d i then None
              else
                match Dom.name d i with
                | "img" | "area" ->
                    Option.map (fun a -> (i, "alternative text", a)) (Dom.attr d i "alt")
                | "input"
                  when Text.equal_ci (Option.value ~default:"" (Dom.attr d i "type")) "image" ->
                    Option.map (fun a -> (i, "alternative text", a)) (Dom.attr d i "alt")
                | "title" -> Some (i, "title", Dom.text d i)
                | _ when Strings.mem "img" (roles d i) ->
                    Option.map (fun a -> (i, "alternative text", a)) (Dom.attr d i "aria-label")
                | "meta" ->
                    let k =
                      String.lowercase_ascii
                        (Option.value ~default:"" (Dom.attr d i "name")
                        ^ Option.value ~default:"" (Dom.attr d i "property"))
                    in
                    if
                      k = "description"
                      || String.ends_with ~suffix:":description" k
                      || String.ends_with ~suffix:":title" k
                      || String.ends_with ~suffix:":alt" k
                    then Option.map (fun t -> (i, "metadata", t)) (Dom.attr d i "content")
                    else None
                | _ -> None)
            (List.init (Dom.length d) Fun.id)
      in
      let places = Array.of_list places in
      List.iter
        (fun (k, m) ->
          let el, what, _ = places.(k) in
          Ctx.report c placeholder ~el
            (Printf.sprintf "Placeholder %s left in the page: %s." what (Text.quote m))
            ~fix:placeholder_fix)
        (* A printed form or album leaves room for the buyer's own photo, and says so. *)
        (placeholders ~photos:(Ctx.paper c = None) (Array.map (fun (_, _, t) -> t) places)))

(* ── copy.cadence ── *)

let heading_name n = String.length n = 2 && n.[0] = 'h' && n.[1] >= '1' && n.[1] <= '6'

(* "Good beer. No hurry.": two or more sentences, each of at most six words and a full stop. *)
let beat ~lang text =
  match Lfm_lang.Split.sentence_texts ~lang text with
  | [] | [ _ ] -> false
  | l ->
      List.for_all
        (fun s ->
          let n = List.length (Lfm_lang.Split.words s) in
          n >= 1 && n <= 6 && String.ends_with ~suffix:"." s
          && not (String.ends_with ~suffix:".." s))
        l

let cadence_check =
  Check.page "copy.cadence" ~media:Check.Both [ cadence ] (fun c ->
      let d = Ctx.dom c and lang = page_language c in
      let seen = Hashtbl.create 4 in
      let hits =
        List.filter
          (fun s ->
            (not (Dom.foreign d s.el))
            && heading_name (Dom.name d s.el)
            && beat ~lang s.text
            && (not (Hashtbl.mem seen s.text))
            &&
            (Hashtbl.replace seen s.text ();
             true))
          (Ctx.Fact.get c page_segments)
      in
      match hits with
      | first :: second :: _ ->
          Ctx.report c cadence ~el:first.el
            (Printf.sprintf "%d headings are built of short sentences with full stops: %s, %s%s."
               (List.length hits) (Text.quote first.text) (Text.quote second.text)
               (if List.compare_length_with hits 2 > 0 then ", …" else ""))
            ~fix:"Say in one sentence what each section holds; keep this beat for one line at most."
      | _ -> ())

(* ── Links pasted from a chat assistant ── *)

(* The leak rule's other half: its markers in text are the engine's, in addresses these. *)
let pasted_links_check =
  let leak, data = Strings.assoc "copy.internal-leak" engine_rules in
  Check.page "copy.pasted-links" ~media:Check.Both [ leak ] (fun c ->
      let d = Ctx.dom c in
      let seen = Hashtbl.create 4 in
      for i = 0 to Dom.length d - 1 do
        if Dom.is d i t_a && not (Dom.in_template d i) then
          match Option.bind (Dom.attr d i "href") Lfm_lang.Residue.in_link with
          | Some found when not (Hashtbl.mem seen found) ->
              Hashtbl.replace seen found ();
              Ctx.report c leak ~el:i
                (Printf.sprintf "%s: a link holds %s." data.reason (Text.quote found))
                ~fix:"Link the page's own address, without what the assistant added."
          | _ -> ()
      done)

(* ── copy.actions ── *)

(* The page's language as the copy rules read it: its tag, else the language its copy is written in. *)
let language =
  Ctx.Fact.v "copy.language" (fun c ->
      Copy_engine.language (page_language c)
        (String.concat " " (List.map (fun s -> s.text) (Ctx.Fact.get c page_segments))))

(* A language's generic labels ([actions] of its pack, every pack's for a language without one),
   folded once, as one pattern that matches a whole label. *)
let generic =
  Lfm_lang.Once.table (fun key ->
      let lang = if key = "" then "und" else key in
      Some
        (Lfm_lang.Fold.patterns
           [ Lfm_lang.Pack.pattern "actions" (Lfm_lang.Pack.entries ~lang "actions") ]))

let generic_labels lang =
  Option.get (generic (if Lfm_lang.Pack.known lang then Lang_tag.primary lang else ""))

(* A label without what may follow it: spaces, full stops, exclamation marks and arrows. *)
let rec trim_label s =
  let n = String.length s in
  if n = 0 then s
  else
    match s.[n - 1] with
    | ' ' | '.' | '!' | '>' -> trim_label (String.sub s 0 (n - 1))
    | _ -> (
        match
          List.find_opt
            (fun suffix -> String.ends_with ~suffix s)
            [ "\xe2\x86\x92"; "\xe2\x80\xba"; "\xc2\xbb"; "\xc2\xa0" ]
        with
        | Some suffix -> trim_label (String.sub s 0 (n - String.length suffix))
        | None -> s)

(* No generic label is longer than this, normalised; a name longer than three times as much past its
   trimmed end cannot be one either, since normalising shortens a character to no less than a third
   of its bytes. *)
let longest_generic = 40

let actions_check =
  Check.elements "copy.actions"
    ~media:(Check.Screen "nothing on paper is interactive, focused or announced") [ actions ]
    ~tags:[ "a"; "button"; "input"; "summary" ] (fun c ->
      let d = Ctx.dom c in
      let names = ref [] in
      let visit i =
        let kind = String.lowercase_ascii (Option.value ~default:"" (Dom.attr d i "type")) in
        let applies =
          match Dom.name d i with
          | "a" -> Dom.has d i "href"
          | "input" -> kind = "submit" || kind = "button"
          | _ -> true
        in
        if
          applies
          && (not (Dom.inactive d i))
          && (not (Dom.reasoned d i))
          && not (A11y.unexposed d i)
        then begin
          let name =
            if Dom.name d i = "input" then
              String.lowercase_ascii (String.trim (Option.value ~default:"" (Dom.attr d i "value")))
            else
              let raw = Text.squash (A11y.control_name c i) in
              if String.length (trim_label raw) > 3 * longest_generic then raw
              else trim_label (Lfm_lang.Split.normalise raw)
          in
          if name <> "" && String.length name <= longest_generic then names := (i, name) :: !names
        end
      in
      (* Every name at once, in document order, through the language's one pattern. *)
      let finish () =
        let named = Array.of_list (List.rev !names) in
        if named <> [||] then
          match
            Lfm_lang.Fold.scan
              (generic_labels (Ctx.Fact.get c language))
              (Array.to_list (Array.map snd named))
          with
          | Ok [| Ok per |] ->
              let seen = Hashtbl.create 4 in
              Array.iteri
                (fun k (i, name) ->
                  if per.(k) <> [] && not (Hashtbl.mem seen name) then begin
                    Hashtbl.replace seen name ();
                    Ctx.report c actions ~el:i
                      (Printf.sprintf "The action %s says nothing about what happens."
                         (Text.quote name))
                      ~fix:
                        "Name the next step and its outcome: \"See your sun plan\", \"Buy the \
                         guide for 12 €\", \"Send the request\"."
                  end)
                named
          | Error e | Ok [| Error e |] ->
              Ctx.report c Base_rules.internal
                ("copy.actions could not run: " ^ e)
                ~fix:"Report this to lfm with the page."
          | Ok _ -> ()
      in
      { visit; finish })

let checks = [ engine_check; placeholder_check; cadence_check; pasted_links_check; actions_check ]

(* ── Tests ── *)

let%fixture found ?(copy = Page.no_copy) s =
  match Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = s; charset = Some "utf-8" }) ] with
  | Ok [ ((), Ok doc) ] ->
      Engine.run (Engine.plan checks) (Page.v ~copy ~file:"p" ~bytes:s doc.nodes)
      |> List.map (fun (f : Diagnostic.t) -> (Rule_id.to_string f.rule, f.message))
  | _ -> []

let%fixture has l rule part = List.exists (fun (r, m) -> r = rule && Text.contains m part) l
let%fixture none l rule = not (List.exists (fun (r, _) -> r = rule) l)

let%test "segments: blocks apart, quotations, code, hidden and justified copy left out" =
  match
    Lfm_native.Html5.parse
      [
        ( (),
          {
            Lfm_native.Html5.bytes =
              {|<body><p>One <b>two</b><br>three</p><blockquote>quoted</blockquote><code>x()</code><p hidden>h</p><div data-reason="R1: kept">kept</div><ul><li>a</li><li>b</li></ul><footer>f</footer></body>|};
            charset = Some "utf-8";
          } );
      ]
  with
  | Ok [ ((), Ok doc) ] ->
      let d = Dom.build doc.nodes in
      List.map (fun s -> s.text) (segments d) = [ "One two three"; "a"; "b"; "f" ]
      && List.map (fun s -> s.text) (segments ~quotes:true d)
         = [ "One two three"; "quoted"; "a"; "b"; "f" ]
      && List.map (fun s -> s.text) (segments ~furniture:false d) = [ "One two three"; "a"; "b" ]
  | _ -> false

let%test "the engine on a page, with its language, title and metadata" =
  has
    (found
       {|<html lang="en"><head><title>Unlock your full potential</title></head><body><p>Fine words.</p></body></html>|})
    "copy.tells" "stock phrase"
  && has
       (found {|<html lang="de"><body><p>Ein atemberaubender Blick.</p></body></html>|})
       "copy.superlative" "atemberaubend"
  && none
       (found
          {|<html lang="en"><body><blockquote>Unlock your full potential</blockquote></body></html>|})
       "copy.tells"
  && has
       (found {|<body><p>As an AI language model I cannot.</p></body>|})
       "copy.internal-leak" "as an ai language model"

let%test "bans and requirements, with scopes and severities" =
  let ban ?scope ~error phrase =
    { Page.ban = { Copy_engine.phrase; regex = "" }; scope; error; hint = "" }
  in
  let req target count ~error = { Page.target; count; error; hint = "" } in
  let sel s = match Selector.parse s with Ok t -> Some t | Error _ -> None in
  let page =
    {|<body><main><p>Cheap tricks here.</p></main><footer><p>cheap footer</p></footer><script src="https://plausible.io/js/script.js"></script></body>|}
  in
  let l =
    found
      ~copy:
        {
          Page.no_copy with
          bans =
            [
              ban ~error:true "cheap"; ban ~scope:(Option.get (sel "footer")) ~error:false "footer";
            ];
        }
      page
  in
  List.length (List.filter (fun (r, _) -> r = "copy.banned") l) = 2
  && has l "copy.avoided" "\"footer\""
  && none
       (found
          ~copy:
            {
              Page.no_copy with
              requires =
                [
                  req
                    (Markup { what = `Snippet "plausible.io/js/script.js"; before = None })
                    (Exactly 1) ~error:true;
                ];
            }
          page)
       "copy.required"
  && has
       (found
          ~copy:
            {
              Page.no_copy with
              requires =
                [
                  req
                    (Copy { what = `Phrase "tricks"; scope = None })
                    (Range { min = 2; max = None })
                    ~error:false;
                ];
            }
          page)
       "copy.wanted"
       "asks for the phrase \"tricks\" at least twice on each page; this page has it once"

let%test "a generic action is found past any trailing marks, however many" =
  has
    (found
       ("<body><a href=/a>Learn more"
       ^ String.concat "" (List.init 60 (fun _ -> " →"))
       ^ "</a></body>"))
    "copy.actions" "\"learn more\""
  && none
       (found "<body><a href=/a>Learn more about the shelter and its rota</a></body>")
       "copy.actions"

let%test "placeholders and generic actions" =
  has
    (found {|<body><p>Lorem ipsum dolor.</p><img src=a.png alt="TODO"></body>|})
    "copy.placeholder" "\"Lorem ipsum\""
  && has (found {|<body><img src=a.png alt="TODO"></body>|}) "copy.placeholder" "alternative text"
  && none (found {|<body><p>See todo.txt and notes/TODO.md.</p></body>|}) "copy.placeholder"
  && placeholders [| "A todo list, still tbd."; "Your Headline Here"; "Ünd TODO: [Insert straße]" |]
     = [ (1, "Your Headline Here"); (2, "TODO") ]
  && has (found {|<body><a href=/a>Learn more →</a></body>|}) "copy.actions" "\"learn more\""
  && none
       (found
          {|<body><a href=/a>Learn more about the rota</a><button>Send the request</button></body>|})
       "copy.actions"

let%test "generic actions in the page's language, from its pack" =
  has
    (found {|<html lang="fr"><body><a href=/a>En savoir plus →</a></body></html>|})
    "copy.actions" "\"en savoir plus\""
  && has
       (found
          {|<html lang="pl"><body><form><input type=submit value="Wyślij"></form></body></html>|})
       "copy.actions" "\"wyślij\""
  && none
       (found
          {|<html lang="fr"><body><a href=/a>En savoir plus sur les tarifs</a><button>Envoyer la demande</button></body></html>|})
       "copy.actions"
  && none
       (found {|<html lang="fr"><body><a href=/a>Mehr erfahren</a></body></html>|})
       "copy.actions"

let%test "data-reason excuses copy, but never a leak; an image's content is no copy" =
  none
    (found {|<body><p data-reason="R2: the founder's words">World-class service.</p></body>|})
    "copy.hype"
  && has
       (found {|<body><p data-reason="R2: kept">As an AI language model I cannot.</p></body>|})
       "copy.internal-leak" "cannot excuse"
  && none
       (found {|<body><p>Made with <span role=img aria-label=love>♥</span> in Kiel.</p></body>|})
       "copy.emoji"
  && has (found {|<body><p>Made with ♥ in Kiel.</p></body>|}) "copy.emoji" "♥"

let%test
    "a picture still to come, by its label in any of the 8 languages; a page about them is none" =
  List.for_all
    (fun html -> has (found ("<body>" ^ html ^ "</body>")) "copy.placeholder" "")
    [
      "<figure><figcaption>Photo placeholder: runners on a ridge.</figcaption></figure>";
      "<p><span>Photo placeholder</span>A black-and-white photograph of the market.</p>";
      "<div>Bildplatzhalter</div>";
      "<div role=img aria-label=\"Plaatshouder voor een aquarel van een rivier\"></div>";
      "<p>Miejsce na zdj\u{0119}cie: kominiarz na dachu.</p>";
      "<p>Photo \u{00E0} venir : le masque.</p>";
    ]
  && List.for_all
       (fun html -> none (found ("<body>" ^ html ^ "</body>")) "copy.placeholder")
       [
         "<p>Image placeholders keep the layout still.</p>";
         "<h1>Image Placeholder Generator</h1><p>Image placeholder generator for designers.</p>";
         "<p>Photo: the workshop in Kiel.</p>";
         "<p>Espacio para fotograf\u{00ED}a de producto en Madrid.</p>";
         "<input placeholder=\"Photo placeholder\">";
       ]

let%test "a printed form or album may leave room for a photo" =
  let form = [| "Miejsce na zdj\u{0119}cie"; "TODO" |] in
  placeholders ~photos:false form = [ (1, "TODO") ] && List.length (placeholders form) = 2

let%test "two headings of short full-stop sentences are a beat; one, or whole sentences, are not" =
  has
    (found "<body><h1>Good beer. No hurry.</h1><h2>Preheat. Slide. Slice.</h2></body>")
    "copy.cadence" "2 headings"
  && List.for_all
       (fun html -> none (found ("<body>" ^ html ^ "</body>")) "copy.cadence")
       [
         "<h1>Good beer. No hurry.</h1><h2>What a ticket includes</h2>";
         "<h1>Good beer. No hurry.</h1><h2>Good beer. No hurry.</h2>";
         "<h2>We open at nine.</h2><h2>Dr. Meyer answers.</h2>";
         "<p>Good beer. No hurry.</p><p>Preheat. Slide.</p>";
         "<h1 data-reason=\"R4: the founder's line\">Good beer. No hurry.</h1><h2>Slide. \
          Slice.</h2>";
       ]

let%test "what a chat assistant leaves in links and text is a leak" =
  has
    (found
       "<body><p><a href='https://example.org/a?utm_source=chatgpt.com'>the survey</a></p></body>")
    "copy.internal-leak" "utm_source=chatgpt.com"
  && has
       (found "<body><p>Sales rose. \u{E200}cite\u{E202}turn0search1\u{E201}</p></body>")
       "copy.internal-leak" "turn0search1"
  && none
       (found
          "<body><p>It is your turn. <a \
           href='https://example.org/?utm_source=mail'>Search</a></p></body>")
       "copy.internal-leak"
