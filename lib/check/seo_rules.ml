(* The seo family's head rules: title, description, language and canonical; the robots directives
   that keep a page out of search or shorten its snippet. *)
open Lfm_base

(* A fix in lfm's words for a page lfm built, in plain HTML for any other page. *)
let fix c ~lfm ~plain = if (Ctx.page c).served = None then lfm else plain
let ci = Text.equal_ci

let metadata =
  Rule.define "seo.metadata" "One title and one exact HTTPS canonical URL, in <head>."
    ~help:
      "Errors for a repeated title or one outside <head>, and for a missing, repeated or misplaced \
       canonical link, or one that is not the page's public HTTPS URL without query or fragment, \
       or differs from the url lfm.json gives the page. Search engines index the canonical URL and \
       show the title; a wrong one hides the page or splits its ranking. Render <title> and <link \
       rel=\"canonical\" href=\"…\"> with the page's own URL once, in <head>; in an lfm template, \
       href=\"{{ page.url }}\"."

let listing =
  Rule.define "seo.listing" ~severity:Severity.Warning
    "A title, a description and the page's language, as search results show them."
    ~help:
      "Warns for a missing or empty title or description, a repeated description or one outside \
       <head>, and a missing or malformed html lang. Search engines show the title and description \
       in results, and browsers and screen readers pick voices, hyphenation and translation from \
       the language. Render <title>, <meta name=\"description\"> and <html lang>; in an lfm \
       template, from the page's config: <html lang=\"{{ page.language }}\">."

let indexability =
  Rule.define "seo.indexability" ~severity:Severity.Warning
    "No robots directive keeps the page out of search or stops crawlers following its links."
    ~help:
      "Warns for noindex, none or nofollow in a robots, googlebot or bingbot meta tag or an \
       X-Robots-Tag header. A public page that cannot be indexed gets no search traffic, and \
       nofollow hides the pages it links to. Remove the directive from public pages; keep it, and \
       turn this rule off, on private or test pages."

let snippets =
  Rule.define "seo.snippets" ~severity:Severity.Warning
    "No robots directive suppresses or shortens the page's search snippet."
    ~help:
      "Warns for nosnippet and max-snippet limits. They remove or cut the text preview in search \
       results and keep the page out of AI answers, which lowers clicks. Remove unintended limits; \
       keep a deliberate one and turn this rule off for that page."

let headings =
  Rule.define "seo.headings" ~severity:Severity.Warning
    "A visible h1, and headings that do not skip levels or stand empty."
    ~help:
      "Warns when no visible h1 exists, when levels skip (h2 to h4) or start below h1, or when a \
       heading has no readable text or name; hidden headings do not count. Screen reader users and \
       search engines read the outline to understand and navigate the page. Pick levels for the \
       structure and sizes with CSS; more than one h1 is allowed."

let content =
  Rule.define "seo.content" ~severity:Severity.Warning
    "One visible main landmark with readable text in the initial HTML."
    ~help:
      "Warns when no visible <main> (or role=main) exists or several do, when the main content has \
       no text a crawler can read without running scripts, or when all of it sits in \
       data-nosnippet containers. Search engines and AI answers quote what the HTML holds, and \
       screen reader users jump to <main>. Render the primary content in <main>, as text."

let social =
  Rule.define "seo.social" ~severity:Severity.Warning
    "Open Graph and X card fields are present, single, in <head>, and name this page."
    ~help:
      "Warns for missing og:title, og:type, og:url or og:image, fields outside <head> or with the \
       wrong attribute (property= for og:*, name= for twitter:*), empty or repeated single-value \
       fields, and an og:url that is not the page's canonical URL. A shared link without them \
       shows as a bare URL, which few people click. Render the Open Graph fields in <head> from \
       the page's config."

let social_url =
  Rule.define "seo.social-url" "Share URLs and images are public absolute URLs."
    ~help:
      "Errors when og:url, og:image, twitter:image or twitter:url is not an absolute http(s) URL a \
       visitor anywhere can reach: relative, a data: URL, a local or private host, credentials or \
       a fragment. Platforms fetch these from their own servers, so the preview breaks. Use the \
       page's public URL and a deployed image file."

(* What a page lacks, as these rules say it: a client-rendered shell explains them all. *)
let no_title = "The page has no <title>."
let no_description = "The page has no meta description."
let no_canonical = "The page has no canonical URL."
let no_h1 = "The page has no visible <h1>."
let no_main = "The page has no visible <main>."
let no_text = "The main content has no text readable without scripts."
let no_preview = "The share preview lacks "

let absent (d : Diagnostic.t) =
  List.mem d.message [ no_title; no_description; no_canonical; no_h1; no_main; no_text ]
  || String.starts_with ~prefix:no_preview d.message

let rules = [ metadata; listing; indexability; snippets; headings; content; social; social_url ]
let space c = c = ' ' || c = '\t' || c = '\n' || c = '\r' || c = '\012'
let blank s = String.for_all space s
let t_head = Tag.v "head"

let in_head d i =
  let p = Dom.parent d i in
  p >= 0 && Dom.is d p t_head

(* ── seo.metadata and seo.listing ── *)

let head_check =
  Check.elements "seo.metadata" [ metadata; listing ] ~tags:[ "title"; "meta"; "link"; "html" ]
    (fun c ->
      let d = Ctx.dom c in
      let titles = ref [] and descriptions = ref [] and canonicals = ref [] in
      let visit i =
        if not (Dom.in_template d i) then
          match Dom.name d i with
          | "title" -> titles := i :: !titles
          | "meta" -> (
              match Dom.attr d i "name" with
              | Some n when ci (String.trim n) "description" -> descriptions := i :: !descriptions
              | _ -> ())
          | "link" ->
              if List.mem "canonical" (Lfm_html.Html.Attr.tokens (Dom.attrs d i) "rel") then
                canonicals := i :: !canonicals
          | _ -> (
              (* html *)
              match Dom.attr d i "lang" with
              | None | Some "" ->
                  Ctx.report c listing ~el:i "The page does not say its language (html lang)."
                    ~fix:
                      (fix c ~lfm:"Set <html lang=\"{{ page.language }}\">."
                         ~plain:"Set <html lang> to the page's language, such as lang=\"en\".")
              | Some l when String.trim l = "" ->
                  Ctx.report c listing ~el:i "The page does not say its language (html lang)."
                    ~fix:
                      (fix c ~lfm:"Set <html lang=\"{{ page.language }}\">."
                         ~plain:"Set <html lang> to the page's language, such as lang=\"en\".")
              | Some l ->
                  if not (Lang_tag.well_formed l) then
                    Ctx.report c listing ~el:i
                      (Printf.sprintf "html lang=%s is not a BCP 47 language tag." (Text.quote l))
                      ~fix:
                        "Use a tag such as en, de-AT or zh-Hant; not a language's name, no \
                         underscores.")
      in
      let finish () =
        (match List.rev !titles with
        | [] -> Ctx.report c listing no_title ~fix:"Render the page's title in <title>, in <head>."
        | first :: rest as all ->
            if blank (Dom.text d first) then
              Ctx.report c listing ~el:first "The page's <title> is empty."
                ~fix:"Render the page's title in it.";
            List.iter
              (fun i ->
                Ctx.report c metadata ~el:i "The page has more than one <title>."
                  ~fix:"Keep exactly one, in <head>.")
              rest;
            List.iter
              (fun i ->
                if not (in_head d i) then
                  Ctx.report c metadata ~el:i "The page's <title> is outside <head>."
                    ~fix:"Move it into <head>; an SVG's title belongs inside its <svg>.")
              all);
        (match List.rev !descriptions with
        | [] ->
            Ctx.report c listing no_description
              ~fix:
                (fix c
                   ~lfm:
                     "Render <meta name=\"description\" content=\"{{ page.description }}\"> in \
                      <head>."
                   ~plain:
                     "Add <meta name=\"description\" content=\"…\"> to <head>: one sentence on \
                      what the page offers.")
        | first :: rest as all ->
            if blank (Option.value ~default:"" (Dom.attr d first "content")) then
              Ctx.report c listing ~el:first "The page's meta description is empty."
                ~fix:"Give it the page's description.";
            List.iter
              (fun i ->
                Ctx.report c listing ~el:i "The page has more than one meta description."
                  ~fix:"Keep one.")
              rest;
            List.iter
              (fun i ->
                if not (in_head d i) then
                  Ctx.report c listing ~el:i "The meta description is outside <head>."
                    ~fix:"Move it into <head>.")
              all);
        match List.rev !canonicals with
        | [] ->
            Ctx.report c metadata no_canonical
              ~fix:
                (fix c
                   ~lfm:"Render <link rel=\"canonical\" href=\"{{ page.url }}\"> once, in <head>."
                   ~plain:
                     "Add <link rel=\"canonical\" href=\"…\"> with the page's own HTTPS URL once, \
                      in <head>.")
        | first :: rest as all -> (
            List.iter
              (fun i ->
                Ctx.report c metadata ~el:i "The page has more than one canonical URL."
                  ~fix:"Keep one, in <head>.")
              rest;
            List.iter
              (fun i ->
                if not (in_head d i) then
                  Ctx.report c metadata ~el:i "The canonical link is outside <head>."
                    ~fix:"Move it into <head>.")
              all;
            let href = Option.value ~default:"" (Dom.attr d first "href") in
            let bad =
              (not (Web.public href))
              || (not
                    (String.starts_with ~prefix:"https://"
                       (String.lowercase_ascii (String.trim href))))
              || String.contains href '?'
            in
            if bad then
              Ctx.report c metadata ~el:first
                (Printf.sprintf
                   "The canonical URL %s is not a public absolute HTTPS URL without query or \
                    fragment."
                   (Text.quote href))
                ~fix:
                  (fix c
                     ~lfm:"Render the page's url from lfm.json exactly: href=\"{{ page.url }}\"."
                     ~plain:"Use the page's own public HTTPS URL, without query or fragment.")
            else
              match (Ctx.page c).url with
              | Some want ->
                  let norm s = match Href.parse s with Ok u -> Href.href u | Error _ -> s in
                  if norm href <> norm want then
                    Ctx.report c metadata ~el:first
                      (Printf.sprintf "The canonical URL %s is not the page's url %s."
                         (Text.quote href) (Text.quote want))
                      ~fix:"Use href=\"{{ page.url }}\"."
              | None -> ())
      in
      { visit; finish })

(* ── Robots directives: meta tags and X-Robots-Tag headers ── *)

let crawlers = [ "robots"; "googlebot"; "googlebot-news"; "bingbot" ]

(* A directive set: its meta element, or [None] for a header; its crawler; what it says. *)
type directives = { el : int option; content : string }

(* X-Robots-Tag lines ("googlebot: noindex, nofollow"): a name before a colon switches the
   crawler, unless it is one of the valued directives. *)
let header_directives lines =
  List.concat_map
    (fun line ->
      let out = ref [] and crawler = ref "robots" and dirs = ref [] in
      let flush () =
        if List.mem !crawler crawlers && !dirs <> [] then
          out := { el = None; content = String.concat "," (List.rev !dirs) } :: !out;
        dirs := []
      in
      List.iter
        (fun part ->
          let part = String.trim part in
          let part =
            match String.index_opt part ':' with
            | Some k ->
                let name = String.lowercase_ascii (String.trim (String.sub part 0 k)) in
                if
                  List.mem name
                    [ "max-snippet"; "max-image-preview"; "max-video-preview"; "unavailable_after" ]
                then part
                else (
                  flush ();
                  crawler := name;
                  String.trim (String.sub part (k + 1) (String.length part - k - 1)))
            | None -> part
          in
          if part <> "" then dirs := part :: !dirs)
        (String.split_on_char ',' line);
      flush ();
      List.rev !out)
    lines

let robots_check =
  Check.elements "seo.robots" [ indexability; snippets ] ~tags:[ "meta" ] (fun c ->
      let d = Ctx.dom c in
      let found = ref [] in
      let visit i =
        if not (Dom.in_template d i) then
          match Dom.attr d i "name" with
          | Some n when List.mem (String.lowercase_ascii (String.trim n)) crawlers ->
              found :=
                { el = Some i; content = Option.value ~default:"" (Dom.attr d i "content") }
                :: !found
          | _ -> ()
      in
      let finish () =
        List.iter
          (fun { el; content } ->
            let say m = match el with None -> "X-Robots-Tag: " ^ m | Some _ -> m in
            let report rule m fix = Ctx.report c rule ?el (say m) ~fix in
            let lc = String.lowercase_ascii content in
            let words =
              List.filter (( <> ) "")
                (String.split_on_char ' '
                   (String.map (fun ch -> if ch = ',' || space ch then ' ' else ch) lc))
            in
            let has w = List.mem w words in
            if has "noindex" || has "none" then
              report indexability "The page asks search engines not to index it."
                "Remove noindex for a public page; keep it for private or test pages and turn this \
                 rule off there.";
            if has "nofollow" || has "none" then
              report indexability "The page asks crawlers not to follow its links."
                "Remove nofollow when the pages it links to should be found.";
            let limit =
              List.fold_left
                (fun acc part ->
                  match String.index_opt part ':' with
                  | Some k when String.trim (String.sub part 0 k) = "max-snippet" -> (
                      match
                        int_of_string_opt
                          (String.trim (String.sub part (k + 1) (String.length part - k - 1)))
                      with
                      | Some n when n >= 0 -> (
                          match acc with Some m when m <= n -> acc | _ -> Some n)
                      | _ -> acc)
                  | _ -> acc)
                None (String.split_on_char ',' lc)
            in
            let limits =
              (if has "nosnippet" then [ "nosnippet" ] else [])
              @ match limit with Some n -> [ Printf.sprintf "max-snippet:%d" n ] | None -> []
            in
            if limits <> [] then
              report snippets
                (Printf.sprintf "The page restricts its search snippet: %s."
                   (String.concat ", " limits))
                "Remove unintended limits; nosnippet and max-snippet:0 remove the text preview and \
                 keep the page out of AI answers.")
          (List.rev !found @ header_directives (Ctx.page c).robots_header)
      in
      { visit; finish })

(* ── seo.headings ── *)

(* Not shown as the page loads: hidden, aria-hidden, or in a closed dialog or details. *)
let unshown d i = A11y.unexposed d i || Dom.closed d i

let headings_check =
  Check.elements "seo.headings" [ headings ] ~tags:[ "h1"; "h2"; "h3"; "h4"; "h5"; "h6" ] (fun c ->
      let d = Ctx.dom c in
      let previous = ref 0 and main = ref false in
      let visit i =
        if not (Dom.in_template d i || unshown d i) then begin
          let name = Dom.name d i in
          let level = Char.code name.[1] - 48 in
          if level = 1 then main := true;
          if level > !previous + 1 then
            Ctx.report c headings ~el:i
              (if !previous = 0 then Printf.sprintf "The headings start at <%s>, not <h1>." name
               else Printf.sprintf "The headings jump from <h%d> to <%s>." !previous name)
              ~fix:"Use levels for the structure and CSS for size: start at h1, skip no level.";
          previous := level;
          if blank (A11y.visible_text d i) && blank (A11y.accessible_name c i) then
            Ctx.report c headings ~el:i
              (Printf.sprintf "The <%s> has no readable text." name)
              ~fix:"Give it text, or an image with alt text."
        end
      in
      let finish () =
        if not !main then
          Ctx.report c headings no_h1
            ~fix:
              "Give the page a main heading in its HTML; hidden ones and those in templates do not \
               count."
      in
      { visit; finish })

(* ── seo.content ── *)

let nosnippet name attrs =
  Lfm_html.Html.Attr.mem attrs "data-nosnippet"
  && (name = "div" || name = "span" || name = "section")

(* Text a reader sees as the page loads, without scripts: not in hidden or closed parts, not in
   scripts, media, fields or templates; with [snippets], not in data-nosnippet parts either. *)
let rec initial_text ~snippets = function
  | [] -> false
  | Lfm_html.Html.Text t :: rest -> (not (blank t)) || initial_text ~snippets rest
  | Lfm_html.Html.Origin (_, kids) :: rest ->
      initial_text ~snippets kids || initial_text ~snippets rest
  | Lfm_html.Html.Element { name; attrs; children; _ } :: rest ->
      let has = Lfm_html.Html.Attr.mem attrs in
      let skip =
        has "hidden"
        || (match Lfm_html.Html.Attr.get attrs "aria-hidden" with
          | Some v -> ci v "true"
          | None -> false)
        || List.mem name
             [
               "script";
               "style";
               "template";
               "noscript";
               "svg";
               "canvas";
               "iframe";
               "object";
               "textarea";
               "select";
             ]
        || (name = "dialog" && not (has "open"))
        || (snippets && nosnippet name attrs)
      in
      let inside =
        if skip then false
        else if name = "details" && not (has "open") then
          let rec summary = function
            | (Lfm_html.Html.Element { name = "summary"; _ } as s) :: _ ->
                initial_text ~snippets [ s ]
            | _ :: rest -> summary rest
            | [] -> false
          in
          summary children
        else initial_text ~snippets children
      in
      inside || initial_text ~snippets rest
  | _ :: rest -> initial_text ~snippets rest

let content_check =
  Check.elements "seo.content" [ content ] (fun c ->
      let d = Ctx.dom c in
      let mains = ref [] and body = ref (-1) in
      let visit i =
        if not (Dom.foreign d i || Dom.in_template d i) then begin
          if Dom.name d i = "body" && !body < 0 then body := i;
          let main =
            Dom.name d i = "main"
            || match Dom.attr d i "role" with Some r -> String.trim r = "main" | None -> false
          in
          if main && not (unshown d i) then mains := i :: !mains
        end
      in
      let finish () =
        let mains = List.rev !mains in
        (match mains with
        | [] -> Ctx.report c content no_main ~fix:"Wrap the primary content in <main>."
        | _ :: second :: _ ->
            Ctx.report c content ~el:second "The page has more than one visible <main>."
              ~fix:"Keep one; hide inactive alternate views, or use sections."
        | _ -> ());
        let roots = if mains = [] then if !body >= 0 then [ !body ] else [] else mains in
        let readable =
          List.exists (fun i -> initial_text ~snippets:false (Dom.children d i)) roots
        in
        if not readable then
          Ctx.report c content no_text
            ~fix:
              "Render the primary content as HTML text; scripts, images, canvas and closed views \
               alone do not count."
        else begin
          let blocked i =
            let rec up p =
              p >= 0 && (nosnippet (Dom.name d p) (Dom.attrs d p) || up (Dom.parent d p))
            in
            nosnippet (Dom.name d i) (Dom.attrs d i) || up (Dom.parent d i)
          in
          if
            not
              (List.exists
                 (fun i -> (not (blocked i)) && initial_text ~snippets:true (Dom.children d i))
                 roots)
          then
            Ctx.report c content ~el:(List.hd roots)
              "All readable main content is inside data-nosnippet containers."
              ~fix:"Leave the useful text open to snippets; restrict only passages that need it."
        end
      in
      { visit; finish })

(* ── seo.social and seo.social-url ── *)

let prefixed k = String.starts_with ~prefix:"og:" k || String.starts_with ~prefix:"twitter:" k

let single_fields =
  [ "og:title"; "og:type"; "og:url"; "og:description"; "twitter:card"; "twitter:title";
    "twitter:description"; "twitter:image"; "twitter:image:src"; "twitter:url" ]
[@@ocamlformat "disable"]

let url_fields =
  [ "og:url"; "twitter:url"; "og:image"; "og:image:url"; "og:image:secure_url"; "twitter:image";
    "twitter:image:src" ]
[@@ocamlformat "disable"]

let social_check =
  Check.elements "seo.social" [ social; social_url ] ~tags:[ "meta"; "link" ] (fun c ->
      let d = Ctx.dom c in
      let fields = Hashtbl.create 16 and canonical = ref None in
      let content i = Option.value ~default:"" (Dom.attr d i "content") in
      let visit i =
        if not (Dom.in_template d i) then
          if Dom.name d i = "link" then
            begin if
              !canonical = None
              && List.mem "canonical" (Lfm_html.Html.Attr.tokens (Dom.attrs d i) "rel")
              && in_head d i
            then
              match Dom.attr d i "href" with
              | Some h when Web.public h -> canonical := Some h
              | _ -> ()
            end
          else
            let get k =
              String.lowercase_ascii (String.trim (Option.value ~default:"" (Dom.attr d i k)))
            in
            let key, by =
              let p = get "property" in
              if prefixed p then (p, "property") else (get "name", "name")
            in
            if prefixed key then begin
              Hashtbl.replace fields key
                (i :: Option.value ~default:[] (Hashtbl.find_opt fields key));
              let og = String.starts_with ~prefix:"og:" key in
              if (og && by <> "property") || ((not og) && by <> "name") then
                Ctx.report c social ~el:i
                  (Printf.sprintf "%s is set with %s=; it takes %s=." key by
                     (if og then "property" else "name"))
                  ~fix:"Use property= for Open Graph fields and name= for twitter: fields.";
              if not (in_head d i) then
                Ctx.report c social ~el:i
                  (Printf.sprintf "%s is outside <head>." key)
                  ~fix:"Move it into <head>: platforms stop reading before the body."
            end
      in
      let finish () =
        let get k = List.rev (Option.value ~default:[] (Hashtbl.find_opt fields k)) in
        let missing =
          List.filter
            (fun k ->
              let nodes = if k = "og:image" then get k @ get "og:image:url" else get k in
              not (List.exists (fun i -> not (blank (content i))) nodes))
            [ "og:title"; "og:type"; "og:url"; "og:image" ]
        in
        if missing <> [] then
          Ctx.report c social
            (no_preview ^ String.concat ", " missing ^ ".")
            ~fix:
              "Render the Open Graph fields in <head> from the page's config: its canonical URL \
               and a public image.";
        List.iter
          (fun k ->
            List.iteri
              (fun n i ->
                if n = 1 then
                  Ctx.report c social ~el:i
                    (Printf.sprintf "%s is set more than once." k)
                    ~fix:"Keep one value: platforms pick different ones. Several og:image are fine.";
                if blank (content i) && not (List.mem k [ "og:title"; "og:type"; "og:url" ]) then
                  Ctx.report c social ~el:i (Printf.sprintf "%s is empty." k)
                    ~fix:"Fill it from the config, or remove it so platforms fall back.")
              (get k))
          single_fields;
        let canonical = match !canonical with Some u -> Some u | None -> (Ctx.page c).url in
        let key u =
          match Href.parse u with Ok h -> Href.href (Href.without_fragment h) | Error _ -> u
        in
        List.iter
          (fun k ->
            List.iter
              (fun i ->
                let v = content i in
                if not (Web.public v) then
                  Ctx.report c social_url ~el:i
                    (Printf.sprintf "%s=%s is not a public absolute http(s) URL." k (Text.quote v))
                    ~fix:
                      "Use the page's public URL, and a deployed image file rather than a data: \
                       URL."
                else if k = "og:url" || k = "twitter:url" then
                  match canonical with
                  | Some can ->
                      let identity =
                        match String.index_opt v '?' with Some q -> String.sub v 0 q | None -> v
                      in
                      if key identity <> key can then
                        Ctx.report c social ~el:i
                          (Printf.sprintf "%s is %s, not the page's canonical %s." k (Text.quote v)
                             (Text.quote can))
                          ~fix:
                            "Point it at this page's canonical URL; a deliberate query variant is \
                             fine."
                  | None -> ())
              (get k))
          url_fields
      in
      { visit; finish })

let checks = [ head_check; robots_check; headings_check; content_check; social_check ]

(* ── Tests ── *)

let%fixture found ?url ?robots_header s = Probe.found ?url ?robots_header checks s

let%fixture says ?url ?robots_header s rule part =
  List.exists (fun (r, m) -> r = rule && Text.contains m part) (found ?url ?robots_header s)

let%fixture good =
  {|<!doctype html><html lang="de-AT"><head><title>T</title><meta name="description" content="D"><link rel="canonical" href="https://x.dev/a/"><meta property="og:title" content="T"><meta property="og:type" content="website"><meta property="og:url" content="https://x.dev/a/"><meta property="og:image" content="https://x.dev/a.png"></head><body><svg><title>icon</title></svg><main><h1>T</h1><p>Text.</p></main>|}

let%test "a page with its title, description, language and canonical reports nothing" =
  found ~url:"https://x.dev/a/" good = [] && found ~url:"https://X.dev:443/a/" good = []

let%test "title: missing, empty, repeated or outside head" =
  says "<html lang=en><link rel=canonical href=https://x.dev/>" "seo.listing" "no <title>"
  && says "<html lang=en><title> </title>" "seo.listing" "<title> is empty"
  && says "<title>a</title><title>b</title>" "seo.metadata" "more than one <title>"
  && says "<body><p>x</p><title>late</title>" "seo.metadata" "outside <head>"

let%test "canonical: missing, repeated, misplaced, not public HTTPS, or not the page's url" =
  let head = "<html lang=en><title>T</title><meta name=description content=d>" in
  says head "seo.metadata" "no canonical URL"
  && says
       (head ^ "<link rel=canonical href=https://x.dev/><link rel=canonical href=https://x.dev/>")
       "seo.metadata" "more than one canonical"
  && says (head ^ "<body><link rel=canonical href=https://x.dev/>") "seo.metadata" "outside <head>"
  && says
       (head ^ "<link rel=canonical href=http://x.dev/>")
       "seo.metadata" "not a public absolute HTTPS"
  && says (head ^ "<link rel=canonical href=https://x.dev/?utm=1>") "seo.metadata" "without query"
  && says (head ^ "<link rel=canonical href=https://localhost/>") "seo.metadata" "public"
  && says (head ^ "<link rel=canonical href=/a/>") "seo.metadata" "public"
  && says ~url:"https://x.dev/b/"
       (head ^ "<link rel=canonical href=https://x.dev/a/>")
       "seo.metadata" "not the page's url"
  && says (head ^ "<link rel=\"Alternate CANONICAL\" href=http://x>") "seo.metadata" "not a public"

let%test "description and language" =
  says "<title>T</title>" "seo.listing" "no meta description"
  && says "<title>T</title><meta name=description content=' '>" "seo.listing" "description is empty"
  && says "<meta name=description content=a><meta name=Description content=b>" "seo.listing"
       "more than one meta description"
  && says "<title>T</title>" "seo.listing" "does not say its language"
  && says "<html lang=english>" "seo.listing" "not a BCP 47"
  && says "<html lang=en_US>" "seo.listing" "not a BCP 47"
  && not (says "<html lang=zh-Hant-TW>" "seo.listing" "language")

let%test
    "robots: noindex, nofollow and snippet limits, in meta tags and headers; templates are inert" =
  says (good ^ "<meta name=robots content='noindex, follow'>") "seo.indexability" "not to index"
  && says (good ^ "<meta name=googlebot content=none>") "seo.indexability" "not to follow"
  && says
       (good ^ "<meta name=bingbot content='max-snippet:50, max-snippet: 20'>")
       "seo.snippets" "max-snippet:20"
  && says (good ^ "<meta name=robots content=nosnippet>") "seo.snippets" "nosnippet"
  && (not (says (good ^ "<meta name=otherbot content=noindex>") "seo.indexability" "index"))
  && (not
        (says
           (good ^ "<template><meta name=robots content=noindex></template>")
           "seo.indexability" "index"))
  && says ~robots_header:[ "googlebot: noindex" ] good "seo.indexability"
       "X-Robots-Tag: The page asks"
  && says ~robots_header:[ "max-snippet: 10" ] good "seo.snippets" "max-snippet:10"
  && not (says ~robots_header:[ "otherbot: noindex" ] good "seo.indexability" "index")

let%fixture says_ ?url s rule part = Probe.says ?url checks s rule part
let%fixture quiet ?url s rule = Probe.quiet ?url checks s rule

let%test "headings: an h1, no skipped level, no empty heading; hidden ones do not count" =
  says_ "<main><h2>a</h2></main>" "seo.headings" "start at <h2>"
  && says_ "<h1>a</h1><h3>b</h3>" "seo.headings" "jump from <h1> to <h3>"
  && says_ "<h1>a</h1><h2> </h2>" "seo.headings" "<h2> has no readable text"
  && says_ "<h1 hidden>a</h1>" "seo.headings" "no visible <h1>"
  && says_ "<details><h1>a</h1></details>" "seo.headings" "no visible <h1>"
  && says_ "<template><h1>a</h1></template>" "seo.headings" "no visible <h1>"
  && quiet
       "<h1>a</h1><h2>b</h2><h3>c</h3><h2><img src=x alt=Logo></h2><h1>again</h1><h2 \
        aria-label=x></h2>"
       "seo.headings"

let%test "content: one visible main, with text readable without scripts and open to snippets" =
  says_ "<body><p>x" "seo.content" "no visible <main>"
  && says_ "<main><p>a</main><main><p>b</main>" "seo.content" "more than one"
  && says_ "<main><div id=app></div><script>render()</script></main>" "seo.content"
       "no text readable"
  && says_ "<main><dialog><p>x</p></dialog><details><p>y</p></details></main>" "seo.content"
       "no text readable"
  && says_ "<main><div data-nosnippet><p>all of it</p></div></main>" "seo.content" "data-nosnippet"
  && quiet
       "<main><details><summary>Read me</summary><p>x</p></details></main><main hidden>alt \
        view</main>"
       "seo.content"
  && quiet "<div role=main><p>text</p><div data-nosnippet>legal</div></div>" "seo.content"

let%fixture og =
  {|<meta property="og:title" content="T"><meta property="og:type" content="website"><meta property="og:url" content="https://x.dev/a/"><meta property="og:image" content="https://x.dev/a.png">|}

let%test "social: the four Open Graph fields, single, in head, with the right attribute" =
  quiet
    (og
   ^ {|<link rel="canonical" href="https://x.dev/a/"><meta name="twitter:card" content="summary_large_image">|}
    )
    "seo.social"
  && says_ "<title>t</title>" "seo.social" "lacks og:title, og:type, og:url, og:image"
  && says_ (og ^ {|<meta name="og:description" content="d">|}) "seo.social" "set with name="
  && says_ (og ^ {|<meta property="twitter:card" content="summary">|}) "seo.social" "it takes name="
  && says_
       (og ^ {|<meta property="og:title" content="Again">|})
       "seo.social" "og:title is set more than once"
  && says_
       (og ^ {|<meta property="og:description" content=" ">|})
       "seo.social" "og:description is empty"
  && says_ ("<body><p>x</p>" ^ og) "seo.social" "outside <head>"
  && quiet (og ^ {|<meta property="og:image" content="https://x.dev/b.png">|}) "seo.social"

let%test "social URLs: public and absolute; og:url names this page" =
  says_
    (og ^ {|<meta property="og:image" content="/a.png">|})
    "seo.social-url" "og:image=\"/a.png\""
  && says_
       (og ^ {|<meta name="twitter:image" content="data:image/png;base64,AA">|})
       "seo.social-url" "twitter:image"
  && says_ ~url:"https://x.dev/b/" og "seo.social" "not the page's canonical"
  && quiet ~url:"https://x.dev/a/"
       (og ^ {|<meta property="og:url" content="https://x.dev/a/?ref=x">|})
       "seo.social-url"
  && not (says_ ~url:"https://x.dev/a/" og "seo.social" "canonical")
