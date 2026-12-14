(* The html family: the document's frame (doctype and encoding), the content model, IDs, the
   references between elements, and embedded JSON. Markup the browser repairs is html.syntax, which
   the oracle reports where lfm builds pages. *)
open Lfm_base

let ci = Text.equal_ci

let document =
  Rule.define "html.document" "One HTML5 doctype and one early UTF-8 encoding declaration."
    ~help:
      "Errors for a missing, repeated or legacy doctype, and for an encoding declaration that is \
       not UTF-8, is repeated, or ends after the first 1,024 bytes of the page. Without the \
       doctype browsers render in quirks mode, and a late or wrong declaration makes them guess \
       the encoding, which garbles text. Start the page with <!doctype html> and put <meta \
       charset=\"utf-8\"> first in <head>."

let charset =
  Rule.define "html.charset" ~severity:Severity.Warning "The page declares its encoding."
    ~help:
      "Warns when no <meta charset> (or http-equiv content-type) declares the encoding. Browsers \
       then rely on the server's header, and guess when it has none, which garbles text saved or \
       served elsewhere. Put <meta charset=\"utf-8\"> first in <head>."

let content_model =
  Rule.define "html.content-model"
    "Restricted elements sit in valid parents, and interactive elements do not nest."
    ~help:
      "Errors when list items, table parts, summary, legend, source or track sit outside their \
       required parent, when a container holds children or text it may not, when links or buttons \
       contain other interactive elements, forms contain forms or labels contain labels, or when \
       block elements sit inside phrasing elements such as <span> or <button>. Browsers \
       restructure such markup or give it no meaning, which breaks layout, clicks and screen \
       readers. Move the element into a valid container, or make nested controls siblings."

let ids =
  Rule.define "html.ids" "Element IDs are unique, not empty and without spaces."
    ~help:
      "Errors for duplicate IDs, and IDs that are empty or contain spaces, outside templates. \
       Labels, ARIA references, fragment links and scripts then reach the wrong element or none. \
       Give each element a unique ID and update the references to it."

let references =
  Rule.define "html.references"
    "ID references in labels, forms, ARIA and popovers point at existing elements."
    ~help:
      "Errors when for, form, list, headers, popovertarget, commandfor or an aria-* reference \
       names an ID no element on the page has. A dangling reference leaves a field unlabelled or a \
       control unwired. Add the target element or fix the reference; a target created by script \
       cannot be verified."

let json =
  Rule.define "html.json"
    "Embedded JSON, JSON-LD, import maps and speculation rules are valid JSON."
    ~help:
      "Errors when an inline JSON script does not parse. Browsers, crawlers and scripts discard \
       invalid JSON entirely, so structured data, import maps or prefetch rules silently stop \
       working. Write strict JSON: no comments, no trailing commas."

let reason =
  Rule.define "html.reason" "Each data-reason says why, in words."
    ~help:
      "Errors when a data-reason holds no reason: fewer than three words, an ellipsis, or a marker \
       of unfinished work. data-reason exempts an element from the copy and design rules, so the \
       reason is the record of a deliberate choice; cite the research ID or the concept section \
       that calls for it."

(* ── Tag sets, as arrays indexed by tag ── *)

let set names =
  let a = Array.make Tag.count false in
  List.iter (fun n -> a.(Tag.to_int (Tag.v n)) <- true) names;
  a

let mem a t = a.(Tag.to_int t)
let head_content = [ "title"; "meta"; "link"; "script"; "style"; "base"; "noscript"; "template" ]

(* Per tag, the children it may hold, when it restricts them. *)
let allowed =
  let a = Array.make Tag.count None in
  List.iter
    (fun (parent, kids) -> a.(Tag.to_int (Tag.v parent)) <- Some (set kids))
    [
      ("head", head_content);
      ("ul", [ "li"; "script"; "template" ]);
      ("ol", [ "li"; "script"; "template" ]);
      ("table", [ "caption"; "colgroup"; "thead"; "tbody"; "tfoot"; "tr"; "script"; "template" ]);
      ("thead", [ "tr"; "script"; "template" ]);
      ("tbody", [ "tr"; "script"; "template" ]);
      ("tfoot", [ "tr"; "script"; "template" ]);
      ("tr", [ "td"; "th"; "script"; "template" ]);
      ("colgroup", [ "col"; "template" ]);
      ("optgroup", [ "option"; "script"; "template" ]);
      ("picture", [ "source"; "img"; "script"; "template" ]);
    ];
  a

(* Per tag, the parents it needs, when it needs one. *)
let parents =
  let a = Array.make Tag.count None in
  List.iter
    (fun (child, ps) -> a.(Tag.to_int (Tag.v child)) <- Some (ps, set ps))
    [
      ("li", [ "ul"; "ol"; "menu" ]);
      ("dt", [ "dl"; "div" ]);
      ("dd", [ "dl"; "div" ]);
      ("tr", [ "table"; "thead"; "tbody"; "tfoot" ]);
      ("td", [ "tr" ]);
      ("th", [ "tr" ]);
      ("caption", [ "table" ]);
      ("colgroup", [ "table" ]);
      ("col", [ "colgroup" ]);
      ("thead", [ "table" ]);
      ("tbody", [ "table" ]);
      ("tfoot", [ "table" ]);
      ("summary", [ "details" ]);
      ("legend", [ "fieldset" ]);
      ("source", [ "picture"; "audio"; "video" ]);
      ("track", [ "audio"; "video" ]);
    ];
  a

(* Elements whose content is phrasing only, and the flow elements that may not go there. *)
let phrasing_only =
  set
    [
      "p";
      "h1";
      "h2";
      "h3";
      "h4";
      "h5";
      "h6";
      "pre";
      "span";
      "strong";
      "em";
      "b";
      "i";
      "u";
      "small";
      "sub";
      "sup";
      "s";
      "mark";
      "q";
      "cite";
      "code";
      "samp";
      "kbd";
      "var";
      "abbr";
      "time";
      "data";
      "label";
      "button";
    ]

let flow_only =
  set
    [
      "address";
      "article";
      "aside";
      "blockquote";
      "details";
      "dialog";
      "div";
      "dl";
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
      "hgroup";
      "hr";
      "main";
      "menu";
      "nav";
      "ol";
      "p";
      "pre";
      "search";
      "section";
      "table";
      "ul";
    ]

let space c = c = ' ' || c = '\t' || c = '\n' || c = '\r' || c = '\012'
let blank s = String.for_all space s
let t_template = Tag.v "template"
let t_a = Tag.v "a"
let t_button = Tag.v "button"
let t_form = Tag.v "form"
let t_label = Tag.v "label"
let t_input = Tag.v "input"
let media = set [ "audio"; "video" ]
let always_interactive = set [ "button"; "select"; "textarea"; "details"; "embed"; "iframe" ]

let interactive d i =
  let t = Dom.tag d i in
  if t = t_a then Dom.has d i "href"
  else if t = t_input then
    not (match Dom.attr d i "type" with Some v -> ci (String.trim v) "hidden" | None -> false)
  else if mem media t then Dom.has d i "controls"
  else mem always_interactive t || Dom.has d i "tabindex"

(* ── html.document and html.charset ── *)

(* The doctypes the standard allows: the short one, and the legacy-compat one for generators that
   cannot write it. *)
let modern d = ci d "doctype html" || ci d {|doctype html SYSTEM "about:legacy-compat"|}

(* Where the first <meta> that names a charset ends in the bytes, comments skipped: browsers read
   the encoding only from the first 1,024 bytes. *)
let declaration_end s =
  let n = String.length s in
  let rec scan i = match String.index_from_opt s (min i n) '<' with None -> None | Some i -> at i
  and at i =
    if i >= n then None
    else if Text.at s i "<!--" then
      match Text.find ~from:(i + 4) s "-->" with Some j -> scan (j + 3) | None -> None
    else if Text.at_ci s i "<meta" && i + 5 < n && (space s.[i + 5] || s.[i + 5] = '/') then
      (* The tag's end, quoted values skipped. *)
      let rec close j q =
        if j >= n then None
        else
          match (q, s.[j]) with
          | None, '>' -> Some j
          | None, (('"' | '\'') as c) -> close (j + 1) (Some c)
          | Some c, c' when c = c' -> close (j + 1) None
          | _ -> close (j + 1) q
      in
      match close (i + 5) None with
      | None -> None
      | Some j ->
          let tag = String.sub s i (j - i) in
          if Text.contains (String.lowercase_ascii tag) "charset" then Some (j + 1) else scan (j + 1)
    else scan (i + 1)
  in
  scan 0

(* The charset a <meta> declares: [charset=], or a content-type [http-equiv]'s [content]. *)
let declared d i =
  match Dom.attr d i "charset" with
  | Some c -> Some (String.trim c)
  | None -> (
      match (Dom.attr d i "http-equiv", Dom.attr d i "content") with
      | Some h, Some c when ci (String.trim h) "content-type" -> (
          let lc = String.lowercase_ascii c in
          match Text.find lc "charset=" with
          | Some k ->
              let v = String.sub c (k + 8) (String.length c - k - 8) in
              let v = String.trim v in
              let v =
                if String.length v > 0 && (v.[0] = '"' || v.[0] = '\'') then
                  String.sub v 1 (String.length v - 1)
                else v
              in
              let stop =
                match String.index_from_opt v 0 ';' with Some e -> e | None -> String.length v
              in
              let v = String.sub v 0 stop in
              let v =
                if
                  String.length v > 0
                  && (v.[String.length v - 1] = '"' || v.[String.length v - 1] = '\'')
                then String.sub v 0 (String.length v - 1)
                else v
              in
              Some (String.trim v)
          | None -> None)
      | _ -> None)

let doctype_check =
  Check.page "html.document doctype"
    ~media:(Check.Screen "lfm writes a printable's document, its charset and its head") [ document ]
    (fun c ->
      let doctypes =
        List.filter_map
          (function Lfm_html.Html.Doctype t -> Some t | _ -> None)
          (Ctx.page c).nodes
      in
      match doctypes with
      | [] ->
          Ctx.report c document "The page has no doctype: browsers render it in quirks mode."
            ~fix:"Start the page with <!doctype html>."
      | first :: rest ->
          if not (modern first) then
            Ctx.report c document
              (Printf.sprintf "<!%s> is a legacy doctype; browsers may render in another mode."
                 first)
              ~fix:"Use <!doctype html>.";
          if rest <> [] then
            Ctx.report c document "The page has more than one doctype."
              ~fix:"Keep one <!doctype html>, at the very start.")

let encoding_check =
  Check.elements "html.document encoding"
    ~media:(Check.Screen "lfm writes a printable's document, its charset and its head")
    [ document; charset ] ~tags:[ "meta" ] (fun c ->
      let d = Ctx.dom c in
      let seen = ref [] in
      {
        visit =
          (fun i ->
            if not (Dom.in_template d i) then
              match declared d i with Some v -> seen := (i, v) :: !seen | None -> ());
        finish =
          (fun () ->
            match List.rev !seen with
            | [] ->
                Ctx.report c charset "The page does not declare its encoding."
                  ~fix:"Put <meta charset=\"utf-8\"> first in <head>."
            | (first, _) :: rest as all -> (
                List.iter
                  (fun (i, v) ->
                    if not (ci v "utf-8" || ci v "utf8") then
                      Ctx.report c document ~el:i
                        (Printf.sprintf "The page declares the encoding %s; lfm pages are UTF-8."
                           (Text.quote v))
                        ~fix:"Use <meta charset=\"utf-8\">.")
                  all;
                List.iter
                  (fun (i, _) ->
                    Ctx.report c document ~el:i "The page declares its encoding more than once."
                      ~fix:"Keep a single <meta charset=\"utf-8\">, first in <head>.")
                  rest;
                match declaration_end (Ctx.page c).bytes with
                | Some e when e > 1024 ->
                    Ctx.report c document ~el:first
                      (Printf.sprintf
                         "The encoding declaration ends at byte %d; browsers look only at the \
                          first 1,024."
                         e)
                      ~fix:"Move <meta charset=\"utf-8\"> to the start of <head>."
                | _ -> ()));
      })

(* ── html.content-model ── *)

let content_check =
  Check.elements "html.content-model" ~media:Check.Both [ content_model ] (fun c ->
      let d = Ctx.dom c in
      let near = Array.init 6 (fun _ -> Scope.create d) in
      let template = near.(0) and form = near.(1) and label = near.(2) and a = near.(3) in
      let button = near.(4) and phrasing = near.(5) in
      let report i what fix = Ctx.report c content_model ~el:i what ~fix in
      let visit i =
        if not (Dom.foreign d i) then begin
          let t = Dom.tag d i in
          let name = Dom.name d i in
          (match allowed.(Tag.to_int t) with
          | Some ok ->
              let text = ref false in
              List.iter
                (function Lfm_html.Html.Text s when not (blank s) -> text := true | _ -> ())
                (Dom.children d i);
              if !text then
                report i
                  (Printf.sprintf "Text directly inside <%s> belongs in one of its child elements."
                     name)
                  "Wrap the text in the right child element, or move it out.";
              let k = ref (Dom.first_child d i) in
              while !k >= 0 do
                if not (mem ok (Dom.tag d !k)) then
                  report !k
                    (Printf.sprintf "<%s> cannot be a direct child of <%s>." (Dom.name d !k) name)
                    "Move it into a container it may sit in.";
                k := Dom.next_sibling d !k
              done
          | None -> ());
          (match parents.(Tag.to_int t) with
          | Some (names, ok) ->
              let p = Dom.parent d i in
              (* A template's content is a fragment that a script places: its parent is not known. *)
              if p >= 0 && (not (Dom.is d p t_template)) && not (mem ok (Dom.tag d p)) then
                report i
                  (Printf.sprintf "<%s> cannot sit inside <%s>; it belongs in %s." name
                     (Dom.name d p)
                     (String.concat " or " (List.map (fun n -> "<" ^ n ^ ">") names)))
                  (Printf.sprintf "Put the <%s> inside its required parent." name)
          | None -> ());
          (* The nearest ancestor this element may not be in, inside the nearest template. *)
          let floor = Scope.nearest template i in
          let inter = interactive d i in
          (* The nearest ancestor among those this element may not be inside. *)
          let near applies scope best =
            if applies then
              let p = Scope.nearest scope i in
              if p > floor && p > best then p else best
            else best
          in
          let nested =
            -1
            |> near (t = t_form) form
            |> near (t = t_label) label
            |> near (t = t_a || inter) a
            |> near inter button
          in
          let ph = if mem flow_only t then Scope.nearest phrasing i else -1 in
          (match nested with
          | p when p >= 0 && p >= ph ->
              report i
                (Printf.sprintf "<%s> cannot be nested inside <%s>: browsers %s." name
                   (Dom.name d p)
                   (if t = t_form || t = t_label then "ignore the inner one"
                    else "split or misroute the click"))
                "Make the two siblings instead of placing one inside the other."
          | _ ->
              if ph > floor then
                report i
                  (Printf.sprintf "<%s> is a block element and cannot sit inside <%s>." name
                     (Dom.name d ph))
                  (Printf.sprintf
                     "Move the <%s> out of the <%s>, or use a phrasing element such as <span>." name
                     (Dom.name d ph)));
          if t = t_template then Scope.push template i;
          if t = t_form then Scope.push form i;
          if t = t_label then Scope.push label i;
          if t = t_a then Scope.push a i;
          if t = t_button then Scope.push button i;
          if mem phrasing_only t then Scope.push phrasing i
        end
      in
      { visit; finish = ignore })

(* ── html.ids ── *)

let short = Ids.short

let ids_check =
  Check.elements "html.ids"
    ~media:
      (Check.Screen "paper: printable.refs judges ids with Ids at build, where page-refs resolve")
    [ ids ] (fun c ->
      let d = Ctx.dom c in
      let seen = Ids.seen () in
      {
        visit =
          (fun i ->
            if not (Dom.in_template d i) then
              match Dom.attr d i "id" with
              | None -> ()
              | Some id -> (
                  match Ids.add seen id with
                  | Some (message, fix) -> Ctx.report c ids ~el:i message ~fix
                  | None -> ()));
        finish = ignore;
      })

(* ── html.references ── *)

(* The attributes that name other elements by ID; single ones hold one ID, the rest a list. *)
let is_reference = function
  | "aria-labelledby" | "aria-describedby" | "aria-controls" | "aria-owns" | "aria-activedescendant"
  | "aria-details" | "aria-errormessage" | "aria-flowto" | "headers" | "list" | "form" | "for"
  | "popovertarget" | "commandfor" ->
      true
  | _ -> false

let typed d i v = match Dom.attr d i "type" with Some t -> ci (String.trim t) v | None -> false
let form_owners = set [ "button"; "fieldset"; "input"; "object"; "output"; "select"; "textarea" ]
let t_output = Tag.v "output"
let cells = set [ "td"; "th" ]

(* Foreign elements are Tag.other, so the native attributes apply to HTML elements only; ARIA
   references apply to all. *)
let applies d i key =
  let t = Dom.tag d i in
  match key with
  | "form" -> mem form_owners t
  | "list" -> t = t_input
  | "for" -> t = t_label || t = t_output
  | "headers" -> mem cells t
  | "commandfor" -> t = t_button
  | "popovertarget" -> t = t_button || (t = t_input && typed d i "button")
  | _ -> true

let single d i key =
  (key = "for" && Dom.is d i t_label)
  || key = "form" || key = "list" || key = "popovertarget" || key = "commandfor"
  || key = "aria-activedescendant" || key = "aria-details" || key = "aria-errormessage"

let tokens s =
  List.filter
    (fun t -> t <> "")
    (String.split_on_char ' ' (String.map (fun c -> if space c then ' ' else c) s))

let references_check =
  Check.elements "html.references" ~media:Check.Both [ references ] (fun c ->
      let d = Ctx.dom c in
      let ids = Hashtbl.create 64 and refs = ref [] in
      {
        visit =
          (fun i ->
            (* One pass over the element's own attributes: most have none of the keys. *)
            if not (Dom.in_template d i) then
              List.iter
                (fun (key, v) ->
                  match v with
                  | Some v when key = "id" -> Hashtbl.replace ids (Lfm_html.Html.unescape v) ()
                  | Some v when is_reference key && applies d i key ->
                      let v = Lfm_html.Html.unescape v in
                      if String.trim v <> "" then
                        List.iter
                          (fun id -> refs := (i, key, id) :: !refs)
                          (if single d i key then [ v ] else tokens v)
                  | _ -> ())
                (Dom.attrs d i));
        finish =
          (fun () ->
            List.iter
              (fun (i, key, id) ->
                if not (Hashtbl.mem ids id) then
                  Ctx.report c references ~el:i
                    (Printf.sprintf "%s names the id %s, which no element on the page has." key
                       (Text.quote (short id)))
                    ~fix:"Add the target element, or fix or remove the reference.")
              (List.rev !refs));
      })

(* ── html.json ── *)

let json_check =
  Check.each "html.json" ~media:(Check.Screen "a printable has no scripts") [ json ]
    ~tags:[ "script" ] (fun c i ->
      let d = Ctx.dom c in
      match Dom.attr d i "type" with
      | Some t -> (
          let t = String.lowercase_ascii (String.trim t) in
          if
            List.mem t
              [ "application/ld+json"; "application/json"; "importmap"; "speculationrules" ]
          then
            match Json.of_string (Dom.raw d i) with
            | Ok _ -> ()
            | Error e ->
                Ctx.report c json ~el:i
                  (Printf.sprintf "The %s script is not valid JSON: %s." t e)
                  ~fix:"Write strict JSON: double quotes, no comments, no trailing commas.")
      | None -> ())

(* ── html.reason ── *)

let words s =
  List.length (List.filter (fun w -> w <> "") (String.split_on_char ' ' (Text.squash s)))

let reason_check =
  Check.each "html.reason" ~media:Check.Both [ reason ] (fun c i ->
      let d = Ctx.dom c in
      match Dom.attr d i "data-reason" with
      | None -> ()
      | Some r ->
          let r = String.trim r in
          let ellipsis = Text.contains r "..." || Text.contains r "\xe2\x80\xa6" in
          let standin =
            Option.is_some (Lfm_lang.Placeholder.find ~names:false r)
            || List.exists
                 (fun w -> Utf8.has_word (String.lowercase_ascii r) (String.lowercase_ascii w))
                 Lfm_lang.Placeholder.unfinished
          in
          if r = "" || words r < 3 || ellipsis || standin then
            Ctx.report c reason ~el:i
              (Printf.sprintf "data-reason=%s gives no reason%s." (Text.quote r)
                 (if r = "" then ", and exempts nothing" else ""))
              ~fix:
                "Say why this subject needs it and cite the research ID or concept section, for \
                 example data-reason=\"V012: the buyers' own term\"; or remove the exemption.")

let checks =
  [
    doctype_check;
    encoding_check;
    content_check;
    ids_check;
    references_check;
    json_check;
    reason_check;
  ]

(* ── Tests: real pages through the real parser ── *)

let%fixture found s = Probe.found checks s
let%fixture clean s = found s = []
let%fixture ids_of s = List.map fst (found s)

let%fixture says s rule part =
  List.exists (fun (r, m) -> r = rule && Text.contains m part) (found s)

let%fixture head =
  {|<!doctype html><html lang="en"><head><meta charset="utf-8"><title>T</title></head><body>|}

let%test "a well-formed page reports nothing" =
  clean
    (head
   ^ {|<main><h1 id="top">T</h1><p>a <b>b</b></p><ul><li>x</li><template><li>t</li></template></ul>
<table><caption>c</caption><thead><tr><th id="h">h</th></tr></thead><tbody><tr><td headers="h">1</td></tr></tbody></table>
<label for="e">E</label><input id="e" list="l"><datalist id="l"></datalist><dl><div><dt>t</dt><dd>d</dd></div></dl>
<a href="/x"><span>link</span></a><button aria-describedby="top">b</button>
<svg viewBox="0 0 1 1"><a href="#"><title>t</title></a></svg>
<script type="application/ld+json">{"@context":"https://schema.org","a":[1,2]}</script>
<details><summary>s</summary><div>d</div></details></main></body></html>|}
    )

let%test "doctype: missing, legacy or repeated; the legacy-compat one is fine" =
  says "<meta charset=utf-8><p>x" "html.document" "no doctype"
  && says {|<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Strict//EN" "x"><meta charset=utf-8>|}
       "html.document" "legacy doctype"
  && clean {|<!DOCTYPE html SYSTEM "about:legacy-compat"><meta charset=utf-8>|}
  && clean "<!DOCTYPE HTML><meta charset=UTF-8>"

let%test "encoding: missing warns; another, a repeat or a late one is an error" =
  ids_of "<!doctype html><title>t</title>" = [ "html.charset" ]
  && says "<!doctype html><meta charset=latin1>" "html.document" "\"latin1\""
  && says "<!doctype html><meta charset=utf-8><meta charset=utf-8>" "html.document" "more than once"
  && says
       ("<!doctype html><title>" ^ String.make 1100 'x' ^ "</title><meta charset=utf-8>")
       "html.document" "first 1,024"
  && clean
       ("<!doctype html><!-- <meta charset=x> --><meta charset=\"utf-8\"><title>"
      ^ String.make 1100 'x' ^ "</title>")
  && clean {|<!doctype html><meta http-equiv="Content-Type" content="text/html; charset=UTF-8">|}
  && says {|<!doctype html><meta http-equiv="content-type" content="text/html; charset=koi8-r">|}
       "html.document" "koi8-r"
  && ids_of "<!doctype html><template><meta charset=utf-8></template>" = [ "html.charset" ]

let%test "content model: required parents, allowed children, stray text" =
  says (head ^ "<li>x</li>") "html.content-model" "<li> cannot sit inside <body>"
  && says (head ^ "<ul><div>x</div></ul>") "html.content-model"
       "<div> cannot be a direct child of <ul>"
  && says (head ^ "<ul>text<li>x</li></ul>") "html.content-model" "Text directly inside <ul>"
  && says (head ^ "<div><summary>s</summary></div>") "html.content-model" "belongs in <details>"
  && clean (head ^ "<template><li>t</li><td>c</td></template><ul><li>a</li></ul>")

let%test "content model: interactive content does not nest; blocks stay out of phrasing" =
  says
    (head ^ "<button><a href=/x>x</a></button>")
    "html.content-model" "<a> cannot be nested inside <button>"
  && says (head ^ "<a href=/a><button>b</button></a>") "html.content-model" "inside <a>"
  && says
       (head ^ "<label>a<label>b</label></label>")
       "html.content-model" "<label> cannot be nested"
  && says
       (head ^ "<span><div>x</div></span>")
       "html.content-model" "<div> is a block element and cannot sit inside <span>"
  && says (head ^ "<button><span><div>x</div></span></button>") "html.content-model" "inside <span>"
  && clean (head ^ "<a href=/a><div><span>block links are fine</span></div></a>")
  && clean (head ^ "<button><template><button>t</button></template></button>")
  && clean (head ^ "<a href=/a><svg><a href=/b></a></svg></a>")
  && clean (head ^ "<div tabindex=0><p>x</p></div>")

let%test "content model stays linear on deep nesting [budget 100ms: 20 000 levels, twice]" =
  let deep =
    head
    ^ String.concat "" (List.init 20_000 (fun _ -> "<span>"))
    ^ "<button>b</button><div>d</div>"
  in
  says deep "html.content-model" "<div> is a block element"
  && says deep "html.content-model" "<div> is a block element"

let%test "ids: empty, spaced or repeated; templates are their own world" =
  says (head ^ "<p id=a></p><p id=a></p>") "html.ids" "\"a\" is used more than once"
  && says (head ^ "<p id=\"a b\"></p>") "html.ids" "contains spaces"
  && says (head ^ "<p id=\"\"></p>") "html.ids" "empty"
  && clean (head ^ "<p id=a></p><template><p id=a></p></template>")

let%test "references: every named id exists; single and list attributes read as they should" =
  says (head ^ "<label for=nope>x</label>") "html.references" "for names the id \"nope\""
  && says (head ^ "<p aria-describedby=\"a b\" id=a></p>") "html.references" "\"b\""
  && clean (head ^ "<p aria-describedby=\" a  b \" id=a></p><i id=b></i>")
  && says (head ^ "<button popovertarget=m>m</button>") "html.references" "popovertarget"
  && clean (head ^ "<div for=x form=y></div>")
  && says (head ^ "<svg><rect aria-labelledby=z /></svg>") "html.references" "aria-labelledby"
  && says
       (head ^ "<template><i id=t></i></template><b aria-controls=t></b>")
       "html.references" "\"t\""

let%test "embedded JSON parses, in every JSON script type; other scripts are not JSON" =
  says
    (head ^ {|<script type="application/ld+json">{"a":1,}</script>|})
    "html.json" "not valid JSON"
  && says (head ^ {|<script type="importmap">{imports:{}}</script>|}) "html.json" "importmap"
  && clean
       (head
      ^ {|<script type="speculationrules">{"prerender":[]}</script><script>var a = {b:1,};</script>|}
       )

let%test "html.reason: a reason in words passes; an ellipsis, TODO or a word or two does not" =
  clean (head ^ {|<main><h1 data-reason="V012: the buyers' own term">T</h1></main>|})
  && says (head ^ {|<main><h1 data-reason="...">T</h1></main>|}) "html.reason" "gives no reason"
  && says
       (head ^ {|<main><h1 data-reason="TODO explain this later">T</h1></main>|})
       "html.reason" "gives no reason"
  && says (head ^ {|<main><h1 data-reason="brand">T</h1></main>|}) "html.reason" "gives no reason"
