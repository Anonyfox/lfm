(* The layout family (6.5, tier 2): what the laid-out page shows at each screen size without
   scripts, read from the boxes Blitz computes. Each rule judges the light screens: phone, tablet
   and desktop. *)
open Lfm_base

let overflow =
  Rule.define "layout.overflow" ~severity:Severity.Warning
    "The page never scrolls sideways, at any screen size."
    ~help:
      "Warns when, laid out at 390, 768 or 1440 px wide, an element reaches past the right edge of \
       the screen, so the page scrolls sideways; it names the widest elements. Content inside an \
       element that clips or scrolls (overflow other than visible) and fixed layers do not count, \
       as in browsers. A page that scrolls sideways on a phone feels broken and hides its edge. \
       Let the named element wrap, shrink or scroll inside itself."

let first_screen =
  Rule.define "layout.first-screen" ~severity:Severity.Warning
    "The first screen shows the main heading and a way to act, at every screen size."
    ~help:
      "Warns when, before any scrolling at 390, 768 or 1440 px wide, no h1 is legible (on screen, \
       more than 2 px in each direction, at 50 % opacity or more), or no link, button, field or \
       summary is. Visitors decide on the first screen whether the page is for them and what to \
       do; one that shows neither what the page offers nor a way to act loses them. Let the h1 and \
       the first action appear, readable, before any scrolling."

let small_text =
  Rule.define "layout.small-text" ~severity:Severity.Warning "Text renders at 9 px or more."
    ~help:
      "Warns for legible text (at least two characters, on a box larger than 2 px, at 50 % opacity \
       or more) whose font size renders under 9 CSS px at any screen size, SVG text scaled with \
       its drawing included. Nobody reads it without zooming. Set text at 9 px or more where it \
       renders; small print reads well from 12 px."

let rules = [ overflow; first_screen; small_text ]

(* What a finding says when the first screen lacks a heading: other checks that explain the cause
   (a heading that starts hidden, a page that is only a script's shell) match on it. *)
let no_heading = "The first screen shows no legible main heading"
let no_action = "The first screen offers no link, button or field"

let first_screen_says prefix (d : Diagnostic.t) =
  Rule_id.to_string d.rule = "layout.first-screen" && String.starts_with ~prefix d.message

let headless = first_screen_says no_heading
let blank_first_screen d = headless d || first_screen_says no_action d
let t_h1 = Tag.v "h1"
let t_a = Tag.v "a"
let t_button = Tag.v "button"
let t_input = Tag.v "input"
let t_select = Tag.v "select"
let t_textarea = Tag.v "textarea"
let t_summary = Tag.v "summary"
let t_html = Tag.v "html"
let t_body = Tag.v "body"
let screens = List.filter (fun v -> not (Styles.dark v)) Styles.all

let screen_name v =
  let w, h = Styles.size v in
  Printf.sprintf "%d×%d" w h

let names vs = String.concat " and " (List.map screen_name vs)

(* Each element's opacity as it shows: its own times every ancestor's, 0 where it has no box. *)
let alphas c v =
  let d = Ctx.dom c in
  let n = Dom.length d in
  let a = Array.make n 0. in
  for i = 0 to n - 1 do
    if Styles.rendered c v i && not (Dom.in_template d i) then
      let own = Option.value ~default:1. (float_of_string_opt (Styles.get c v i Styles.Opacity)) in
      let p = Dom.parent d i in
      a.(i) <- (if p < 0 then own else own *. a.(p))
  done;
  a

(* An element a visitor reads: shown at half opacity or more, visible, not inside a closed dialog
   or details. *)
let legible c v alpha i =
  alpha.(i) >= 0.5
  && Styles.get c v i Styles.Visibility = "visible"
  && not (Dom.closed (Ctx.dom c) i)

(* ── layout.overflow ── *)

(* How wide the page lays out, and its outermost elements past the screen's right edge: x and
   right edge of each, widest first. Fixed layers and everything inside an element that clips its
   overflow are left out, as browsers leave them out of what scrolls. *)
let wide c v =
  let d = Ctx.dom c in
  let n = Dom.length d in
  let vw = float_of_int (fst (Styles.size v)) in
  let clips i = Styles.get c v i Styles.Overflow_x <> "visible" in
  let viewport_clips =
    let rec go i = i < n && (((Dom.is d i t_html || Dom.is d i t_body) && clips i) || go (i + 1)) in
    go 0
  in
  if viewport_clips then (vw, [])
  else begin
    let width = ref vw and culprits = ref [] in
    let i = ref 0 and inside_culprit = ref (-1) in
    while !i < n do
      let k = !i in
      if (not (Styles.rendered c v k)) || Styles.get c v k Styles.Position = "fixed" then
        i := Dom.last d k + 1
      else begin
        let x, _, w, _ = Styles.box c v k in
        let right = x +. w in
        if w > 0. then begin
          if right > !width then width := right;
          if right > vw +. 1. && k > !inside_culprit then begin
            culprits := (k, x, right) :: !culprits;
            inside_culprit := Dom.last d k
          end
        end;
        i := if clips k then Dom.last d k + 1 else k + 1
      end
    done;
    (!width, List.sort (fun (_, _, a) (_, _, b) -> compare b a) !culprits)
  end

let overflow_check =
  Check.page "layout.overflow" [ overflow ] (fun c ->
      if Styles.available c then
        let d = Ctx.dom c in
        let over =
          List.filter_map
            (fun v ->
              let width, culprits = wide c v in
              if culprits = [] then None else Some (v, width, culprits))
            screens
        in
        match over with
        | [] -> ()
        | (v, width, culprits) :: others ->
            let widest =
              List.filteri (fun k _ -> k < 3) culprits
              |> List.map (fun (i, x, r) ->
                  Printf.sprintf "%s (%.0f to %.0f px)" (Dom.label d i) x r)
            in
            let also =
              match others with
              | [] -> ""
              | l ->
                  " Also at "
                  ^ String.concat " and "
                      (List.map
                         (fun (v, w, _) -> Printf.sprintf "%s (%.0f px)" (screen_name v) w)
                         l)
                  ^ "."
            in
            let el, _, _ = List.hd culprits in
            Ctx.report c overflow ~el
              (Printf.sprintf "At %s the page scrolls sideways: %.0f px wide. Widest: %s.%s"
                 (screen_name v) width (String.concat ", " widest) also)
              ~fix:
                "Let the named element wrap, shrink or scroll inside itself (max-width: 100%, \
                 flex-wrap, overflow-x: auto on a table's container); content must reflow at phone \
                 width without scrolling sideways.")

(* ── layout.first-screen ── *)

let control d i =
  (Dom.is d i t_a && Dom.has d i "href")
  || Dom.is d i t_button || Dom.is d i t_select || Dom.is d i t_textarea || Dom.is d i t_summary
  || Dom.is d i t_input
     && not (String.lowercase_ascii (Option.value ~default:"" (Dom.attr d i "type")) = "hidden")
  || Dom.attr d i "role" = Some "button"
  || Dom.attr d i "tabindex" = Some "0"

let first_screen_check =
  Check.page "layout.first-screen" [ first_screen ] (fun c ->
      if Styles.available c then begin
        let d = Ctx.dom c in
        let n = Dom.length d in
        (* Without a rendered h1, seo.headings reports the missing heading. *)
        let has_h1 = ref false in
        for i = 0 to n - 1 do
          if Dom.is d i t_h1 && Styles.rendered c Styles.phone i then has_h1 := true
        done;
        let headless = ref [] and idle = ref [] and first_h1 = ref (-1) in
        List.iter
          (fun v ->
            let alpha = alphas c v in
            let vw, vh =
              let w, h = Styles.size v in
              (float_of_int w, float_of_int h)
            in
            let shown i =
              let x, y, w, h = Styles.box c v i in
              w > 2. && h > 2. && x < vw
              && x +. w > 0.
              && y < vh
              && y +. h > 0.
              && legible c v alpha i
            in
            let heading = ref false and action = ref false in
            for i = 0 to n - 1 do
              if (not !heading) && Dom.is d i t_h1 then begin
                if !first_h1 < 0 then first_h1 := i;
                if shown i then heading := true
              end;
              if (not !action) && control d i && shown i then action := true
            done;
            if !has_h1 && not !heading then headless := v :: !headless;
            if not !action then idle := v :: !idle)
          screens;
        if !headless <> [] then
          Ctx.report c first_screen ~el:!first_h1
            (Printf.sprintf "%s at %s." no_heading (names (List.rev !headless)))
            ~fix:
              "Let the h1 that says what the page offers appear, readable, before any scrolling at \
               every size: move it up, shrink what stands above it, or render it visible without \
               waiting for a script or an animation.";
        if !idle <> [] then
          Ctx.report c first_screen
            (Printf.sprintf "%s at %s." no_action (names (List.rev !idle)))
            ~fix:
              "Give the first screen a way to act: the tool's first input, the answer link or the \
               way to the offer."
      end)

(* ── layout.small-text ── *)

(* The text directly inside an element, unescaped. *)
let own_text d i =
  let b = Buffer.create 32 in
  let rec add = function
    | Lfm_html.Html.Text t -> Buffer.add_string b (Lfm_html.Html.unescape t)
    | Origin (_, l) -> List.iter add l
    | _ -> ()
  in
  List.iter add (Dom.children d i);
  Buffer.contents b

(* An SVG transform list's area scale: the product of its functions' determinants. A list that
   does not parse, or overflows, scales by 1, as browsers ignore it. *)
let transform_scale s =
  let fns = String.split_on_char ')' s in
  let det f =
    match String.split_on_char '(' f with
    | [ name; args ] -> (
        let nums =
          String.split_on_char ',' args
          |> List.concat_map (String.split_on_char ' ')
          |> List.filter_map (fun x -> float_of_string_opt (String.trim x))
        in
        match (String.trim name, nums) with
        | "scale", [ s ] -> Some (s *. s)
        | "scale", [ sx; sy ] -> Some (sx *. sy)
        | "matrix", [ a; b; c; d; _; _ ] -> Some ((a *. d) -. (b *. c))
        | ("translate" | "rotate" | "skewX" | "skewY"), _ -> Some 1.
        | _ -> None)
    | _ -> if String.trim f = "" then Some 1. else None
  in
  List.fold_left
    (fun acc f -> match (acc, det f) with Some a, Some x -> Some (a *. x) | _ -> None)
    (Some 1.) fns
  |> Option.fold ~none:1. ~some:(fun x ->
      let x = Float.abs x in
      if Float.is_finite x then x else 1.)

(* SVG elements whose content is never painted where it stands: names, descriptions, definitions
   and the resources other elements reference. *)
let unpainted =
  [ "title"; "desc"; "metadata"; "defs"; "symbol"; "clipPath"; "mask"; "pattern"; "marker";
    "linearGradient"; "radialGradient"; "filter"; "style"; "script" ]
[@@ocamlformat "disable"]

(* How much an SVG element's user units are scaled on screen: the outer svg's box over its viewBox,
   and every transform attribute between them. [None] outside SVG, inside an element that is never
   painted, or for an svg without a box. *)
let svg_scale c v i =
  let d = Ctx.dom c in
  let rec outer i area =
    if List.mem (Dom.name d i) unpainted then None
    else
      let p = Dom.parent d i in
      let area =
        match Dom.attr d i "transform" with Some t -> area *. transform_scale t | None -> area
      in
      if p >= 0 && Dom.foreign d p then outer p area else Some (i, area)
  in
  match if Dom.foreign d i then outer i 1. else None with
  | None -> None
  | Some (root, area) ->
      let _, _, w, h = Styles.box c v root in
      if w <= 2. || h <= 2. then None
      else
        let fit =
          match Dom.attr d root "viewBox" with
          | None -> 1.
          | Some vb -> (
              match
                String.split_on_char ' ' (String.map (function ',' -> ' ' | ch -> ch) vb)
                |> List.filter_map float_of_string_opt
              with
              | [ _; _; bw; bh ] when bw > 0. && bh > 0. ->
                  if Dom.attr d root "preserveAspectRatio" = Some "none" then
                    Float.sqrt (w /. bw *. (h /. bh))
                  else Float.min (w /. bw) (h /. bh)
              | _ -> 1.)
        in
        Some (fit *. Float.sqrt area)

let small_check =
  Check.page "layout.small-text" [ small_text ] (fun c ->
      if Styles.available c then begin
        let d = Ctx.dom c in
        let n = Dom.length d in
        (* Each element's smallest size under 9 px, and the screen it renders at. *)
        let small = Hashtbl.create 8 in
        List.iter
          (fun v ->
            let alpha = alphas c v in
            for i = 0 to n - 1 do
              let text = own_text d i in
              if
                String.length (String.trim text) >= 2
                && (not (Readable.never_shown (Dom.name d i) (Dom.attrs d i)))
                && legible c v alpha i
              then
                let scale =
                  if Dom.foreign d i then svg_scale c v i
                  else
                    let _, _, w, h = Styles.box c v i in
                    if w > 2. && h > 2. then Some 1. else None
                in
                match scale with
                | None -> ()
                | Some s -> (
                    let size = Value.px0 (Styles.get c v i Styles.Font_size) *. s in
                    if size > 0. && size < 9. then
                      match Hashtbl.find_opt small i with
                      | Some (s', _, _) when s' <= size -> ()
                      | _ -> Hashtbl.replace small i (size, v, Text.squash text))
            done)
          screens;
        let found = Hashtbl.fold (fun i x acc -> (i, x) :: acc) small [] |> List.sort compare in
        match found with
        | [] -> ()
        | (el, _) :: _ ->
            let shown =
              List.filteri (fun k _ -> k < 3) found
              |> List.map (fun (i, (size, v, text)) ->
                  let text = if String.length text > 30 then String.sub text 0 30 ^ "…" else text in
                  (* Cut, never rounded, to a tenth: 8.96 px reads 8.9, under the limit. *)
                  Printf.sprintf "%s (%S) at %.1f px on %s" (Dom.label d i) text
                    (Float.of_int (truncate (size *. 10.)) /. 10.)
                    (screen_name v))
            in
            let more =
              match List.length found - 3 with
              | k when k > 0 -> Printf.sprintf "; and %d more" k
              | _ -> ""
            in
            Ctx.report c small_text ~el
              (Printf.sprintf "Text renders under 9 px: %s%s." (String.concat "; " shown) more)
              ~fix:
                "Set text at 9 px or more where it renders, SVG labels scaled down with their \
                 drawing included; small print reads well from 12 px."
      end)

let checks = [ overflow_check; first_screen_check; small_check ]

(* ── Tests ── *)

let%fixture says s rule part = Probe.says ~styled:true checks s rule part
let%fixture quiet s rule = Probe.quiet ~styled:true checks s rule
let%fixture page body = "<!doctype html><html lang=en><body style=\"margin:0\">" ^ body

let%test "overflow: a wide element scrolls the page; clipped, fixed and wrapped ones do not" =
  says
    (page "<h1>T</h1><div class=hero style=\"width:500px\">x</div>")
    "layout.overflow"
    "At 390×844 the page scrolls sideways: 500 px wide. Widest: <div.hero> (0 to 500 px)."
  && says
       (page "<div style=\"width:2000px\">x</div>")
       "layout.overflow" "Also at 768×1024 (2000 px) and 1440×900 (2000 px)."
  && says
       (page "<div style=\"width:200px;transform:translateX(300px)\">moved</div>")
       "layout.overflow" "(300 to 500 px)"
  && quiet
       (page
          "<div style=\"overflow-x:auto\"><table style=\"width:900px\"><tr><td>x</table></div><div \
           style=\"position:fixed;right:0;width:300px;transform:translateX(100%)\">menu</div><p>a \
           long paragraph that simply wraps at every width it is given, as text does</p>")
       "layout.overflow"
  && quiet
       (page "<style>body{overflow-x:hidden}</style><div style=\"width:600px\">x</div>")
       "layout.overflow"

let%test "overflow: what browsers fit or hide does not count (Blitz and Taffy as browsers lay out)"
    =
  (* A flex container in a narrow column fits the column and wraps its label (Taffy's fit-content
     patch); a noscript holds its markup as text and is hidden, as with scripts on. *)
  quiet
    (page
       "<div style=\"display:flex;gap:20px\"><p style=\"flex:1;margin:0\">An answer that takes \
        most of the row</p><div \
        style=\"display:flex;flex-direction:column;align-items:flex-start\"><a href=/x \
        style=\"display:inline-flex;padding:14px 22px\">Request offers \
        today</a></div></div><noscript><table><tr><td>an_unbreakable_line_of_markup_wider_than_any_phone</table></noscript>")
    "layout.overflow"

let%test "overflow: one finding names the outermost culprits, not each of their children" =
  match
    Probe.found ~styled:true checks
      (page "<div style=\"width:600px\"><p style=\"width:700px\">a</p><p>b</p></div>")
    |> List.filter (fun (r, _) -> r = "layout.overflow")
  with
  | [ (_, m) ] ->
      Text.contains m "700 px wide. Widest: <div> (0 to 600 px)." && not (Text.contains m "<p>")
  | _ -> false

let%test "first screen: a heading and an action above the fold, at every size" =
  quiet (page "<h1>Offer</h1><p>Read <a href=/buy>the offer</a>.</p>") "layout.first-screen"
  && says
       (page "<div style=\"height:1200px\"></div><h1>Offer</h1><a href=/buy>Buy</a>")
       "layout.first-screen"
       "The first screen shows no legible main heading at 390×844 and 768×1024 and 1440×900."
  && says
       (page "<h1>Offer</h1><div style=\"height:1200px\"></div><a href=/buy>Buy</a>")
       "layout.first-screen" "The first screen offers no link, button or field at 390×844"
  && says
       (page "<h1 style=\"opacity:.3\">Offer</h1><a href=/buy>Buy</a>")
       "layout.first-screen" "no legible main heading"
  && says
       (page
          "<style>@media (max-width:500px){.top{height:900px}}</style><div \
           class=top></div><h1>Offer</h1><button>Go</button>")
       "layout.first-screen" "no legible main heading at 390×844."
  && quiet (page "<h1>Offer</h1><input type=email aria-label=Mail>") "layout.first-screen"
  && says (page "<h1>Offer</h1><input type=hidden name=a>") "layout.first-screen" "offers no link"

let%test "first screen: a page without any h1 is left to seo.headings" =
  not
    (List.exists
       (fun (_, m) -> Text.contains m "main heading")
       (Probe.found ~styled:true checks (page "<p>Text <a href=/x>link</a></p>")))

let%test "small text: under 9 px where it renders, SVG drawings scaled; helpers and big text pass" =
  says
    (page "<h1>T</h1><p style=\"font-size:8px\">fine print</p>")
    "layout.small-text" "<p> (\"fine print\") at 8.0 px on 390×844"
  && says
       (page
          "<h1>T</h1><svg viewBox=\"0 0 100 50\" width=\"50\"><text font-size=\"12\">axis \
           label</text></svg>")
       "layout.small-text" "at 6.0 px"
  && says
       (page
          "<h1>T</h1><svg viewBox=\"0 0 100 50\" width=\"200\"><g transform=\"scale(.25)\"><text \
           font-size=\"12\">tiny label</text></g></svg>")
       "layout.small-text" "at 6.0 px"
  && says
       (page
          "<h1>T</h1><svg viewBox=\"0 0 400 310\" width=\"298\"><text font-size=\"12\">19 \
           Uhr</text></svg>")
       "layout.small-text" "at 8.9 px"
  && quiet
       (page
          "<h1>T</h1><svg viewBox=\"0 0 100 50\" width=\"200\"><text \
           font-size=\"12\">label</text></svg><p style=\"font-size:12px\">small print</p><span \
           style=\"position:absolute;width:1px;height:1px;overflow:hidden;font-size:4px\">screen \
           reader</span><p style=\"font-size:6px;opacity:0\">x y</p><p hidden \
           style=\"font-size:6px\">hidden</p><p style=\"font-size:8px\">x</p><svg viewBox=\"0 0 \
           640 310\" width=\"320\"><title>Long table for twenty</title><defs><text \
           font-size=\"10\">defined</text></defs></svg><noscript><p style=\"font-size:4px\">no \
           script</p></noscript>")
       "layout.small-text"
  && says
       (page "<style>@media (min-width:1000px){p{font-size:7px}}</style><h1>T</h1><p>wide only</p>")
       "layout.small-text" "at 7.0 px on 1440×900"

let%test "svg transform lists scale by their determinant; unknown functions by 1" =
  transform_scale "scale(2)" = 4.
  && transform_scale "translate(3 4) scale(.5, 2)" = 1.
  && transform_scale "matrix(2 0 0 3 0 0)" = 6.
  && transform_scale "wobble(2)" = 1.
  && transform_scale "" = 1.

let%prop "any transform list: a finite scale, never an exception [budget 100ms: random lists]" =
 fun (s : string) ->
  List.for_all
    (fun t ->
      let x = transform_scale t in
      Float.is_finite x && x >= 0.)
    [ s; "scale(" ^ s ^ ")"; "matrix(" ^ s ^ ")"; "scale(1e308) scale(1e308)"; "scale(nan)" ]
