(* The links family's page part: links a crawler can follow and resources a secure page can load.
   Links between pages (declared, form, fragments, orphans) are checked over the whole site. *)
open Lfm_base

let behavior =
  Rule.define "links.behavior" ~severity:Severity.Warning
    "Links are crawlable, resources are HTTPS, and download links can work."
    ~help:
      "Warns for navigation that relies on a click handler or role=link instead of an href, \
       javascript: or bare # links, href on elements that are not links, HTTP resources on an \
       HTTPS page, and download links to another origin. Crawlers and keyboard users cannot follow \
       handler-only links, browsers block mixed content, and they ignore download on another \
       origin. Use <a href> for navigation and <button> for actions, serve resources over HTTPS, \
       and offer downloads from the page's own origin."

let rules = [ behavior ]
let attr d i k = Option.value ~default:"" (Dom.attr d i k)

(* HTML elements by interned tag: an integer compare, and a misspelt name fails at start-up. *)
let t_a = Tag.v "a"
let t_area = Tag.v "area"

(* The scheme of an absolute URL, lowercased; [""] for a relative one. *)
let scheme s =
  let s = String.trim s in
  match String.index_opt s ':' with
  | Some k
    when k > 0
         && String.for_all
              (fun c ->
                (c >= 'a' && c <= 'z')
                || (c >= 'A' && c <= 'Z')
                || (c >= '0' && c <= '9')
                || c = '+' || c = '-' || c = '.')
              (String.sub s 0 k) ->
      String.lowercase_ascii (String.sub s 0 k)
  | _ -> ""

(* The rel values whose link the browser fetches. *)
let fetched_rel =
  [ "stylesheet"; "icon"; "apple-touch-icon"; "preload"; "modulepreload"; "manifest"; "mask-icon" ]

(* The URLs an element makes the browser load as it renders the page. *)
let resources d i =
  let srcset () =
    List.filter_map
      (fun part -> match Text.words part with u :: _ -> Some u | [] -> None)
      (String.split_on_char ',' (attr d i "srcset"))
  in
  if Dom.foreign d i then []
  else
    match Dom.name d i with
    | "img" | "source" -> attr d i "src" :: srcset ()
    | "script" | "iframe" | "embed" | "audio" | "track" -> [ attr d i "src" ]
    | "video" -> [ attr d i "src"; attr d i "poster" ]
    | "input" when Text.equal_ci (attr d i "type") "image" -> [ attr d i "src" ]
    | "object" -> [ attr d i "data" ]
    | "link"
      when List.exists
             (fun r -> List.mem r fetched_rel)
             (Lfm_html.Html.Attr.tokens (Dom.attrs d i) "rel") ->
        [ attr d i "href" ]
    | _ -> []

let check =
  Check.elements "links.behavior"
    ~media:(Check.Screen "nothing on paper is interactive, focused or announced") [ behavior ]
    (fun c ->
      let d = Ctx.dom c in
      (* The page's own URL, parsed once. *)
      let base = Ctx.url c in
      let page_https = match base with Some b -> b.scheme = "https" | None -> false in
      let visit i =
        if not (Dom.in_template d i) then begin
          let report m fix = Ctx.report c behavior ~el:i m ~fix in
          if page_https then
            List.iter
              (fun u ->
                if scheme u = "http" then
                  report
                    (Printf.sprintf "%s loads %s over HTTP on an HTTPS page." (Dom.label d i)
                       (Text.quote u))
                    "Use the HTTPS address: browsers block or upgrade mixed content.")
              (resources d i);
          let link = Dom.is d i t_a || Dom.is d i t_area in
          let href = Dom.attr d i "href" in
          (match href with
          | Some h when link ->
              let sc = scheme h in
              if sc = "javascript" || sc = "vbscript" || String.trim h = "#" then
                report "This link runs a script or goes nowhere, instead of leading to a page."
                  "Give it a real href for navigation, or make it a <button> for an action."
          | Some _
            when (not (Dom.foreign d i))
                 && not (List.mem (Dom.name d i) [ "a"; "area"; "link"; "base" ]) ->
              report
                (Printf.sprintf "href on %s does not make a link." (Dom.label d i))
                "Use an <a href> for navigation; crawlers do not follow custom elements' hrefs."
          | _ -> ());
          if
            href = None
            && ((link && Dom.has d i "onclick") || String.trim (attr d i "role") = "link")
          then
            report "Navigation here depends on a script or role, with no href to follow."
              "Use an <a href> for navigation, and a <button> for actions.";
          match (link && Dom.has d i "download", href, base) with
          | true, Some h, Some base -> (
              match Href.parse ~base h with
              | Ok dest
                when (dest.scheme = "http" || dest.scheme = "https")
                     && (dest.scheme <> base.scheme
                        || Href.host_string dest <> Href.host_string base
                        || dest.port <> base.port) ->
                  report "download points at another origin, so browsers ignore it."
                    "Offer the file from the page's own origin, or let that server send it as a \
                     download."
              | _ -> ())
          | _ -> ()
        end
      in
      { visit; finish = ignore })

let checks = [ check ]

(* ── Tests ── *)

let%fixture says ?url s part = Probe.says ?url checks s "links.behavior" part
let%fixture quiet ?url s = Probe.quiet ?url checks s "links.behavior"

let%test "crawlable links: scripts, placeholders, handlers and hrefs on non-links" =
  says "<a href=\"javascript:void(0)\">x</a>" "runs a script or goes nowhere"
  && says "<a href=#>x</a>" "goes nowhere"
  && says "<span onclick=go() role=link>x</span>" "no href to follow"
  && says "<a onclick=go()>x</a>" "no href to follow"
  && says "<div href=/x>x</div>" "does not make a link"
  && quiet
       "<a href=/x>x</a><a href=#top>t</a><link rel=icon href=/i.png><button \
        onclick=go()>b</button><svg><a href=/s></a></svg><template><a href=#>t</a></template>"

let%test "secure pages: HTTP resources and download origins" =
  let url = "https://x.dev/p/" in
  says ~url "<img src=http://cdn.dev/a.png alt=a>" "over HTTP"
  && says ~url "<img srcset=\"/a.png 1x, http://cdn.dev/b.png 2x\" alt=a>" "http://cdn.dev/b.png"
  && says ~url "<link rel=stylesheet href=http://cdn.dev/s.css>" "over HTTP"
  && says ~url "<a href=https://other.dev/f.pdf download>f</a>" "another origin"
  && quiet ~url
       "<a href=http://other.dev/>a plain link is not a resource</a><img src=/a.png alt=a><a \
        href=/f.pdf download>f</a><a href=https://x.dev/g.pdf download>g</a>"
  && quiet "<img src=http://cdn.dev/a.png alt=a>"
