(* Site rules over summaries. A finding goes to the page where the conflict shows: the later page,
   with the first one named. *)
open Lfm_base

let duplicates =
  Rule.define "seo.duplicates" ~severity:Severity.Warning
    "Indexable pages have their own title, description and canonical URL."
    ~help:
      "Warns when two indexable pages share a title, a meta description or a canonical URL; pages \
       with noindex and error pages are left out. Search engines show one of such pages and drop \
       the other, and visitors cannot tell them apart in results. Give each page a title and \
       description that say what only it offers, and its own canonical URL (a page that points its \
       canonical at another on purpose should say noindex or be that page)."

let sitemap_rule =
  Rule.define "seo.sitemap" ~severity:Severity.Warning
    "The sitemap lists each indexable page once, by its canonical URL."
    ~help:
      "Warns, for sites lfm did not build, when a sitemap entry differs from the page's canonical \
       URL, repeats a URL, omits an indexable page's canonical URL, or lists a noindex page. \
       Conflicting signals hide the intended URL in search. List each indexable canonical URL \
       exactly once. Sites lfm builds get their sitemap from the page graph."

let lastmod =
  Rule.define "seo.lastmod" ~severity:Severity.Warning
    "Sitemap dates agree with the pages' own modification dates."
    ~help:
      "Warns when a sitemap lastmod and the page's WebPage or Article dateModified name different \
       days, or either is not an ISO 8601 date. An entry is matched to the one page with that \
       canonical URL, else by its path; on a site lfm builds, the lastmod is the page's updated. \
       Search engines use the dates to decide what to crawl again. Publish one date in both \
       places: in lfm's jsonld config, write dateModified as {{ page.updated }}."

let hreflang =
  Rule.define "seo.hreflang" ~severity:Severity.Warning
    "Language versions of a page link to each other, each by a valid language code."
    ~help:
      "Warns when a page's <link rel=\"alternate\" hreflang> links break the rules search engines \
       hold them to: a code that is not a language (en, de-AT, zh-Hant) or x-default, one code \
       twice, no link to the page itself, or a linked page that does not link back. Search engines \
       ignore versions that do not confirm each other. On a site lfm builds, give each version the \
       same translationKey in its lfm.json and lfm writes the links; a handwritten link beside \
       them is reported."

let triplets =
  Rule.define "copy.triplets" ~severity:Severity.Warning
    "Sentences ending in three listed items stay rare across the site."
    ~help:
      "Warns at every occurrence when sentences and headings ending in X, Y and Z (or und) number \
       more than ten per checked page. The repeated three-item cadence is a signature of generated \
       copy, and lists of three abstractions say less than one concrete claim. Rewrite the \
       repeated endings as specific facts or vary the sentence structure. Quotations, hidden copy \
       and shared furniture are left out."

let cross_page =
  Rule.define "copy.cross-page" ~severity:Severity.Warning
    "Pages say their own sentences, not the same ones."
    ~help:
      "Warns when a sentence or heading of nine words or more appears on two or more pages; case, \
       whitespace, punctuation and numbers are ignored. Repeated template copy hides what \
       distinguishes each page, and search engines treat such pages as near duplicates. Write what \
       is true of each page alone. Shared components (_shared/) and header, footer and navigation \
       landmarks are left out."

let machine =
  Rule.define "copy.machine" "The copy does not read as generated prose."
    ~help:
      "Errors when a page's own copy shares the measurable habits of text language models write: \
       an estimate over windows of about 500 words from 30 features (sentence and paragraph \
       rhythm, punctuation, vocabulary, the habits of current models in 8 languages, and how \
       predictable the text is from generated and from human prose), calibrated so that about 1% \
       of human writing from sources it never saw is flagged. Visitors and search engines \
       increasingly discount such copy, and the people the page sells to recognise it. Rewrite the \
       passages it names in your own words, with the facts only you know. It reads running prose \
       (blocks of ten words or more that hold a sentence), not headings, labels or buttons; \
       quotations, code, shared components and copy under data-reason are left out. A flag is an \
       estimate, not proof; justify copy that is yours with data-reason."

type item = {
  value : string;
  at : Diagnostic.location;
  page : string;  (** How messages name it. *)
}

type summary = {
  file : string;
  levels : (Rule_id.t * Page.level option) list;
      (** Each site rule's level on this page ({!site_rules}): data, so a summary is kept on disk
          with its page's result. *)
  indexable : bool;
  title : item option;
  description : item option;
  canonical : item option;
  identities :
    ([ `Organization of Jsonld_rules.fields | `Website ] * string * Diagnostic.location) list;
  name : string;
  noindex : bool;
  canonical_at : Diagnostic.location;  (** The canonical link, else the page. *)
  modified : (string * Diagnostic.location) list;
  alternates : (string * string * Diagnostic.location) list;
      (** Its hreflang links in the head: the code, the absolute URL, where. *)
  long : (string * string * Diagnostic.location) list;
      (** Sentences of nine words or more: the comparison key, the text, where. *)
  triplet : (string * Diagnostic.location) list;  (** Sentences ending in X, Y and Z. *)
  prose : string * (string * Diagnostic.location) list;
      (** The page's language and its own copy, block by block: what copy.machine reads. *)
  lighthouse : Lighthouse.scores;  (** The four Lighthouse scores, and the metrics. *)
  printed : bool;  (** A printed document: one edition of a printable. *)
  looks : (int64 * string * Diagnostic.location) list;
  reasons : int;
      (** Each content section painted at the desktop, hashed: design.cross-page compares them. *)
}

(* Sentences for the site rules: the shared splitter's, white space squashed. *)
let site_sentences text = List.map Text.squash (Lfm_lang.Split.sentence_texts text)

(* Matched folded to ASCII (Lfm_lang.Fold): a word is lfm's letters and digits, "and" in any case. *)
let triplet_ending =
  Lfm_lang.Fold.once
    [ {|(?:^|[^\p{L}0-9_-])[\p{L}0-9_-]+,\s+[\p{L}0-9_-]+,?\s+(?:and|und)\s+[\p{L}0-9_-]+[.!?]?$|} ]

(* Which sentences end in three listed items. *)
let triplet_endings sentences =
  match sentences with
  | [] -> []
  | _ -> (
      match Lfm_lang.Fold.scan (triplet_ending ()) sentences with
      | Ok [| Ok per |] -> Array.to_list (Array.map (fun m -> m <> []) per)
      | _ -> List.map (fun _ -> false) sentences)

(* The comparison key: lowercase words, numbers as #, or None below nine words. *)
let sentence_key s =
  let words = Lfm_lang.Split.words (Utf8.lowercase s) in
  if List.length words < 9 then None
  else
    Some
      (String.concat " "
         (List.map
            (fun w -> if String.exists (fun c -> c >= '0' && c <= '9') w then "#" else w)
            words))

let copy_summary c =
  let d = Ctx.dom c in
  let segs = Copy_rules.written c (Copy_rules.segments ~furniture:false d) in
  let blocks =
    List.map (fun (s : Copy_rules.segment) -> (s.text, Ctx.location c (Some s.el))) segs
  in
  let lang =
    Copy_engine.language (Copy_rules.page_language c) (String.concat " " (List.map fst blocks))
  in
  let sentences =
    List.concat_map (fun (text, at) -> List.map (fun t -> (t, at)) (site_sentences text)) blocks
  in
  let long =
    List.filter_map (fun (t, at) -> Option.map (fun k -> (k, t, at)) (sentence_key t)) sentences
  in
  let triplet =
    List.filter_map
      (fun (s, ends) -> if ends then Some s else None)
      (List.combine sentences (triplet_endings (List.map fst sentences)))
  in
  (long, triplet, (lang, blocks))

(* HTML elements by interned tag: an integer compare, and a misspelt name fails at start-up. *)
let t_head = Tag.v "head"
let t_link = Tag.v "link"
let t_meta = Tag.v "meta"
let t_title = Tag.v "title"
let rec in_head d i = i >= 0 && (Dom.is d i t_head || in_head d (Dom.parent d i))

let error_page file =
  let base = Filename.basename file in
  let stem =
    if base = "index.html" || base = "page.html" then Filename.basename (Filename.dirname file)
    else Filename.remove_extension base
  in
  stem = "error" || stem = "404"
  || String.length stem = 3
     && stem.[0] >= '4'
     && stem.[0] <= '5'
     && String.for_all (fun c -> c >= '0' && c <= '9') stem

let prose c =
  let _, _, p = copy_summary c in
  p

(* Every rule the site checks report through [report]. *)
let site_rules =
  [
    duplicates;
    sitemap_rule;
    lastmod;
    hreflang;
    triplets;
    cross_page;
    machine;
    Jsonld_rules.graph;
    Jsonld_rules.identity;
    Design_machine.cross_page;
  ]

let summarize c =
  let d = Ctx.dom c and page = Ctx.page c in
  let long, triplet, prose = copy_summary c in
  let n = Dom.length d in
  let first p =
    let rec go i = if i >= n then None else if p i then Some i else go (i + 1) in
    go 0
  in
  (* A page is named by its URL's path when it has one: /blog/post-1/, not a file path. *)
  let name =
    match Option.bind (Page.base page) (fun u -> Result.to_option (Href.parse u)) with
    | Some u -> u.path
    | None -> page.file
  in
  let item i v = { value = v; at = Ctx.location c (Some i); page = name } in
  let title =
    Option.map
      (fun i -> item i (Text.squash (Dom.text d i)))
      (first (fun i -> Dom.is d i t_title && in_head d i))
  in
  let meta name i =
    Dom.is d i t_meta
    && Text.equal_ci (String.trim (Option.value ~default:"" (Dom.attr d i "name"))) name
  in
  let description =
    Option.map
      (fun i -> item i (Text.squash (Option.value ~default:"" (Dom.attr d i "content"))))
      (first (fun i -> meta "description" i && in_head d i))
  in
  let canonical =
    Option.bind
      (first (fun i ->
           Dom.is d i t_link && in_head d i
           && List.exists (Text.equal_ci "canonical")
                (Text.words (Option.value ~default:"" (Dom.attr d i "rel")))))
      (fun i ->
        let href = String.trim (Option.value ~default:"" (Dom.attr d i "href")) in
        let base = Option.bind (Page.base page) (fun u -> Result.to_option (Href.parse u)) in
        match match base with Some b -> Href.parse ~base:b href | None -> Href.parse href with
        | Ok u -> Some (item i (Href.href (Href.without_fragment u)))
        | Error _ -> None)
  in
  let absolute href =
    let base = Option.bind (Page.base page) (fun u -> Result.to_option (Href.parse u)) in
    match match base with Some b -> Href.parse ~base:b href | None -> Href.parse href with
    | Ok u -> Some (Href.href (Href.without_fragment u))
    | Error _ -> None
  in
  let alternates =
    List.filter_map
      (fun i ->
        if
          Dom.is d i t_link && in_head d i
          && List.exists (Text.equal_ci "alternate")
               (Text.words (Option.value ~default:"" (Dom.attr d i "rel")))
        then
          match Dom.attr d i "hreflang" with
          | Some lang ->
              Option.map
                (fun u -> (String.trim lang, u, Ctx.location c (Some i)))
                (absolute (String.trim (Option.value ~default:"" (Dom.attr d i "href"))))
          | None -> None
        else None)
      (List.init n Fun.id)
  in
  let noindex_in s =
    List.exists
      (fun w -> Text.equal_ci w "noindex" || Text.equal_ci w "none")
      (List.map String.trim (String.split_on_char ',' s))
  in
  let robots =
    List.exists
      (fun i ->
        (meta "robots" i || meta "googlebot" i)
        && noindex_in (Option.value ~default:"" (Dom.attr d i "content")))
      (List.init n Fun.id)
    || List.exists
         (fun h ->
           noindex_in
             (match String.index_opt h ':' with
             | Some k when not (String.contains (String.sub h 0 k) ' ') ->
                 String.sub h (k + 1) (String.length h - k - 1)
             | _ -> h))
         (Page.header page "x-robots-tag")
  in
  {
    file = page.file;
    lighthouse = (if Ctx.paper c <> None then Lighthouse.none else Lighthouse.scores c);
    printed = Ctx.paper c <> None;
    looks = (if Ctx.paper c <> None then [] else Design_machine.looks c);
    reasons =
      (let d = Ctx.dom c and n = ref 0 in
       for i = 0 to Dom.length d - 1 do
         if Dom.has d i "data-reason" then incr n
       done;
       !n);
    levels = List.map (fun r -> (Rule.id r, page.level (Rule.id r))) site_rules;
    indexable = (not robots) && not (error_page page.file);
    title;
    description;
    canonical;
    identities =
      List.map (fun (k, id, el) -> (k, id, Ctx.location c (Some el))) (Jsonld_rules.identities c);
    name;
    noindex = robots;
    canonical_at = (match canonical with Some it -> it.at | None -> Ctx.location c None);
    modified = List.map (fun (v, el) -> (v, Ctx.location c (Some el))) (Jsonld_rules.modified c);
    alternates;
    long;
    triplet;
    prose;
  }

(* A likely estimate as a finding: where its strongest passage is, the message with its signals, and
   the fix naming the passages to rewrite. [blocks]: the text's blocks with their locations. *)
let machine_finding ~justify (r : Lfm_lang.Machine.analysis)
    (blocks : (string * Diagnostic.location) array) =
  let e = r.estimate in
  if (not (e.scored && e.likely)) || blocks = [||] then None
  else
    let at k = snd blocks.(min k (Array.length blocks - 1)) in
    let quote k =
      let t = fst blocks.(min k (Array.length blocks - 1)) in
      Text.quote (if Utf8.length t > 60 then Utf8.sub t 0 57 ^ "…" else t)
    in
    let line (l : Diagnostic.location) =
      match l.at with Some p -> Printf.sprintf " (line %d)" p.line | None -> ""
    in
    Some
      ( (match r.passages with p :: _ -> at p.paragraph | [] -> at e.strongest),
        Printf.sprintf
          "The copy reads as generated, %.0f on a scale where 50 is the threshold, over %d words \
           of prose%s."
          (e.score *. 100.) e.words
          (match e.signals with
          | [] -> ""
          | l ->
              ": " ^ String.concat "; " (List.map (fun (g : Lfm_lang.Machine.signal) -> g.detail) l)),
        (match r.passages with
          | [] -> "Rewrite the copy in your own words, with facts only you know."
          | ps ->
              "Rewrite these passages first, in your own words with facts only you know: "
              ^ String.concat ", "
                  (List.map
                     (fun (p : Lfm_lang.Machine.passage) ->
                       quote p.paragraph ^ line (at p.paragraph))
                     ps)
              ^ ".")
        ^ if justify then " Copy that is yours can be justified with data-reason." else "" )

let triplet_message ~total ~scope ~limit t =
  Printf.sprintf "%d sentences end in three listed items across %s, more than %d: %s." total scope
    limit (Text.quote t)

let triplet_fix = "Rewrite the ending as one specific claim, or vary the sentence structure."

let level (s : summary) rule =
  match List.assoc_opt (Rule.id rule) s.levels with
  | Some l -> l
  | None -> invalid_arg ("Site: " ^ Rule_id.to_string (Rule.id rule) ^ " is not in site_rules")

let report (s : summary) rule at m ~fix =
  match level s rule with
  | Some Page.Off -> None
  | Some (Page.On severity) -> Some (Rule.at_level severity rule ~at m ~fix)
  | None -> Some (Rule.report rule ~at m ~fix)

(* Keep the estimate with its page. Only the missing pages go through the engines, in one batch.
   Locations and levels are applied below from this run's summaries. *)
let estimates = Stage.create ()
let passages = Stage.create ()

let analyze model pages =
  let inputs = List.map (fun s -> (s.file, (fst s.prose, List.map fst (snd s.prose)))) pages in
  Stage.batch estimates
    ~key:(fun (file, input) -> (file, (model, input)))
    ~make:(fun missing -> Lfm_lang.Machine.analyze ~model (List.map snd missing))
    ~record:ignore inputs

let check ?(model = Lfm_lang.Machine_model.fitted) summaries =
  let out = ref [] in
  let add ?(pages = []) = function
    | Some d ->
        if pages <> [] then Stage.relate d pages;
        out := d :: !out
    | None -> ()
  in
  (* Duplicates among indexable pages: the first holder of each value, and each later one. *)
  List.iter
    (fun (what, get, fix) ->
      let seen = Hashtbl.create 64 in
      List.iter
        (fun s ->
          if s.indexable then
            match get s with
            | Some ({ value; at; _ } as it) when value <> "" -> (
                match Hashtbl.find_opt seen value with
                | Some (first : item) ->
                    add ~pages:[ first.page ]
                      (report s duplicates at
                         (Printf.sprintf "This page has the same %s as %s: %s." what first.page
                            (Text.quote value))
                         ~fix)
                | None -> Hashtbl.replace seen value it)
            | _ -> ())
        summaries)
    [
      ("title", (fun s -> s.title), "Write a title that says what only this page offers.");
      ("description", (fun s -> s.description), "Write a description of this page's own content.");
      ( "canonical URL",
        (fun s -> s.canonical),
        "Point the canonical at this page's own URL, or mark the copy noindex." );
    ];
  (* One @id, one entity: the first page's Organization and WebSite are the site's. *)
  let first = Hashtbl.create 4 and described = Hashtbl.create 8 and reported = Hashtbl.create 4 in
  List.iter
    (fun s ->
      let seen_here = Hashtbl.create 2 in
      List.iter
        (fun (identity, id, at) ->
          let kind =
            match identity with `Organization _ -> `Organization | `Website -> `Website
          in
          let name = match kind with `Organization -> "Organization" | `Website -> "WebSite" in
          if not (Hashtbl.mem seen_here kind) then begin
            Hashtbl.replace seen_here kind ();
            match Hashtbl.find_opt first kind with
            | None -> Hashtbl.replace first kind (id, s.name)
            | Some (id0, page0) when id0 <> id && not (Hashtbl.mem reported kind) ->
                Hashtbl.replace reported kind ();
                add ~pages:[ page0 ]
                  (report s Jsonld_rules.graph at
                     (Printf.sprintf "This page's %s @id %s differs from %s on %s." name
                        (Text.quote id) (Text.quote id0) page0)
                     ~fix:
                       (Printf.sprintf
                          "Use one absolute %s @id on every page, best from lfm-root.json's jsonld."
                          name))
            | Some _ -> ()
          end;
          match identity with
          | `Website -> ()
          | `Organization fields -> (
              match Hashtbl.find_opt described id with
              | None -> Hashtbl.replace described id (fields, s.name, s.file)
              | Some (f0, page0, file0) ->
                  if file0 <> s.file && Jsonld_rules.conflict f0 fields then
                    add ~pages:[ page0 ]
                      (report s Jsonld_rules.identity at
                         (Printf.sprintf
                            "The Organization %s has another name, url, logo or sameAs here than \
                             on %s."
                            (Text.quote id) page0)
                         ~fix:
                           "Describe it the same way on every page, best once in lfm-root.json's \
                            jsonld.")
                  else Hashtbl.replace described id (Jsonld_rules.merge f0 fields, page0, file0)))
        s.identities)
    summaries;
  (* copy.machine: every page's windows in one call to each engine. *)
  (* Pages that turn the rule off are not estimated at all. *)
  (let pages =
     List.filter (fun s -> snd s.prose <> [] && level s machine <> Some Page.Off) summaries
   in
   match analyze model pages with
   | Error e ->
       add
         (Some
            (Rule.report Base_rules.internal
               ("copy.machine could not read the copy: " ^ e)
               ~fix:"Report this to lfm with the page that caused it."))
   | Ok results ->
       List.iter2
         (fun s r ->
           Option.iter
             (fun (where, message, fix) -> add (report s machine where message ~fix))
             (Stage.get passages s.file (s.prose, r) (fun () ->
                  machine_finding ~justify:true r (Array.of_list (snd s.prose)))))
         pages results);
  (* Triplet endings past ten per page, each occurrence where it is. *)
  let pages = List.length summaries in
  let total = List.fold_left (fun n s -> n + List.length s.triplet) 0 summaries in
  if total > 10 * pages then
    List.iter
      (fun s ->
        List.iter
          (fun (t, at) ->
            add
              (report s triplets at
                 (triplet_message ~total
                    ~scope:
                      (if pages > 1 then Printf.sprintf "%d pages" pages
                       else if s.printed then "this printable"
                       else "this page")
                    ~limit:(10 * pages) t)
                 ~fix:triplet_fix))
          s.triplet)
      summaries;
  (* The same long sentence on two or more pages: one finding, on the second page it shows on. *)
  if pages >= 2 then begin
    let groups = Hashtbl.create 256 and order = ref [] in
    List.iter
      (fun s ->
        List.iter
          (fun (k, t, at) ->
            match Hashtbl.find_opt groups k with
            | Some l -> Hashtbl.replace groups k ((s, t, at) :: l)
            | None ->
                order := k :: !order;
                Hashtbl.replace groups k [ (s, t, at) ])
          s.long)
      summaries;
    List.iter
      (fun k ->
        let occ = List.rev (Hashtbl.find groups k) in
        let names =
          List.fold_left
            (fun acc (s, _, _) -> if List.mem s.name acc then acc else s.name :: acc)
            [] occ
          |> List.rev
        in
        match occ with
        | (first, _, _) :: _ when List.length names >= 2 -> (
            match List.find_opt (fun (s, _, _) -> s.name <> first.name) occ with
            | Some (s, t, at) ->
                add ~pages:names
                  (report s cross_page at
                     (Printf.sprintf "This sentence appears on %d pages (%s): %s."
                        (List.length names)
                        (match names with
                        | a :: b :: c :: (_ :: _ as rest) ->
                            Printf.sprintf "%s, %s, %s and %d more" a b c (List.length rest)
                        | l -> String.concat ", " l)
                        (Text.quote t))
                     ~fix:
                       "Write what is true of this page alone, or move shared copy into one \
                        component.")
            | None -> ())
        | _ -> ())
      (List.rev !order)
  end;
  (* Sections that look the same on different pages: each pair once, at the later page. *)
  let seen = ref [] in
  List.iter
    (fun s ->
      List.iter
        (fun (h, heading, at) ->
          (match
             List.find_opt (fun (s', h', _) -> Pixels.distance h h' <= 6 && s'.name <> s.name) !seen
           with
          | Some (first, _, heading') ->
              add ~pages:[ first.name ]
                (report s Design_machine.cross_page at
                   (Printf.sprintf "The section %s looks the same as %s on %s."
                      (if heading = "" then "here" else Text.quote heading)
                      (if heading' = "" then "a section" else Text.quote heading')
                      first.name)
                   ~fix:
                     "Give this page the section its subject needs, or make the shared one a \
                      component in _shared/.")
          | None -> ());
          seen := (s, h, heading) :: !seen)
        s.looks)
    summaries;
  List.rev !out

(* ── Tests ── *)

let%fixture site pages =
  let parsed =
    List.map
      (fun (file, s) ->
        match
          Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = s; charset = Some "utf-8" }) ]
        with
        | Ok [ ((), Ok d) ] -> Page.v ~url:("https://x.dev/" ^ file) ~file ~bytes:s d.nodes
        | _ -> failwith "parse")
      pages
  in
  check (List.map (fun p -> summarize (snd (Engine.run_ctx (Engine.plan []) p))) parsed)
  |> List.map (fun (d : Diagnostic.t) -> (Rule_id.to_string d.rule, d.message))

let%fixture head ?(robots = "") ?(ld = "") title desc canon =
  Printf.sprintf
    {|<html><head><title>%s</title><meta name="description" content="%s"><link rel="canonical" href="%s">%s%s</head><body><p>x</p></body></html>|}
    title desc canon
    (if robots = "" then "" else Printf.sprintf {|<meta name="robots" content="%s">|} robots)
    (if ld = "" then "" else {|<script type="application/ld+json">|} ^ ld ^ "</script>")

let%test "duplicates among indexable pages, with the first page named" =
  let l =
    site
      [
        ("a/page.html", head "Bread" "About bread." "https://x.dev/a/");
        ("b/page.html", head "Bread" "About cake." "https://x.dev/b/");
        ("c/page.html", head "Cake" "About cake." "https://x.dev/a/");
        ("d/page.html", head ~robots:"noindex" "Bread" "About bread." "https://x.dev/d/");
        ("404.html", head "Bread" "x" "https://x.dev/404");
      ]
  in
  List.length l = 3
  && List.mem ("seo.duplicates", "This page has the same title as /a/page.html: \"Bread\".") l
  && List.exists (fun (_, m) -> Text.contains m "same description as /b/page.html") l
  && List.exists (fun (_, m) -> Text.contains m "same canonical URL as /a/page.html") l

let%test "one Organization and WebSite across pages" =
  let org name id =
    Printf.sprintf
      {|{"@context":"https://schema.org","@graph":[{"@type":"Organization","@id":"%s","name":"%s"},{"@type":"WebSite","@id":"https://x.dev/#site"}]}|}
      id name
  in
  let l =
    site
      [
        ("a/page.html", head ~ld:(org "Acme" "https://x.dev/#org") "A" "a" "https://x.dev/a/");
        ("b/page.html", head ~ld:(org "Acme Inc" "https://x.dev/#org") "B" "b" "https://x.dev/b/");
        ("c/page.html", head ~ld:(org "Acme" "https://x.dev/#company") "C" "c" "https://x.dev/c/");
      ]
  in
  List.exists
    (fun (r, m) ->
      r = "jsonld.identity"
      && Text.contains m "another name, url, logo or sameAs here than on /a/page.html")
    l
  && List.exists
       (fun (r, m) ->
         r = "jsonld.graph" && Text.contains m "@id \"https://x.dev/#company\" differs")
       l

(* ── Sitemaps of sites lfm did not build ── *)

let decode s = Lfm_html.Html.unescape (String.trim s)

(* The <url> entries of a urlset in the sitemap namespace: loc and lastmod, as written. *)
let entries xml =
  let tag_text block name =
    match Text.find block ("<" ^ name ^ ">") with
    | None -> None
    | Some k -> (
        let start = k + String.length name + 2 in
        match Text.find ~from:start block ("</" ^ name ^ ">") with
        | Some e -> Some (decode (String.sub block start (e - start)))
        | None -> None)
  in
  match Text.find xml "<urlset" with
  | Some k
    when match String.index_from_opt xml k '>' with
         | Some e ->
             Text.contains (String.sub xml k (e - k)) "http://www.sitemaps.org/schemas/sitemap/0.9"
         | None -> false ->
      let rec go from acc =
        match Text.find ~from xml "<url>" with
        | None -> List.rev acc
        | Some u -> (
            match Text.find ~from:u xml "</url>" with
            | None -> List.rev acc
            | Some e ->
                let block = String.sub xml u (e - u) in
                let acc =
                  match tag_text block "loc" with
                  | Some loc when loc <> "" -> (loc, tag_text block "lastmod") :: acc
                  | _ -> acc
                in
                go (e + 6) acc)
      in
      go k []
  | _ -> []

(* URLs compared as sitemaps mean them: lowercase host, with or without a trailing slash alike. *)
let key u =
  match Href.parse u with
  | Ok h ->
      let s = Href.href (Href.without_fragment h) in
      if String.length s > 1 && String.ends_with ~suffix:"/" s then
        String.sub s 0 (String.length s - 1)
      else s
  | Error _ -> u

(* A page's WebPage or Article dateModified against its sitemap lastmod: [seo.lastmod]. *)
let dates ?(fix = "Publish one modification date in both places.") s last =
  List.filter_map
    (fun (m, at) ->
      let day v = Option.map fst (Jsonld_rules.calendar (String.trim v)) in
      match (Option.map String.trim last, day m) with
      | None, Some _ -> None
      | Some l, Some d when day l = Some d -> None
      | Some l, Some _ when day l = None ->
          report s lastmod at
            (Printf.sprintf "The sitemap's lastmod %s is not an ISO 8601 date." (Text.quote l))
            ~fix:"Write lastmod as YYYY-MM-DD."
      | Some l, Some d ->
          report s lastmod at
            (Printf.sprintf
               "The sitemap's lastmod %s and the page's dateModified %s are different days." l d)
            ~fix
      | _, None ->
          report s lastmod at
            (Printf.sprintf "The page's dateModified %s is not an ISO 8601 date." (Text.quote m))
            ~fix:"Write it as an ISO 8601 date or date-time.")
    s.modified

(* An hreflang value: a language (two or three letters), an optional script and region, or
   x-default. *)
let language_code v =
  Text.equal_ci v "x-default"
  ||
  let letters n p =
    String.length p = n
    && String.for_all (function 'a' .. 'z' | 'A' .. 'Z' -> true | _ -> false) p
  in
  let digits p =
    String.length p = 3 && String.for_all (function '0' .. '9' -> true | _ -> false) p
  in
  match String.split_on_char '-' v with
  | [ l ] -> letters 2 l || letters 3 l
  | [ l; x ] -> (letters 2 l || letters 3 l) && (letters 4 x || letters 2 x || digits x)
  | [ l; sc; r ] -> (letters 2 l || letters 3 l) && letters 4 sc && (letters 2 r || digits r)
  | _ -> false

let alternates summaries =
  let out = ref [] in
  let add = function Some d -> out := d :: !out | None -> () in
  let by_url = Hashtbl.create 64 in
  List.iter
    (fun s -> Option.iter (fun (c : item) -> Hashtbl.replace by_url (key c.value) s) s.canonical)
    summaries;
  List.iter
    (fun s ->
      match (s.alternates, s.canonical) with
      | [], _ -> ()
      | (_, _, first) :: _, own -> (
          let seen = Hashtbl.create 8 in
          List.iter
            (fun (lang, url, at) ->
              if not (language_code lang) then
                add
                  (report s hreflang at
                     (Printf.sprintf "hreflang %s is not a language code." (Text.quote lang))
                     ~fix:"Write a language, with an optional region: en, de, de-AT, zh-Hant.")
              else if Hashtbl.mem seen (String.lowercase_ascii lang) then
                add
                  (report s hreflang at
                     (Printf.sprintf "hreflang %s is given twice." lang)
                     ~fix:"Link one URL for each language.")
              else Hashtbl.replace seen (String.lowercase_ascii lang) ();
              (* A version this check reads must link back. *)
              match (own, Hashtbl.find_opt by_url (key url)) with
              | Some o, Some t
                when t != s && not (List.exists (fun (_, u, _) -> key u = key o.value) t.alternates)
                ->
                  add
                    (report s hreflang at
                       (Printf.sprintf "%s is this page's %s version, but does not link back to it."
                          url lang)
                       ~fix:"Give every version the same set of hreflang links, each page included.")
              | _ -> ())
            s.alternates;
          match own with
          | Some o when not (List.exists (fun (_, u, _) -> key u = key o.value) s.alternates) ->
              add
                (report s hreflang first "The page's hreflang links leave out the page itself."
                   ~fix:"Add a link to its own canonical URL with its own language.")
          | _ -> ()))
    summaries;
  List.rev !out

let sitemap summaries xml =
  let out = ref [] in
  let add = function Some d -> out := d :: !out | None -> () in
  let es = entries xml in
  let counts = Hashtbl.create 64 in
  List.iter
    (fun (loc, _) ->
      Hashtbl.replace counts (key loc)
        (1 + Option.value ~default:0 (Hashtbl.find_opt counts (key loc))))
    es;
  let origin u =
    match Href.parse u with Ok h -> h.scheme ^ "://" ^ Href.host_string h | Error _ -> ""
  in
  let origins = List.sort_uniq compare (List.map (fun (l, _) -> origin l) es) in
  let by_canonical = Hashtbl.create 64 in
  List.iter
    (fun s -> Option.iter (fun (c : item) -> Hashtbl.add by_canonical (key c.value) s) s.canonical)
    summaries;
  (* An entry's page: the one page with that canonical, else the page at the path it names. *)
  (* Pages by their path too, built once: an entry no canonical names is found by path, in page
     order (the first page wins), without parsing every page's name for every entry. *)
  let by_name = Hashtbl.create 64 in
  List.iter
    (fun s -> if not (Hashtbl.mem by_name (key s.name)) then Hashtbl.replace by_name (key s.name) s)
    summaries;
  let page_of loc =
    match Hashtbl.find_all by_canonical (key loc) with
    | [ s ] -> Some s
    | _ ->
        Hashtbl.find_opt by_name (key (match Href.parse loc with Ok h -> h.path | Error _ -> loc))
  in
  let reported = Hashtbl.create 8 in
  List.iter
    (fun (loc, last) ->
      match page_of loc with
      | None -> ()
      | Some s ->
          if Hashtbl.find counts (key loc) > 1 && not (Hashtbl.mem reported (key loc)) then begin
            Hashtbl.replace reported (key loc) ();
            add
              (report s sitemap_rule s.canonical_at
                 (Printf.sprintf "The sitemap lists %s more than once." loc)
                 ~fix:"Remove the repeated entry.")
          end;
          (match s.canonical with
          | Some c when key c.value <> key loc && Hashtbl.find_all by_canonical (key loc) = [] ->
              add
                (report s sitemap_rule c.at
                   (Printf.sprintf "The sitemap lists %s, but the page's canonical URL is %s." loc
                      c.value)
                   ~fix:"Use the page's exact canonical URL in sitemap.xml.")
          | _ -> ());
          if s.noindex && not (Hashtbl.mem reported ("noindex " ^ key loc)) then begin
            Hashtbl.replace reported ("noindex " ^ key loc) ();
            add
              (report s sitemap_rule s.canonical_at
                 (Printf.sprintf "The sitemap lists %s, a page marked noindex." loc)
                 ~fix:"Remove it from sitemap.xml, or allow indexing.")
          end;
          List.iter (fun d -> add (Some d)) (dates s last))
    es;
  (* Indexable pages on the sitemap's origin that it does not list. *)
  List.iter
    (fun s ->
      match s.canonical with
      | Some c
        when s.indexable
             && List.mem (origin c.value) origins
             && not (Hashtbl.mem counts (key c.value)) ->
          add
            (report s sitemap_rule c.at
               (Printf.sprintf "The sitemap does not list this page's canonical URL %s." c.value)
               ~fix:"Add it to sitemap.xml.")
      | _ -> ())
    summaries;
  List.rev !out

let%test "sitemaps: listed once, by canonical, indexable, with agreeing dates" =
  let xml =
    {|<?xml version="1.0"?><urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"><url><loc>https://x.dev/a/</loc><lastmod>2026-05-01</lastmod></url><url><loc>https://x.dev/a</loc></url><url><loc>https://x.dev/n/</loc></url></urlset>|}
  in
  let ld d =
    Printf.sprintf {|{"@context":"https://schema.org","@type":"WebPage","dateModified":"%s"}|} d
  in
  let parsed =
    List.map
      (fun (file, s) ->
        match
          Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = s; charset = Some "utf-8" }) ]
        with
        | Ok [ ((), Ok d) ] ->
            summarize
              (snd
                 (Engine.run_ctx (Engine.plan [])
                    (Page.v ~url:("https://x.dev/" ^ file) ~file ~bytes:s d.nodes)))
        | _ -> failwith "parse")
      [
        ("a/", head ~ld:(ld "2026-05-02") "A" "a" "https://x.dev/a/");
        ("n/", head ~robots:"noindex" "N" "n" "https://x.dev/n/");
        ("b/", head "B" "b" "https://x.dev/b/");
      ]
  in
  let msgs =
    List.map (fun (d : Diagnostic.t) -> (Rule_id.to_string d.rule, d.message)) (sitemap parsed xml)
  in
  List.exists (fun (r, m) -> r = "seo.sitemap" && Text.contains m "more than once") msgs
  && List.exists (fun (r, m) -> r = "seo.sitemap" && Text.contains m "a page marked noindex") msgs
  && List.exists
       (fun (r, m) ->
         r = "seo.sitemap"
         && Text.contains m "does not list this page's canonical URL https://x.dev/b/")
       msgs
  && List.exists
       (fun (r, m) ->
         r = "seo.lastmod" && Text.contains m "2026-05-01 and the page's dateModified 2026-05-02")
       msgs
  && entries "<urlset><url><loc>x</loc></url></urlset>" = []

let%test "hreflang: codes, repeats, the page itself, and versions that link back" =
  let page path links =
    let s =
      Printf.sprintf
        {|<html><head><title>%s</title><link rel="canonical" href="https://x.dev/%s">%s</head><body><p>x</p></body></html>|}
        path path
        (String.concat ""
           (List.map
              (fun (l, u) ->
                Printf.sprintf {|<link rel="alternate" hreflang="%s" href="https://x.dev/%s">|} l u)
              links))
    in
    match
      Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = s; charset = Some "utf-8" }) ]
    with
    | Ok [ ((), Ok d) ] ->
        summarize
          (snd
             (Engine.run_ctx (Engine.plan [])
                (Page.v ~url:("https://x.dev/" ^ path) ~file:(path ^ "page.html") ~bytes:s d.nodes)))
    | _ -> failwith "parse"
  in
  let messages l = List.map (fun (d : Diagnostic.t) -> d.message) (alternates l) in
  messages
    [
      page "en/" [ ("en", "en/"); ("de-AT", "de/"); ("x-default", "en/") ];
      page "de/" [ ("de-AT", "de/"); ("en", "en/") ];
      page "plain/" [];
    ]
  = []
  && messages
       [
         page "en/" [ ("en", "en/"); ("de", "de/"); ("english", "fr/"); ("de", "nl/") ];
         page "de/" [ ("de", "de/") ];
         page "nl/" [ ("nl", "en/") ];
       ]
     = [
         "https://x.dev/de/ is this page's de version, but does not link back to it.";
         "hreflang \"english\" is not a language code.";
         "hreflang de is given twice.";
         "The page's hreflang links leave out the page itself.";
       ]
  && List.for_all language_code [ "en"; "DE-at"; "zh-Hant"; "zh-Hant-TW"; "es-419"; "x-default" ]
  && not (List.exists language_code [ "e"; "en_US"; "deutsch"; "en-"; "" ])

let%fixture copy_site pages =
  site (List.map (fun (f, body) -> (f, "<html><body>" ^ body ^ "</body></html>")) pages)
  |> List.filter (fun (r, _) -> String.starts_with ~prefix:"copy." r)

let%test "sentences split by the shared splitter, white space squashed" =
  site_sentences "One  two. Three!\nFour?  Five, e.g. six"
  = [ "One two."; "Three!"; "Four?"; "Five, e.g. six" ]
  && sentence_key "The 3 quick brown foxes jump over the 12 lazy dogs."
     = Some "the # quick brown foxes jump over the # lazy dogs"
  && sentence_key "Too short to count." = None

let%test "a long sentence on two pages is one finding, on the second page; furniture is left out" =
  let s = "<p>We bake every loaf by hand in our small shop in Kiel.</p>" in
  let l =
    copy_site
      [
        ( "a/page.html",
          s
          ^ "<footer><p>Every order ships within two working days from our bakery in \
             Kiel.</p></footer>" );
        ( "b/page.html",
          "<p>We bake EVERY loaf by hand, in our small shop in Kiel!</p><footer><p>Every order \
           ships within two working days from our bakery in Kiel.</p></footer>" );
        ("c/page.html", s);
      ]
  in
  l
  = [
      ( "copy.cross-page",
        "This sentence appears on 3 pages (/a/page.html, /b/page.html, /c/page.html): \"We bake \
         EVERY loaf by hand, in our small shop in Kiel!\"." );
    ]
  ||
  (prerr_endline (String.concat "\n" (List.map snd l));
   false)

let%test "a triplet ending is three listed words, \"and\" in any case" =
  triplet_endings
    [
      "Fast, simple and better.";
      "Fast, Simple AND Better";
      "Größe, Höhe und Weiß.";
      "Fast and better.";
    ]
  = [ true; true; true; false ]

let%test "triplet endings past ten per page, each reported" =
  let t =
    String.concat "" (List.init 11 (fun k -> Printf.sprintf "<p>Fast, simple and cheap %d.</p>" k))
  in
  List.length (copy_site [ ("a/page.html", t) ]) = 0
  && (let t = String.concat "" (List.init 11 (fun _ -> "<p>It is fast, simple and cheap.</p>")) in
      List.length (copy_site [ ("a/page.html", t) ]) = 11)
  && copy_site
       [
         ("a/page.html", String.concat "" (List.init 10 (fun _ -> "<p>Fast, simple and cheap.</p>")));
       ]
     = []

let%test "copy.machine: one finding per flagged page, at its strongest passage" =
  let names = Lfm_lang.Machine.names in
  let n = Array.length names in
  let w = Array.init n (fun i -> if names.(i) = "habits" then 2. else 0.) in
  let zero = Array.make n 0. and one = Array.make n 1. in
  let base =
    {
      Lfm_lang.Machine_model.mean = zero;
      scale = one;
      human = zero;
      threshold = [| 2.2; 2.2 |];
      document = None;
      refine = [| None; None |];
    }
  in
  let toy =
    {
      Lfm_lang.Machine_model.features = names;
      full = [| { weights = w; bias = -3. }; { weights = zero; bias = -9. } |];
      agnostic = [| { weights = zero; bias = -9. }; { weights = zero; bias = -9. } |];
      langs = [ ("en", base); ("other", base) ];
    }
  in
  let para i =
    Printf.sprintf
      "<p>We tested the oven on day %d and it ran hot again. The bread came out dark, so we \
       lowered it by ten degrees. Nobody liked the crust. Next time we try the stone.</p>"
      i
  in
  let body extra = String.concat "" (List.init 9 para) ^ extra in
  let pages =
    [
      ( "a/page.html",
        {|<html lang="en"><body>|}
        ^ body
            "<p>Let's dive in: we leverage seamless, robust and pivotal tools to unlock \
             it.</p></body></html>" );
      ("b/page.html", {|<html lang="en"><body>|} ^ body "" ^ "</body></html>");
    ]
  in
  let summaries =
    List.map
      (fun (file, s) ->
        match
          Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = s; charset = Some "utf-8" }) ]
        with
        | Ok [ ((), Ok d) ] ->
            summarize (snd (Engine.run_ctx (Engine.plan []) (Page.v ~file ~bytes:s d.nodes)))
        | _ -> failwith "parse")
      pages
  in
  match
    List.filter
      (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule = "copy.machine")
      (check ~model:(Some toy) summaries)
  with
  | [ d ] ->
      Text.contains d.message "reads as generated"
      && Text.contains d.fix "Let's dive in"
      && (match d.location with Some l -> l.file = "a/page.html" | None -> false)
      && List.for_all
           (fun (d : Diagnostic.t) -> Rule_id.to_string d.rule <> "copy.machine")
           (check ~model:None summaries)
  | _ -> false

type page = { name : string; scores : Lighthouse.scores; reasons : int }

let page (s : summary) = { name = s.name; scores = s.lighthouse; reasons = s.reasons }

(* Keep the bit boundary independent of the painter. The real section frames and
   source positions are exercised separately in Design_machine. *)
let%fixture appearance name sections =
  let page = Probe.page ~url:("https://x.dev" ^ name) "<main></main>" in
  let summary = summarize (snd (Engine.run_ctx (Engine.plan []) page)) in
  let looks =
    List.map
      (fun (line, hash, heading) -> (hash, heading, Diagnostic.file ~line (name ^ "page.html")))
      sections
  in
  { summary with looks }

let%fixture matches pages =
  check pages
  |> List.filter_map (fun (d : Diagnostic.t) ->
      if d.rule = Rule.id Design_machine.cross_page then Some (d.location, d.severity, d.message)
      else None)

let%test "design.cross-page includes six bits of distance and excludes seven" =
  let a = appearance "/a/" [ (1, 0L, "Blue") ] in
  let b hash = appearance "/b/" [ (8, hash, "Red") ] in
  let six = Int64.logor Int64.min_int 0x1fL in
  let seven = Int64.logor six 0x20L in
  Pixels.distance 0L six = 6
  && Pixels.distance 0L seven = 7
  && matches [ a; b six ]
     = [
         ( Some (Diagnostic.file ~line:8 "/b/page.html"),
           Severity.Warning,
           {|The section "Red" looks the same as "Blue" on /a/.|} );
       ]
  && matches [ a; b seven ] = []

let%test "design.cross-page ignores repeats on one page and pairs each later section once" =
  let first = appearance "/one/" [ (1, 0L, "A"); (2, 0L, "B") ] in
  let second = appearance "/two/" [ (3, 0L, "C"); (4, 0L, "D") ] in
  let third = appearance "/three/" [ (5, 0L, "E") ] in
  matches [ first ] = []
  && matches [ first; second; third ]
     = [
         ( Some (Diagnostic.file ~line:3 "/two/page.html"),
           Severity.Warning,
           {|The section "C" looks the same as "B" on /one/.|} );
         ( Some (Diagnostic.file ~line:4 "/two/page.html"),
           Severity.Warning,
           {|The section "D" looks the same as "B" on /one/.|} );
         ( Some (Diagnostic.file ~line:5 "/three/page.html"),
           Severity.Warning,
           {|The section "E" looks the same as "D" on /two/.|} );
       ]

let%test "three identical sections produce two warnings pointing to the most recent other page" =
  let one name = appearance name [ (9, 42L, "") ] in
  matches (List.map one [ "/a/"; "/b/"; "/c/" ])
  = [
      ( Some (Diagnostic.file ~line:9 "/b/page.html"),
        Severity.Warning,
        "The section here looks the same as a section on /a/." );
      ( Some (Diagnostic.file ~line:9 "/c/page.html"),
        Severity.Warning,
        "The section here looks the same as a section on /b/." );
    ]
