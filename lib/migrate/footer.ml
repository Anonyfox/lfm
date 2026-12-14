(* Go lfm's built-in footer (internal/compile/footer.go), which the new lfm retired (design 3): the
   same markup and styles as a component of the site, so a page that showed it shows it still. *)
module J = Lfm_base.Json

let base_css =
  {css|.fox-footer{box-sizing:border-box;display:block;width:100%;max-width:none;margin:0;background:#000;color:#fff;border-top:1px solid var(--footer-accent);padding:48px 24px 20px;font-size:14px;line-height:1.6;text-align:left}.fox-footer__inner{max-width:78rem;margin:auto}.fox-footer__top{display:grid;grid-template-columns:minmax(0,1fr) minmax(0,2fr);gap:48px}.fox-footer p{margin:0}.fox-footer__wordmark{font:700 clamp(40px,5vw,64px)/1.1 var(--footer-type);letter-spacing:-.06em}.fox-footer .fox-footer__tagline{margin-top:16px;color:var(--footer-muted);max-width:28ch}.fox-footer a{color:inherit;text-underline-offset:4px}.fox-footer a:hover{color:var(--footer-accent);text-decoration:underline}.fox-footer a:focus-visible{outline:2px solid var(--footer-accent);outline-offset:4px}.fox-footer__links{display:grid;grid-template-columns:repeat(var(--footer-columns),minmax(0,1fr));gap:24px}.fox-footer__links:only-child{grid-column:1/-1}.fox-footer__group{min-width:0}.fox-footer .fox-footer__label{font:12px/1.6 var(--mono);color:var(--footer-muted);margin-bottom:12px}.fox-footer__group a{display:flex;align-items:center;min-height:44px;padding:8px 0;text-decoration:none;overflow-wrap:anywhere}.fox-footer__bottom{border-top:1px solid var(--footer-accent);margin-top:36px;padding-top:20px;display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:16px 24px}.fox-footer__craft{font:12px/1.6 var(--mono);border:1px solid var(--footer-accent);padding:0 12px;display:inline-flex;align-items:center;flex-wrap:wrap;column-gap:.4em;min-height:44px;color:var(--footer-accent)}.fox-footer__craft a,.fox-footer__credit a{display:inline-flex;align-items:center;min-height:44px}.fox-footer__credit{font-size:16px}.fox-footer__heart{color:#ff426c}.fox-footer__badges{display:flex;flex-wrap:wrap;align-items:center;gap:24px;margin-top:32px}.fox-footer__badges img{display:block;max-width:100%;object-fit:contain}@media(max-width:700px){.fox-footer{padding:36px 20px 20px}.fox-footer__top{grid-template-columns:minmax(0,1fr);gap:32px}.fox-footer__links{grid-template-columns:repeat(2,minmax(0,1fr));gap:24px 20px}.fox-footer__bottom{margin-top:28px}.fox-footer__credit{font-size:14px}}|css}

let esc s =
  let b = Buffer.create (String.length s) in
  String.iter
    (function
      | '&' -> Buffer.add_string b "&amp;"
      | '<' -> Buffer.add_string b "&lt;"
      | '>' -> Buffer.add_string b "&gt;"
      | '"' -> Buffer.add_string b "&#34;"
      | c -> Buffer.add_char b c)
    s;
  Buffer.contents b

let str l k = match List.assoc_opt k l with Some (`String s) -> s | _ -> ""
let int l k = match List.assoc_opt k l with Some (`Int i) -> i | _ -> 0
let list l k = match List.assoc_opt k l with Some (`List x) -> x | _ -> []

let component ~(urls : (string * string) list) (footer : J.t) =
  let f = match footer with `Assoc l -> l | _ -> [] in
  let url k = esc (Option.value ~default:"" (List.assoc_opt k urls)) in
  let b = Buffer.create 2048 in
  let add = Buffer.add_string b in
  let wordmark = str f "wordmark" and tagline = str f "tagline" in
  let groups = list f "groups" and badges = list f "badges" in
  add
    {|<footer class="fox-footer" data-reason="Built-in site navigation and attribution."><div class="fox-footer__inner">|};
  if wordmark <> "" || tagline <> "" || groups <> [] then begin
    add {|<div class="fox-footer__top">|};
    if wordmark <> "" || tagline <> "" then begin
      add {|<div class="fox-footer__brand">|};
      if wordmark <> "" then
        add (Printf.sprintf {|<p class="fox-footer__wordmark">%s</p>|} (esc wordmark));
      if tagline <> "" then
        add (Printf.sprintf {|<p class="fox-footer__tagline">%s</p>|} (esc tagline));
      add "</div>"
    end;
    if groups <> [] then begin
      add {|<nav class="fox-footer__links" aria-label="Footer">|};
      List.iter
        (function
          | `Assoc g ->
              add {|<div class="fox-footer__group">|};
              add (Printf.sprintf {|<p class="fox-footer__label">%s</p>|} (esc (str g "label")));
              List.iter
                (function
                  | `Assoc l ->
                      let lang = str l "lang" in
                      add
                        (Printf.sprintf {|<a href="%s"%s>%s</a>|}
                           (url (str l "urlKey"))
                           (if lang = "" then "" else Printf.sprintf {| lang="%s"|} (esc lang))
                           (esc (str l "text")))
                  | _ -> ())
                (list g "links");
              add "</div>"
          | _ -> ())
        groups;
      add "</nav>"
    end;
    add "</div>"
  end;
  if badges <> [] then begin
    add {|<div class="fox-footer__badges">|};
    List.iter
      (function
        | `Assoc a ->
            let opt k =
              match str a k with "" -> "" | v -> Printf.sprintf {| %s="%s"|} k (esc v)
            in
            add
              (Printf.sprintf
                 {|<a href="%s"%s%s><img src="%s" alt="%s" width="%d" height="%d"></a>|}
                 (url (str a "urlKey"))
                 (opt "target") (opt "rel")
                 (url (str a "srcKey"))
                 (esc (str a "alt"))
                 (int a "width") (int a "height"))
        | _ -> ())
      badges;
    add "</div>"
  end;
  add
    {|<div class="fox-footer__bottom"><p class="fox-footer__craft">crafted with <a href="https://lfm.cash/">lfm</a></p><p class="fox-footer__credit" data-reason="Owner-required verbatim attribution: Made with ♥ by Anonyfox e. K.">Made with <span class="fox-footer__heart" role="img" aria-label="love">♥</span> by <a href="https://anonyfox.com/">Anonyfox e. K.</a></p></div></div></footer>|};
  let pick k d = match str f k with "" -> d | v -> v in
  let css =
    Printf.sprintf
      ".fox-footer{--footer-accent:%s;--footer-type:%s;--footer-muted:%s;--footer-columns:%d}%s"
      (pick "accent" "#fff") (pick "type" "monospace") (pick "muted" "#aaa")
      (max 1 (List.length groups))
      base_css
  in
  (Buffer.contents b, css)

let%test "the footer of a page that set nothing: the credits, with Go's defaults" =
  let html, css = component ~urls:[] (`Assoc []) in
  Lfm_base.Text.contains html "crafted with <a href=\"https://lfm.cash/\">lfm</a>"
  && Lfm_base.Text.contains html "data-reason="
  && String.starts_with ~prefix:".fox-footer{--footer-accent:#fff;--footer-type:monospace" css

let%test "groups, links by urlKey, badges" =
  let html, _ =
    component
      ~urls:[ ("imp", "/impressum/"); ("b", "https://x.dev/b.svg") ]
      (`Assoc
         [
           ("wordmark", `String "Shop");
           ( "groups",
             `List
               [
                 `Assoc
                   [
                     ("label", `String "Recht");
                     ( "links",
                       `List [ `Assoc [ ("urlKey", `String "imp"); ("text", `String "Impressum") ] ]
                     );
                   ];
               ] );
           ( "badges",
             `List
               [
                 `Assoc
                   [
                     ("urlKey", `String "imp");
                     ("srcKey", `String "b");
                     ("alt", `String "B");
                     ("width", `Int 80);
                     ("height", `Int 20);
                   ];
               ] );
         ])
  in
  Lfm_base.Text.contains html {|<a href="/impressum/">Impressum</a>|}
  && Lfm_base.Text.contains html {|<img src="https://x.dev/b.svg" alt="B" width="80" height="20">|}
  && Lfm_base.Text.contains html {|<p class="fox-footer__wordmark">Shop</p>|}
