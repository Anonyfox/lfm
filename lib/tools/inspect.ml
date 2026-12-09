(* lfm tools inspect (rewrite/tools.md): DevTools for agents. Where elements are at each width,
   whether they show on the first screen, what they compute to, their contrast and how assistive
   technology announces them; without a selector, what the first screen shows. Read from the same
   model lfm check judges with, so an answer here explains a finding there. *)
open Lfm_base
module F = Lfm_compile.Foreign
module S = Lfm_check.Styles
module Fr = Lfm_check.Frames
module L = Lfm_check.Layout_rules
module A = Lfm_check.A11y
module Dom = Lfm_check.Dom
module Ctx = Lfm_check.Ctx
module C = Lfm_palette.Color

type width = Phone | Tablet | Desktop

let width_name = function Phone -> "phone" | Tablet -> "tablet" | Desktop -> "desktop"

let variant w =
  S.Screen
    {
      viewport = (match w with Phone -> S.Phone | Tablet -> S.Tablet | Desktop -> S.Desktop);
      dark = false;
    }

(* The style model's own index of each width in light. *)
let index = function Phone -> 0 | Tablet -> 1 | Desktop -> 2

let screen w =
  let x, y = S.size (variant w) in
  Printf.sprintf "%s %d×%d" (width_name w) x y

(* "phone,desktop": the widths lfm's model lays the page out at, each once, in the order given. *)
let parse_widths spec =
  List.fold_left
    (fun acc part ->
      match acc with
      | Error _ -> acc
      | Ok l -> (
          let w =
            match String.lowercase_ascii (String.trim part) with
            | "phone" | "mobile" -> Ok Phone
            | "tablet" -> Ok Tablet
            | "desktop" -> Ok Desktop
            | p ->
                Error
                  (Printf.sprintf
                     "%s is not one of phone, tablet or desktop, the widths lfm lays pages out at \
                      (pixels are for lfm tools shot)."
                     (Text.quote p))
          in
          match w with
          | Ok w when List.mem w l -> Ok l
          | Ok w -> Ok (l @ [ w ])
          | Error e -> Error e))
    (Ok [])
    (List.filter (fun p -> String.trim p <> "") (String.split_on_char ',' spec))

(* ── How an element is described ── *)

let clip n s = if Utf8.length s > n then Utf8.sub s 0 (n - 1) ^ "…" else s
let hex v = match C.parse v with [ c ] when c.alpha >= 1. -> C.to_hex c | _ -> v

(* The role and accessible name, as a screen reader announces them: link "Get the guide". *)
let announced c i =
  let d = Ctx.dom c in
  let role =
    match A.exposed_role c i with
    | "heading" -> (
        match Dom.name d i with
        | ("h1" | "h2" | "h3" | "h4" | "h5" | "h6") as h -> "heading level " ^ String.sub h 1 1
        | _ -> "heading")
    | r -> r
  in
  let name = Text.squash (A.accessible_name c i) in
  match (role, name) with
  | "", "" -> ""
  | r, "" when A.needs_name (A.exposed_role c i) -> r ^ " without a name"
  | r, "" -> r
  | "", n -> Text.quote (clip 60 n)
  | r, n -> r ^ " " ^ Text.quote (clip 60 n)

(* Whole pixels, as DevTools shows them; never "-0". *)
let px f = Printf.sprintf "%.0f" (if Float.abs f < 0.5 then 0. else f)

(* The width's name in a column of its own, counted in characters ("×" is two bytes). *)
let column = 18

let label w =
  let s = screen w in
  "  " ^ s ^ String.make (max 1 (column - Utf8.length s)) ' '

let box_text (x, y, w, h) = Printf.sprintf "%s,%s %s×%s" (px x) (px y) (px w) (px h)

(* The outermost element around [i] (itself included) without a box, and why it has none. *)
let hider c v i =
  let d = Ctx.dom c in
  let rec up k =
    let p = Dom.parent d k in
    if p >= 0 && not (S.rendered c v p) then up p else k
  in
  let h = up i in
  let why =
    if Dom.in_template d h then "is inside a <template>"
    else if Dom.has d h "hidden" then "has the hidden attribute"
    else "has display: none"
  in
  if h = i then "it " ^ why else Dom.label d h ^ " " ^ why

(* Where the element is relative to the first screen, in a phrase. *)
let place m c v i =
  let d = Ctx.dom c in
  let vw, vh = Fr.viewport m in
  let ((x, y, w, h) as b) = S.box c v i in
  match Fr.gap m i with
  | Some g when g.geometry ->
      Printf.sprintf "in an area lfm cannot lay out exactly yet (%s): its box is unverified"
        g.feature
  | _ ->
      if Fr.alpha m i < 0.5 then
        Printf.sprintf "faded: it shows at opacity %.2f with its ancestors" (Fr.alpha m i)
      else if S.get c v i S.Visibility <> "visible" then
        "invisible: visibility: " ^ S.get c v i S.Visibility
      else if Dom.closed d i then "inside a closed <details> or <dialog>"
      else if w <= 2. || h <= 2. then "no visible size"
      else if Fr.visible m i b = None then
        "clipped away: an ancestor hides its overflow there, or a clip-path hides it"
      else if x >= vw then Printf.sprintf "right of the screen, %s px past its edge" (px (x -. vw))
      else if x +. w <= 0. then "left of the screen"
      else if y +. h <= 0. then "above the page's top"
      else if y >= vh then
        Printf.sprintf "below the first screen, %s px under its bottom edge" (px (y -. vh))
      else if y +. h > vh then
        Printf.sprintf "on the first screen, cut by its bottom edge: %s of %s px show"
          (px (vh -. y))
          (px h)
      else if x +. w > vw +. 1. then
        Printf.sprintf "on the first screen, running %s px past its right edge" (px (x +. w -. vw))
      else "on the first screen"

(* lfm's key computed values, in the order a reader looks for them; what is the default is left
   out. *)
let key_values c v i =
  let get p = S.get c v i p in
  let position = get S.Position in
  let offsets =
    if position = "static" then []
    else
      List.filter_map
        (fun (n, p) -> match get p with "auto" | "" -> None | x -> Some (n ^ " " ^ x))
        [ ("top", S.Top); ("bottom", S.Bottom) ]
  in
  let colour =
    let bg = get S.Background_color in
    let bg =
      match C.parse bg with [ c ] when c.alpha = 0. -> [] | _ -> [ "background " ^ hex bg ]
    in
    let img =
      match get S.Background_image with
      | "none" | "" -> []
      | b -> [ "background-image " ^ clip 60 b ]
    in
    [ String.concat " · " (("color " ^ hex (get S.Color)) :: (bg @ img)) ]
  in
  let first =
    [ "display " ^ get S.Display; "position " ^ position ]
    @ offsets
    @ (if position = "static" then [] else [ "z-index " ^ get S.Z_index ])
    @ match get S.Opacity with "1" -> [] | o -> [ "opacity " ^ o ]
  in
  [
    String.concat " · " first;
    List.hd colour;
    Printf.sprintf "font %s %s %s"
      (clip 60 (get S.Font_family))
      (get S.Font_size) (get S.Font_weight);
  ]

(* The properties --props named, from the model's own rows past lfm's. *)
let asked_values (styles : Lfm_native.Style.doc option) w i =
  match styles with
  | None -> []
  | Some doc ->
      let names = Lfm_native.Style.props doc in
      let base = List.length S.names in
      [
        String.concat " · "
          (List.init
             (Array.length names - base)
             (fun k ->
               names.(base + k) ^ " " ^ Lfm_native.Style.value doc ~variant:(index w) i (base + k)));
      ]

(* Its text's contrast where it shows at this width: its own runs, else the lowest of the text
   inside it. *)
let contrast c v i =
  let d = Ctx.dom c in
  let rec lowest k best =
    if k > Dom.last d i then best
    else
      let best =
        match (L.contrast_of c k v, best) with
        | Some (x : L.contrast), Some (b : L.contrast) when b.ratio <= x.ratio -> best
        | Some x, _ -> Some x
        | None, _ -> best
      in
      lowest (k + 1) best
  in
  lowest i None

let contrast_text (x : L.contrast) =
  Printf.sprintf "contrast %.2f:1 (%s), needs %.1f:1%s"
    (Float.of_int (truncate (x.ratio *. 100.)) /. 100.)
    (x.said ()) x.need
    (if x.ratio < x.need -. 0.005 then ": too low, layout.contrast reports it" else "")

(* ── When nothing matches: the classes and ids nearest to what was written ── *)

let nearest d sel =
  let words =
    let b = Buffer.create 16 and out = ref [] in
    let flush () =
      if Buffer.length b > 0 then out := Buffer.contents b :: !out;
      Buffer.clear b
    in
    String.iter
      (fun ch ->
        match ch with
        | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '_' -> Buffer.add_char b ch
        | _ -> flush ())
      sel;
    flush ();
    List.rev_map String.lowercase_ascii !out |> List.filter (fun w -> String.length w >= 2)
  in
  let known = Hashtbl.create 64 in
  for i = 0 to Dom.length d - 1 do
    List.iter
      (fun cls -> Hashtbl.replace known ("." ^ cls) ())
      (Lfm_html.Html.Attr.tokens (Dom.attrs d i) "class");
    match Dom.attr d i "id" with
    | Some id when id <> "" -> Hashtbl.replace known ("#" ^ id) ()
    | _ -> ()
  done;
  let names = Hashtbl.fold (fun k () acc -> k :: acc) known [] |> List.sort compare in
  let bare n = String.lowercase_ascii (String.sub n 1 (String.length n - 1)) in
  let near =
    List.filter
      (fun n ->
        let b = bare n in
        List.exists
          (fun w ->
            Text.contains b w
            || (String.length b >= 3 && Text.contains w b)
            || Fuzzy.closest w [ b ] <> None)
          words)
      names
  in
  List.filteri (fun k _ -> k < 5) near

(* ── The run ── *)

let shown_at = 5
let listed_at = 15

let run ~par ?origin ?base ?(widths = [ Phone; Tablet; Desktop ]) ?(props = []) ?select input =
  let t0 = Unix.gettimeofday () in
  let fail ds next = Tool.failed "tools inspect" ds ~next in
  let elapsed () = (Unix.gettimeofday () -. t0) *. 1000. in
  match Input.pages ?origin ?base input with
  | Error ds -> fail ds "give lfm tools inspect a page, a URL or -"
  | Ok (site, _) when List.length site.pages <> 1 ->
      fail
        [
          Rule.report Tool_rules.input
            (Printf.sprintf "%s holds %d pages, and inspect reads one." input
               (List.length site.pages))
            ~fix:"Name one page: its .html file or its URL.";
        ]
        "name one page"
  | Ok (site, _) -> (
      let read, pages, _ = F.read ~par ?select ~props site in
      (* Markup the browser repairs is lfm check's to report; here it only explains a layout. *)
      let repaired, read =
        List.partition (fun (f : Diagnostic.t) -> Rule_id.to_string f.rule = "html.syntax") read
      in
      let notes =
        List.map
          (fun (f : Diagnostic.t) ->
            let m = f.message in
            let m =
              if String.ends_with ~suffix:"." m then String.sub m 0 (String.length m - 1) else m
            in
            String.uncapitalize_ascii m ^ " (lfm check reports it)")
          repaired
      in
      match pages with
      | [] -> fail read "give lfm tools inspect a page it can read"
      | page :: _ when page.styles = None -> fail read "report it to lfm with the page"
      | page :: _ -> (
          let c = Ctx.make page in
          let d = Ctx.dom c in
          let styles = page.styles in
          let models = List.map (fun w -> (w, Fr.make c (variant w))) widths in
          let glyphs = match styles with Some doc -> Lfm_native.Style.glyphs doc | None -> [] in
          (* What scripts change, which these boxes (the page as served) do not show. *)
          let notes =
            notes
            @
            match S.script c with
            | Some s when fst s.off <> fst s.on || snd s.off <> snd s.on ->
                [
                  Printf.sprintf
                    "its scripts change what renders (%d words before they run, %d after): these \
                     are the page as served"
                    (fst s.off) (fst s.on);
                ]
            | _ -> []
          in
          let at = String.concat ", " (List.map width_name widths) in
          match select with
          | Some sel -> (
              match Option.bind styles Lfm_native.Style.selected with
              | Some (Error _) ->
                  Tool.make
                    (Report.make "tools inspect"
                       ~headline:(Text.quote sel ^ " is not a selector")
                       ~findings:
                         (read
                         @ [
                             Rule.report Tool_rules.inspect
                               (Printf.sprintf "%s is not a selector browsers read."
                                  (Text.quote sel))
                               ~fix:
                                 "Write a CSS selector such as h1, .cta, #signup or main > \
                                  p:first-of-type, quoted for the shell.";
                           ])
                       ~next:"run it again with a valid selector")
              | None | Some (Ok []) ->
                  let near = nearest d sel in
                  Tool.make
                    (Report.make "tools inspect"
                       ~headline:(Text.quote sel ^ " matches nothing")
                       ~findings:
                         (read
                         @ [
                             Rule.report Tool_rules.inspect
                               (Printf.sprintf "No element of %s matches %s." page.file
                                  (Text.quote sel))
                               ~fix:
                                 (match near with
                                 | [] ->
                                     "Check the selector against the page's markup; lfm tools \
                                      inspect without a selector lists what the first screen \
                                      shows."
                                 | l -> "The page has " ^ String.concat ", " l ^ ".");
                           ])
                       ~data:[ ("selector", `String sel); ("matches", `Int 0) ]
                       ~next:
                         (match near with
                         | n :: _ ->
                             Printf.sprintf "lfm tools inspect %s %s" (Text.shell input)
                               (Text.shell n)
                         | [] -> "run it again with a selector the page has"))
              | Some (Ok matched) ->
                  let total = List.length matched in
                  let one i =
                    let head =
                      match announced c i with
                      | "" -> Dom.label d i
                      | a -> Dom.label d i ^ " · " ^ a
                    in
                    let per =
                      List.map
                        (fun (w, m) ->
                          let v = variant w in
                          if not (S.rendered c v i) then
                            ( [ label w ^ "not rendered: " ^ hider c v i ],
                              `Assoc
                                [
                                  ("width", `String (width_name w));
                                  ("rendered", `Bool false);
                                  ("why", `String (hider c v i));
                                ] )
                          else
                            let b = S.box c v i in
                            let x, y, bw, bh = b in
                            let where = place m c v i in
                            let values =
                              if props = [] then key_values c v i else asked_values styles w i
                            in
                            let ct = contrast c v i in
                            let missing =
                              List.filter_map
                                (fun (g : Lfm_native.Style.glyph) ->
                                  if g.el >= i && g.el <= Dom.last d i then
                                    Some
                                      (Printf.sprintf "%s has no glyph for %s: %s draws them"
                                         (Text.quote g.first) g.chars
                                         (if g.drawn = "" then "lfm's fallback font"
                                          else Text.quote g.drawn))
                                  else None)
                                glyphs
                            in
                            let pad = String.make (column + 2) ' ' in
                            ( Printf.sprintf "%s%s · %s" (label w) (box_text b) where
                              :: List.map
                                   (fun l -> pad ^ l)
                                   (values
                                   @ (match (ct, Fr.gap m i) with
                                     | Some x, _ -> [ contrast_text x ]
                                     | None, Some g when not g.geometry ->
                                         [
                                           Printf.sprintf
                                             "in an area lfm cannot paint exactly yet (%s): its \
                                              contrast is not judged"
                                             g.feature;
                                         ]
                                     | None, _ -> [])
                                   @ missing),
                              `Assoc
                                ([
                                   ("width", `String (width_name w));
                                   ("rendered", `Bool true);
                                   ("box", `List [ `Float x; `Float y; `Float bw; `Float bh ]);
                                   ("firstScreen", `Bool (L.on_first_screen m c v i));
                                   ("where", `String where);
                                   ("values", `List (List.map (fun s -> `String s) values));
                                 ]
                                @ (match ct with
                                  | Some x ->
                                      [
                                        ( "contrast",
                                          `Assoc
                                            [
                                              ("ratio", `Float x.ratio);
                                              ("need", `Float x.need);
                                              ("colors", `String (x.said ()));
                                            ] );
                                      ]
                                  | None -> [])
                                @
                                if missing = [] then []
                                else [ ("glyphs", `List (List.map (fun s -> `String s) missing)) ])
                            ))
                        models
                    in
                    ( head :: List.concat_map fst per,
                      `Assoc
                        [
                          ("element", `String (Dom.label d i));
                          ("role", `String (A.exposed_role c i));
                          ("name", `String (Text.squash (A.accessible_name c i)));
                          ("at", `List (List.map snd per));
                        ] )
                  in
                  let shown = List.filteri (fun k _ -> k < shown_at) matched |> List.map one in
                  let body =
                    List.concat_map fst shown
                    @ (if total > shown_at then
                         [
                           Printf.sprintf
                             "and %d more: narrow the selector (a parent, :nth-of-type) to see them"
                             (total - shown_at);
                         ]
                       else [])
                    @ notes
                  in
                  Tool.make ~body
                    (Report.make "tools inspect"
                       ~headline:
                         (Printf.sprintf "%s matches %d element%s · %s · %.0f ms" (Text.quote sel)
                            total
                            (if total = 1 then "" else "s")
                            at (elapsed ()))
                       ~findings:read
                       ~data:
                         [
                           ("selector", `String sel);
                           ("matches", `Int total);
                           ("elements", `List (List.map snd shown));
                         ]
                       ~next:"change the page and run it again to see the effect"))
          | None ->
              (* What the first screen shows at each width: headings, ways to act and images, each
                 once (an image or heading inside a listed link is the link's), and whether the
                 page scrolls sideways. *)
              let per =
                List.map
                  (fun (w, m) ->
                    let v = variant w in
                    let unseen i = Lfm_check.Readable.never_shown (Dom.name d i) (Dom.attrs d i) in
                    let items = ref [] and inside = ref (-1) in
                    for i = 0 to Dom.length d - 1 do
                      let kind =
                        match Dom.name d i with
                        | "h1" | "h2" | "h3" | "h4" | "h5" | "h6" -> true
                        | "img" | "video" -> true
                        | "svg" ->
                            let _, _, bw, bh = S.box c v i in
                            bw >= 48. && bh >= 48.
                        | _ -> L.control d i
                      in
                      (* An unverified box is listed only where it stands, never assumed shown. *)
                      let shows () =
                        match Fr.gap m i with
                        | Some g when g.geometry ->
                            let vw, vh = Fr.viewport m in
                            let x, y, bw, bh = S.box c v i in
                            x < vw && x +. bw > 0. && y < vh && y +. bh > 0. && L.legible m c v i
                        | _ -> L.on_first_screen m c v i
                      in
                      if kind && i > !inside && S.rendered c v i && (not (unseen i)) && shows ()
                      then begin
                        items := i :: !items;
                        if L.control d i then inside := Dom.last d i
                      end
                    done;
                    let items = List.rev !items in
                    let heading = List.exists (fun i -> Dom.name d i = "h1") items
                    and action = List.exists (L.control d) items in
                    let width, culprits = L.wide c v in
                    let line i =
                      Printf.sprintf "  %s%s · %s%s" (Dom.label d i)
                        (match announced c i with "" -> "" | a -> " " ^ a)
                        (box_text (S.box c v i))
                        (match Fr.gap m i with
                        | Some g when g.geometry -> " (unverified: " ^ g.feature ^ ")"
                        | _ -> "")
                    in
                    let lines =
                      (screen w ^ ", the first screen:")
                      :: List.map line (List.filteri (fun k _ -> k < listed_at) items)
                      @ (if List.length items > listed_at then
                           [ Printf.sprintf "  and %d more" (List.length items - listed_at) ]
                         else [])
                      @ (if heading then [] else [ "  no h1 shows: layout.first-screen reports it" ])
                      @ (if action then []
                         else [ "  no link, button or field shows: layout.first-screen reports it" ])
                      @
                      match culprits with
                      | [] -> []
                      | (i, a, b) :: _ ->
                          [
                            Printf.sprintf "  scrolls sideways: %s px wide, widest %s (%s to %s px)"
                              (px width) (Dom.label d i) (px a) (px b);
                          ]
                    in
                    ( lines,
                      `Assoc
                        [
                          ("width", `String (width_name w));
                          ( "shows",
                            `List
                              (List.map
                                 (fun i ->
                                   let x, y, bw, bh = S.box c v i in
                                   `Assoc
                                     [
                                       ("element", `String (Dom.label d i));
                                       ("role", `String (A.exposed_role c i));
                                       ("name", `String (Text.squash (A.accessible_name c i)));
                                       ("box", `List [ `Float x; `Float y; `Float bw; `Float bh ]);
                                     ])
                                 items) );
                          ("h1", `Bool heading);
                          ("action", `Bool action);
                          ("pageWidth", `Float width);
                        ] ))
                  models
              in
              Tool.make
                ~body:(List.concat_map fst per @ notes)
                (Report.make "tools inspect"
                   ~headline:(Printf.sprintf "the first screen · %s · %.0f ms" at (elapsed ()))
                   ~findings:read
                   ~data:[ ("firstScreens", `List (List.map snd per)) ]
                   ~next:
                     (Printf.sprintf "inspect one element: lfm tools inspect %s '<selector>'"
                        (Text.shell input)))))

(* ── Tests: a page on disk, read as the command reads it ── *)

let%fixture inspect ?props ?select ?widths html =
  Lfm_testkit.with_temp_dir "lfm-tools-inspect" (fun dir ->
      let f = Filename.concat dir "page.html" in
      Out_channel.with_open_bin f (fun oc -> output_string oc html);
      run ~par:Lfm_par.sequential ?props ?select ?widths f)

let%fixture page =
  "<!doctype html><html lang=en><head><title>t</title><style>body{margin:0;font:16px/1.5 \
   sans-serif}.hero{height:700px;background:#123456;color:#fff}.cta{display:inline-block;padding:12px;background:#c2410c;color:#fff}.faint{color:#999}@media \
   (max-width:500px){.cta{display:none}}</style></head><body><header class=hero><h1>Bake bread at \
   home</h1><p class=faint>Grey on navy</p></header><main><a class=cta href=/buy>Get the \
   guide</a><p class=faint>Grey on white</p></main></body></html>"

let%test
    "a selector at each width: where it is, why it is not rendered, its values and contrast, its \
     role and name" =
  let t = inspect ~select:".cta" page in
  let body = String.concat "\n" t.body in
  Text.contains body "<a.cta> · link \"Get the guide\""
  && Text.contains body "  phone 390×844     not rendered: it has display: none"
  && Text.contains body
       "  tablet 768×1024   0,721 121×48 · on the first screen\n                    display"
  && Text.contains body "tablet 768×1024"
  && Text.contains body "display inline-block · position static"
  && Text.contains body "color #ffffff · background #c2410c"
  && Text.contains body "contrast 5.1" && t.report.findings = []

let%test "contrast too low is said, with the colours; the first screen at a width" =
  let t = inspect ~select:"p.faint" ~widths:[ Desktop ] page in
  let body = String.concat "\n" t.body in
  Text.contains body "on the first screen"
  && Text.contains body "too low, layout.contrast reports it"
  && Text.contains body "on #123456"

let%test "--props: any property, shorthands expanded" =
  let t = inspect ~select:"h1" ~props:[ "margin"; "line-height" ] ~widths:[ Phone ] page in
  let body = String.concat "\n" t.body in
  Text.contains body
    "margin-top 21.44px · margin-right 0px · margin-bottom 21.44px · margin-left 0px · line-height \
     48px"

let%test "no match names the nearest classes; an invalid selector says so" =
  let none = inspect ~select:".cta-button" page in
  let bad = inspect ~select:"p[" page in
  (match none.report.findings with
    | [ f ] ->
        Text.contains f.fix ".cta" && String.ends_with ~suffix:"/page.html .cta" none.report.next
    | _ -> false)
  &&
  match bad.report.findings with
  | [ f ] -> Text.contains f.message "is not a selector browsers read"
  | _ -> false

let%test "without a selector: the first screen's headings, ways to act and images; no action said" =
  let t = inspect ~widths:[ Phone; Desktop ] page in
  let body = String.concat "\n" t.body in
  Text.contains body
    "phone 390×844, the first screen:\n  <h1> heading level 1 \"Bake bread at home\""
  && Text.contains body "no link, button or field shows"
  && Text.contains body "desktop 1440×900, the first screen:"
  && Text.contains body "<a.cta> link \"Get the guide\""

let%test "an area lfm cannot paint yet is named, its contrast not judged" =
  let t =
    inspect ~select:"a" ~widths:[ Phone ]
      "<!doctype html><html lang=en><title>t</title><p><a href=/ \
       style=\"background:linear-gradient(#fd3,#fd3)\">Donate today</a>"
  in
  Text.contains (String.concat "\n" t.body)
    "in an area lfm cannot paint exactly yet (a background image on inline text): its contrast is \
     not judged"

let%test
    "the first screen: a link without a name says so; an unverified box is listed only where it \
     stands" =
  let t =
    inspect ~widths:[ Phone ]
      "<!doctype html><html lang=en><title>t</title><body style=margin:0><h1>Title</h1><a \
       href=/x><svg width=60 height=20></svg></a><div \
       style=\"display:grid;grid-template-rows:subgrid\"><h2>Near</h2></div><div \
       style=\"height:3000px\"></div><div \
       style=\"display:grid;grid-template-rows:subgrid\"><h2>Far</h2></div>"
  in
  let body = String.concat "\n" t.body in
  Text.contains body "<a> link without a name"
  && Text.contains body "\"Near\""
  && Text.contains body "(unverified: subgrid)"
  && not (Text.contains body "\"Far\"")

let%test "widths by name only, each once" =
  parse_widths "phone, Desktop,phone" = Ok [ Phone; Desktop ]
  && match parse_widths "1280" with Error e -> Text.contains e "lfm tools shot" | Ok _ -> false
