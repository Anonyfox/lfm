(* Chrome's Issues panel for a page as it loads. Each part follows the Blink check that raises the
   issue: mixed content (MixedContentChecker), CSP (ContentSecurityPolicy::AllowInline and
   AllowRequest, checked as the parser meets each element, so a meta policy covers what follows
   it), cookies (CookieInclusionStatus reasons), cross-origin policies (CORP and COEP), and
   deprecations (DeprecationIssueType). *)
open Lfm_base
module S = Lfm_native.Style

type finding = int option * string

let lower = String.lowercase_ascii
let attr d i k = Option.value ~default:"" (Dom.attr d i k)
let tokens s = List.filter (( <> ) "") (String.split_on_char ' ' (lower (String.trim s)))
let elements d = List.filter (fun i -> not (Dom.in_template d i)) (List.init (Dom.length d) Fun.id)

(* The page's own URL, what 'self' and same-origin mean: where it is served, else the stand-in its
   references resolve against. *)
let self c = match Ctx.url c with Some u -> u | None -> Ctx.base c
let secure_page c = match Ctx.url c with Some u -> u.scheme = "https" | None -> true

(* Potentially trustworthy (Secure Contexts): localhost and loopback addresses count as secure. *)
let local (u : Href.t) =
  match u.host with
  | Some (Domain d) -> d = "localhost" || String.ends_with ~suffix:".localhost" d
  | Some (Ipv4 a) -> String.starts_with ~prefix:"127." a
  | Some (Ipv6 a) -> a = "::1"
  | _ -> false

let same_origin (a : Href.t) (b : Href.t) =
  a.scheme = b.scheme && a.host = b.host && Csp.port_of a = Csp.port_of b

(* ── What the page loads ── *)

type load = {
  el : int;
  raw : string;  (** As written. *)
  directive : string;  (** The CSP directive it is checked under. *)
  no_cors : bool;  (** Fetched without CORS: what CORP and COEP judge. *)
  frame : bool;
}

let srcset s =
  List.filter_map
    (fun cand ->
      match List.filter (( <> ) "") (String.split_on_char ' ' (String.trim cand)) with
      | u :: _ -> Some u
      | [] -> None)
    (String.split_on_char ',' s)

let preload_directive = function
  | "script" -> Some "script-src-elem"
  | "style" -> Some "style-src-elem"
  | "image" -> Some "img-src"
  | "font" -> Some "font-src"
  | "fetch" -> Some "connect-src"
  | "audio" | "video" | "track" -> Some "media-src"
  | _ -> None

let font_file u =
  let p = match String.index_opt u '?' with Some k -> String.sub u 0 k | None -> u in
  List.exists
    (fun e -> String.ends_with ~suffix:e (lower p))
    [ ".woff2"; ".woff"; ".ttf"; ".otf"; ".eot" ]

(* Each url() and @import of a stylesheet: (reference, imported). *)
let css_urls css =
  let out = ref [] in
  let unquote u =
    let u = String.trim u in
    let n = String.length u in
    if n >= 2 && (u.[0] = '"' || u.[0] = '\'') then String.sub u 1 (n - 2) else u
  in
  let rec urls k =
    match Text.find ~from:k (lower css) "url(" with
    | None -> ()
    | Some j -> (
        match String.index_from_opt css j ')' with
        | None -> ()
        | Some e ->
            out := (unquote (String.sub css (j + 4) (e - j - 4)), false) :: !out;
            urls (e + 1))
  in
  let rec imports k =
    match Text.find ~from:k (lower css) "@import" with
    | None -> ()
    | Some j ->
        let rest = String.trim (String.sub css (j + 7) (String.length css - j - 7)) in
        (if rest <> "" && (rest.[0] = '"' || rest.[0] = '\'') then
           match String.index_from_opt rest 1 rest.[0] with
           | Some e -> out := (String.sub rest 1 (e - 1), true) :: !out
           | None -> ());
        imports (j + 7)
  in
  urls 0;
  imports 0;
  List.rev !out

(* The page's stylesheets as text: inline ones at their element, linked ones lfm ships. *)
let stylesheets c =
  let d = Ctx.dom c in
  List.filter_map
    (fun i ->
      match Dom.name d i with
      | "style" -> Some (i, Dom.raw d i)
      | "link" when List.mem "stylesheet" (tokens (attr d i "rel")) ->
          Option.map (fun css -> (i, css)) (Ctx.asset_at c (attr d i "href"))
      | _ -> None)
    (elements d)

let loads =
  Ctx.Fact.v "issues.loads" (fun c ->
      let d = Ctx.dom c in
      let l ?(no_cors = true) ?(frame = false) el raw directive =
        if String.trim raw = "" then [] else [ { el; raw; directive; no_cors; frame } ]
      in
      let markup =
        List.concat_map
          (fun i ->
            let cors = Dom.has d i "crossorigin" in
            match Dom.name d i with
            | "script" -> l ~no_cors:(not cors) i (attr d i "src") "script-src-elem"
            | "link" ->
                let rel = tokens (attr d i "rel") and href = attr d i "href" in
                if List.mem "stylesheet" rel then l ~no_cors:(not cors) i href "style-src-elem"
                else if List.mem "modulepreload" rel then l ~no_cors:false i href "script-src-elem"
                else if List.mem "manifest" rel then l ~no_cors:false i href "manifest-src"
                else if List.mem "icon" rel || List.mem "apple-touch-icon" rel then
                  l i href "img-src"
                else if List.mem "preload" rel then
                  match preload_directive (lower (attr d i "as")) with
                  | Some dir -> l ~no_cors:(not cors) i href dir
                  | None -> []
                else []
            | "img" ->
                l ~no_cors:(not cors) i (attr d i "src") "img-src"
                @ List.concat_map
                    (fun u -> l ~no_cors:(not cors) i u "img-src")
                    (srcset (attr d i "srcset"))
            | "source" ->
                let parent = Dom.name d (Dom.parent d i) in
                if parent = "picture" then
                  List.concat_map (fun u -> l i u "img-src") (srcset (attr d i "srcset"))
                else if parent = "video" || parent = "audio" then l i (attr d i "src") "media-src"
                else []
            | "video" -> l i (attr d i "src") "media-src" @ l i (attr d i "poster") "img-src"
            | "audio" | "track" -> l i (attr d i "src") "media-src"
            | "input" when lower (attr d i "type") = "image" -> l i (attr d i "src") "img-src"
            | "iframe" ->
                let s = attr d i "src" in
                if lower (String.trim s) = "about:blank" then []
                else l ~no_cors:false ~frame:true i s "frame-src"
            | "object" -> l i (attr d i "data") "object-src"
            | "embed" -> l i (attr d i "src") "object-src"
            | _ -> [])
          (elements d)
      in
      let styled =
        List.concat_map
          (fun (i, css) ->
            List.concat_map
              (fun (u, imported) ->
                if imported then l i u "style-src-elem"
                else l i u (if font_file u then "font-src" else "img-src"))
              (css_urls css))
          (stylesheets c)
      in
      markup @ styled)

let resolved c l =
  Option.bind (Ctx.resolve c l.raw) (fun u -> if u.Href.scheme = "about" then None else Some u)

(* ── Mixed content ── *)

let csp_policies =
  Ctx.Fact.v "issues.csp" (fun c ->
      let d = Ctx.dom c in
      let page = Ctx.page c in
      let header k report_only =
        List.concat_map (fun v -> Csp.parse ~report_only v) (Page.header page k)
      in
      let meta =
        List.concat_map
          (fun i ->
            if
              Dom.name d i = "meta"
              && lower (String.trim (attr d i "http-equiv")) = "content-security-policy"
            then Csp.parse ~from:i (attr d i "content")
            else [])
          (elements d)
      in
      header "content-security-policy" false
      @ header "content-security-policy-report-only" true
      @ meta)

let mixed c =
  if (not (secure_page c)) || Csp.upgrades (Ctx.Fact.get c csp_policies) then []
  else
    let d = Ctx.dom c in
    let insecure raw =
      match Ctx.resolve c raw with Some u -> u.scheme = "http" && not (local u) | None -> false
    in
    let loaded =
      List.filter_map
        (fun l -> if insecure l.raw then Some (Some l.el, l.raw ^ " loads over HTTP") else None)
        (Ctx.Fact.get c loads)
    in
    let forms =
      List.filter_map
        (fun i ->
          if Dom.name d i = "form" && insecure (attr d i "action") then
            Some (Some i, "a form sends to " ^ attr d i "action" ^ " over HTTP")
          else None)
        (elements d)
    in
    List.sort_uniq compare (loaded @ forms)

(* ── Content Security Policy ── *)

(* Scripts the browser runs: no type, a JavaScript type, a module or an import map; data blocks
   (JSON-LD, templates) are not run, so no policy judges them. *)
let runs_script t =
  match lower (String.trim t) with
  | "" | "module" | "importmap" | "text/javascript" | "application/javascript" | "text/ecmascript"
  | "application/ecmascript" | "text/jscript" ->
      true
  | _ -> false

(* The event handler attributes a page's load fires: load on the body and on what loads a file. *)
let load_handler d i =
  match Dom.name d i with
  | "body" -> List.filter (fun k -> Dom.has d i k) [ "onload"; "onpageshow" ]
  | "img" | "iframe" | "link" | "video" | "audio" | "object" | "embed" ->
      if Dom.has d i "onload" then [ "onload" ] else []
  | "script" when Dom.has d i "src" -> if Dom.has d i "onload" then [ "onload" ] else []
  | _ -> []

let csp_found =
  Ctx.Fact.v "issues.csp.found" @@ fun c ->
  match Ctx.Fact.get c csp_policies with
  | [] -> []
  | policies ->
      let d = Ctx.dom c in
      let self = self c in
      let blocked i req =
        List.exists (fun (p : Csp.policy) -> i > p.from && not (Csp.allows ~self p req)) policies
      in
      let urls =
        List.filter_map
          (fun l ->
            match resolved c l with
            | Some u
              when blocked l.el
                     (Csp.Url
                        {
                          directive = l.directive;
                          url = u;
                          nonce =
                            (if l.directive = "script-src-elem" || l.directive = "style-src-elem"
                             then attr d l.el "nonce"
                             else "");
                          integrity = attr d l.el "integrity";
                        }) ->
                Some (Some l.el, Printf.sprintf "%s is refused by its %s" l.raw l.directive)
            | _ -> None)
          (Ctx.Fact.get c loads)
      in
      let inline =
        List.concat_map
          (fun i ->
            let here =
              match Dom.name d i with
              | "script" when (not (Dom.has d i "src")) && runs_script (attr d i "type") ->
                  if
                    blocked i
                      (Csp.Element
                         {
                           directive = "script-src-elem";
                           nonce = attr d i "nonce";
                           text = Dom.raw d i;
                         })
                  then [ (Some i, "an inline script is refused by its script-src") ]
                  else []
              | "style" ->
                  if
                    blocked i
                      (Csp.Element
                         {
                           directive = "style-src-elem";
                           nonce = attr d i "nonce";
                           text = Dom.raw d i;
                         })
                  then [ (Some i, "an inline <style> is refused by its style-src") ]
                  else []
              | "base" when Dom.has d i "href" -> (
                  match Ctx.resolve c (attr d i "href") with
                  | Some u
                    when blocked i
                           (Csp.Url { directive = "base-uri"; url = u; nonce = ""; integrity = "" })
                    ->
                      [ (Some i, "the <base> URL is refused by its base-uri") ]
                  | _ -> [])
              | _ -> []
            in
            let style =
              match Dom.attr d i "style" with
              | Some s when blocked i (Csp.Attribute { directive = "style-src-attr"; text = s }) ->
                  [ (Some i, "a style attribute is refused by its style-src") ]
              | _ -> []
            in
            let handlers =
              List.filter_map
                (fun k ->
                  if blocked i (Csp.Attribute { directive = "script-src-attr"; text = attr d i k })
                  then Some (Some i, Printf.sprintf "the %s handler is refused by its script-src" k)
                  else None)
                (load_handler d i)
            in
            here @ style @ handlers)
          (elements d)
      in
      List.sort_uniq compare (urls @ inline)

let csp c = Ctx.Fact.get c csp_found

(* What a script did counts only when the policy let it run. *)
let ran c (p : S.problem) =
  let d = Ctx.dom c in
  p.el < 0
  || not
       (Dom.name d p.el = "script"
       && List.exists (fun (el, _) -> el = Some p.el) (Ctx.Fact.get c csp_found))

(* ── Cookies ── *)

let cookies c =
  let page = Ctx.page c in
  let self = self c in
  let from_answers =
    let answers =
      (match page.fetched with Some f -> [ (f.answer, None) ] | None -> [])
      @ List.filter_map
          (fun l ->
            Option.bind (resolved c l) (fun u ->
                Option.map
                  (fun a -> (a, Some l.el))
                  (page.answer (Href.href (Href.without_fragment u)))))
          (Ctx.Fact.get c loads)
    in
    List.concat_map
      (fun ((a : Page.answer), el) ->
        List.filter_map
          (fun (by, line) ->
            Option.map
              (fun by -> (el, Cookies.judge ~page:self ~set_by:by line))
              (Result.to_option (Href.parse by)))
          a.cookies)
      answers
  in
  let written =
    match Styles.script c with
    | None -> []
    | Some s ->
        List.filter_map
          (fun (p : S.problem) ->
            if p.kind = S.Cookie_written && ran c p then
              Some
                ( (if p.el >= 0 then Some p.el else None),
                  Cookies.judge ~page:self ~set_by:self p.message )
            else None)
          s.problems
  in
  let seen = Hashtbl.create 8 in
  List.filter
    (fun (_, (k : Cookies.t)) ->
      let key = (k.name, k.set_by) in
      (not (Hashtbl.mem seen key))
      &&
      (Hashtbl.replace seen key ();
       true))
    (from_answers @ written)

(* ── Cross-origin policies ── *)

let blocked c =
  let page = Ctx.page c in
  match page.fetched with
  | None -> []
  | Some f ->
      let self = self c in
      let coep =
        match List.assoc_opt "cross-origin-embedder-policy" f.answer.headers with
        | Some v -> lower (String.trim (List.hd (String.split_on_char ';' v)))
        | None -> ""
      in
      List.sort_uniq compare
        (List.filter_map
           (fun l ->
             match resolved c l with
             | None -> None
             | Some u -> (
                 match page.answer (Href.href (Href.without_fragment u)) with
                 | None -> None
                 | Some a -> (
                     let h k =
                       Option.map (fun v -> lower (String.trim v)) (List.assoc_opt k a.headers)
                     in
                     let cross = not (same_origin self u) in
                     let refused why =
                       Some (Some l.el, Printf.sprintf "%s is blocked: %s" l.raw why)
                     in
                     if l.frame then
                       if
                         coep = "require-corp" && cross
                         && not
                              (List.mem
                                 (Option.value ~default:"" (h "cross-origin-embedder-policy"))
                                 [ "require-corp"; "credentialless" ])
                       then
                         refused
                           "the page requires COEP, and the frame sends no \
                            Cross-Origin-Embedder-Policy"
                       else None
                     else if not l.no_cors then None
                     else
                       match h "cross-origin-resource-policy" with
                       | Some "same-origin" when cross ->
                           refused "its Cross-Origin-Resource-Policy is same-origin"
                       | Some "same-site" when not (Psl.same_site self u) ->
                           refused "its Cross-Origin-Resource-Policy is same-site"
                       | None when coep = "require-corp" && cross ->
                           refused
                             "the page requires COEP, and the file sends no \
                              Cross-Origin-Resource-Policy"
                       | _ -> None)))
           (Ctx.Fact.get c loads))

(* ── Deprecations ── *)

(* Each deprecation lfm can see, as Chrome's message says it (Lighthouse's deprecations-strings),
   one clause each so a finding can list several. *)
let deprecation_text = function
  | "CanRequestURLHTTPContainingNewline" ->
      "a URL with both a removed newline or tab and a < is blocked: remove the newlines and encode \
       the <"
  | "CSSSelectorInternalMediaControlsOverlayCastButton" ->
      "the -internal-media-controls-overlay-cast-button selector is deprecated: use the \
       disableRemotePlayback attribute"
  | "CSSValueAppearanceSliderVertical" ->
      "appearance: slider-vertical is not standardized and will be removed"
  | "DataUrlInSvgUse" -> "a data: URL in an SVG <use> is deprecated and will be removed"
  | "DocumentCreateEventKeyboardEvents" ->
      "document.createEvent('KeyboardEvents') is deprecated: use new KeyboardEvent()"
  | "DocumentCreateEventTransitionEvent" ->
      "document.createEvent('TransitionEvent') is deprecated: use new TransitionEvent()"
  | "GeolocationInsecureOrigin" ->
      "geolocation no longer works on a page served over HTTP: serve it over HTTPS"
  | "GetUserMediaInsecureOrigin" ->
      "getUserMedia() no longer works on a page served over HTTP: serve it over HTTPS"
  | "IntlV8BreakIterator" -> "Intl.v8BreakIterator is deprecated: use Intl.Segmenter"
  | "NotificationInsecureOrigin" ->
      "notifications no longer work on a page served over HTTP: serve it over HTTPS"
  | "PictureSourceSrc" -> "<source src> inside <picture> is ignored: use srcset"
  | "PrefixedCancelAnimationFrame" ->
      "webkitCancelAnimationFrame is vendor-specific: use cancelAnimationFrame"
  | "PrefixedRequestAnimationFrame" ->
      "webkitRequestAnimationFrame is vendor-specific: use requestAnimationFrame"
  | "PrefixedVideoDisplayingFullscreen" ->
      "video.webkitDisplayingFullscreen is deprecated: use document.fullscreenElement"
  | "PrefixedVideoEnterFullscreen" | "PrefixedVideoEnterFullScreen" ->
      "video.webkitEnterFullscreen() is deprecated: use requestFullscreen()"
  | "PrefixedVideoExitFullscreen" | "PrefixedVideoExitFullScreen" ->
      "video.webkitExitFullscreen() is deprecated: use document.exitFullscreen()"
  | "PrefixedVideoSupportsFullscreen" ->
      "video.webkitSupportsFullscreen is deprecated: use document.fullscreenEnabled"
  | "RangeExpand" -> "Range.expand() is deprecated: use Selection.modify()"
  | "RequestedSubresourceWithEmbeddedCredentials" ->
      "a URL with a user name or password in it is blocked"
  | "UnloadHandler" ->
      "unload listeners are deprecated and will be removed: use pagehide or visibilitychange"
  | "XMLHttpRequestSynchronousInNonWorkerOutsideBeforeUnload" ->
      "a synchronous XMLHttpRequest blocks the page and is deprecated: make it asynchronous or use \
       fetch()"
  | "XSLT" -> "XSLTProcessor is deprecated by all browsers and will be removed"
  | t -> t

let deprecations c =
  let d = Ctx.dom c in
  let at el t = (el, deprecation_text t) in
  let markup =
    List.concat_map
      (fun i ->
        let name = Dom.name d i in
        List.concat
          [
            (if name = "source" && Dom.name d (Dom.parent d i) = "picture" && Dom.has d i "src" then
               [ at (Some i) "PictureSourceSrc" ]
             else []);
            (if
               name = "use" && Dom.foreign d i
               && List.exists
                    (fun k -> String.starts_with ~prefix:"data:" (lower (String.trim (attr d i k))))
                    [ "href"; "xlink:href" ]
             then [ at (Some i) "DataUrlInSvgUse" ]
             else []);
            (if (name = "body" || name = "frameset") && Dom.has d i "onunload" then
               [ at (Some i) "UnloadHandler" ]
             else []);
          ])
      (elements d)
  in
  let urls =
    List.concat_map
      (fun l ->
        (if
           String.exists (fun ch -> ch = '\n' || ch = '\r' || ch = '\t') l.raw
           && String.contains l.raw '<'
         then [ at (Some l.el) "CanRequestURLHTTPContainingNewline" ]
         else [])
        @
        match Ctx.resolve c l.raw with
        | Some u when u.username <> "" || u.password <> "" ->
            [ at (Some l.el) "RequestedSubresourceWithEmbeddedCredentials" ]
        | _ -> [])
      (Ctx.Fact.get c loads)
  in
  let css =
    List.concat_map
      (fun (i, css) ->
        let l = lower css in
        (if Text.contains l "-internal-media-controls-overlay-cast-button" then
           [ at (Some i) "CSSSelectorInternalMediaControlsOverlayCastButton" ]
         else [])
        @
        let squeezed = String.concat "" (String.split_on_char ' ' l) in
        if Text.contains squeezed "appearance:slider-vertical" then
          [ at (Some i) "CSSValueAppearanceSliderVertical" ]
        else [])
      (stylesheets c)
  in
  let scripts =
    match Styles.script c with
    | None -> []
    | Some s ->
        List.filter_map
          (fun (p : S.problem) ->
            if p.kind = S.Deprecated && ran c p then
              Some (at (if p.el >= 0 then Some p.el else None) p.message)
            else None)
          s.problems
  in
  List.sort_uniq compare (markup @ urls @ css @ scripts)

(* ── Tests ── *)

let%fixture run ?url ?fetched ?answer s f = f (Ctx.make (Probe.page ?url ?fetched ?answer s))

let%test "mixed content: HTTP files and form targets on an HTTPS page, localhost and upgrades aside"
    =
  let page =
    {|<link rel=stylesheet href="http://cdn.example/a.css"><img src="http://localhost:3000/x.png"><form action="http://forms.example/send"></form>|}
  in
  let found = run ~url:"https://shop.dev/" page mixed in
  List.sort compare (List.map snd found)
  = [
      "a form sends to http://forms.example/send over HTTP";
      "http://cdn.example/a.css loads over HTTP";
    ]
  && run ~url:"http://shop.dev/" page mixed = []
  && run ~url:"https://shop.dev/"
       ({|<meta http-equiv="Content-Security-Policy" content="upgrade-insecure-requests">|} ^ page)
       mixed
     = []

let%test "CSP: a meta policy covers what follows it; inline code, style attributes, load handlers" =
  let page =
    {|<script>one()</script><meta http-equiv="Content-Security-Policy" content="default-src 'self'; style-src 'self'"><script>two()</script><script type="application/ld+json">{}</script><p style="color:red">x</p><img src="https://elsewhere.example/a.png" onload="go()"><link rel=stylesheet href="/s.css" media=print onload="this.media='all'">|}
  in
  List.sort compare (List.map snd (run ~url:"https://shop.dev/" page csp))
  = [
      "a style attribute is refused by its style-src";
      "an inline script is refused by its script-src";
      "https://elsewhere.example/a.png is refused by its img-src";
      "the onload handler is refused by its script-src";
      "the onload handler is refused by its script-src";
    ]

let%test "CSP from a fetched page's headers, report-only included; none without a policy" =
  let fetched = Probe.served [ ("content-security-policy-report-only", "img-src 'none'") ] in
  List.map snd (run ~url:"https://shop.dev/" ~fetched {|<img src="/a.png">|} csp)
  = [ "/a.png is refused by its img-src" ]
  && run ~url:"https://shop.dev/" {|<img src="/a.png"><script>x()</script>|} csp = []

let%test "cookies from responses, by site; blocked by CORP and COEP" =
  let answer = function
    | "https://tracker.example/p.gif" ->
        Some
          {
            Page.status = 200;
            headers = [ ("cross-origin-resource-policy", "same-origin") ];
            cookies = [ ("https://tracker.example/p.gif", "id=1; SameSite=None; Secure") ];
          }
    | "https://cdn.shop.dev/a.png" ->
        Some
          { Page.status = 200; headers = []; cookies = [ ("https://cdn.shop.dev/a.png", "ok=1") ] }
    | _ -> None
  in
  let fetched =
    Probe.served ~asked:"https://shop.dev/" [ ("cross-origin-embedder-policy", "require-corp") ]
  in
  let page = {|<img src="https://tracker.example/p.gif"><img src="https://cdn.shop.dev/a.png">|} in
  let cs = run ~url:"https://shop.dev/" ~fetched ~answer page cookies in
  let bs = run ~url:"https://shop.dev/" ~fetched ~answer page blocked in
  List.map (fun (_, (k : Cookies.t)) -> (k.name, k.third_party)) cs
  = [ ("id", true); ("ok", false) ]
  && List.sort compare (List.map snd bs)
     = [
         "https://cdn.shop.dev/a.png is blocked: the page requires COEP, and the file sends no \
          Cross-Origin-Resource-Policy";
         "https://tracker.example/p.gif is blocked: its Cross-Origin-Resource-Policy is same-origin";
       ]

let%test "deprecations in markup, URLs and stylesheets, in Chrome's words" =
  let page =
    {|<picture><source src="/a.png"><img src="/a.png"></picture><img src="https://u:p@x.example/a.png"><style>input{appearance: slider-vertical}</style><body onunload="bye()">|}
  in
  let found = List.map snd (run ~url:"https://shop.dev/" page deprecations) in
  List.length found = 4
  && List.mem (deprecation_text "PictureSourceSrc") found
  && List.mem (deprecation_text "RequestedSubresourceWithEmbeddedCredentials") found
  && List.mem (deprecation_text "CSSValueAppearanceSliderVertical") found
  && List.mem (deprecation_text "UnloadHandler") found
