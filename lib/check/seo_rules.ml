(* The seo family's head rules: title, description, language and canonical; the robots directives
   that keep a page out of search or shorten its snippet. *)
open Lfm_base

let ci = Text.equal_ci

let metadata =
  Rule.define "seo.metadata" "One title and one exact HTTPS canonical URL, in <head>."
    ~help:
      "Errors for a repeated title or one outside <head>, and for a missing, repeated or misplaced \
       canonical link, or one that is not the page's public HTTPS URL without query or fragment, \
       or differs from the url lfm.json gives the page. Search engines index the canonical URL and \
       show the title; a wrong one hides the page or splits its ranking. Render <title> and <link \
       rel=\"canonical\" href=\"{{ page.url }}\"> once, in <head>."

let listing =
  Rule.define "seo.listing" ~severity:Severity.Warning
    "A title, a description and the page's language, as search results show them."
    ~help:
      "Warns for a missing or empty title or description, a repeated description or one outside \
       <head>, and a missing or malformed html lang. Search engines show the title and description \
       in results, and browsers and screen readers pick voices, hyphenation and translation from \
       the language. Render them from the page's config: <title>, <meta name=\"description\">, \
       <html lang=\"{{ page.language }}\">."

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

let rules = [ metadata; listing; indexability; snippets ]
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
                    ~fix:"Set <html lang=\"{{ page.language }}\">."
              | Some l when String.trim l = "" ->
                  Ctx.report c listing ~el:i "The page does not say its language (html lang)."
                    ~fix:"Set <html lang=\"{{ page.language }}\">."
              | Some l ->
                  if not (Lang_tag.well_formed l) then
                    Ctx.report c listing ~el:i
                      (Printf.sprintf "html lang=%S is not a BCP 47 language tag." l)
                      ~fix:
                        "Use a tag such as en, de-AT or zh-Hant; not a language's name, no \
                         underscores.")
      in
      let finish () =
        (match List.rev !titles with
        | [] ->
            Ctx.report c listing "The page has no <title>."
              ~fix:"Render the page's title in <title>, in <head>."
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
            Ctx.report c listing "The page has no meta description."
              ~fix:
                "Render <meta name=\"description\" content=\"{{ page.description }}\"> in <head>."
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
            Ctx.report c metadata "The page has no canonical URL."
              ~fix:"Render <link rel=\"canonical\" href=\"{{ page.url }}\"> once, in <head>."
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
                   "The canonical URL %S is not a public absolute HTTPS URL without query or \
                    fragment."
                   href)
                ~fix:"Render the page's url from lfm.json exactly: href=\"{{ page.url }}\"."
            else
              match (Ctx.page c).url with
              | Some want ->
                  let norm s = match Href.parse s with Ok u -> Href.href u | Error _ -> s in
                  if norm href <> norm want then
                    Ctx.report c metadata ~el:first
                      (Printf.sprintf "The canonical URL %S is not the page's url %S." href want)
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

let checks = [ head_check; robots_check ]

(* ── Tests ── *)

let%fixture found ?url ?robots_header s =
  match Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = s; charset = Some "utf-8" }) ] with
  | Ok [ ((), Ok d) ] ->
      Engine.run (Engine.plan checks) (Page.v ?url ?robots_header ~file:"p.html" ~bytes:s d.nodes)
      |> List.map (fun (f : Diagnostic.t) -> (Rule_id.to_string f.rule, f.message))
  | _ -> failwith "parse"

let%fixture says ?url ?robots_header s rule part =
  List.exists (fun (r, m) -> r = rule && Text.contains m part) (found ?url ?robots_header s)

let%fixture good =
  {|<!doctype html><html lang="de-AT"><head><title>T</title><meta name="description" content="D"><link rel="canonical" href="https://x.dev/a/"></head><body><svg><title>icon</title></svg>|}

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
