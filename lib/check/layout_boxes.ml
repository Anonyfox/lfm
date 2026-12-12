(* The layout family's static rules: what the boxes and lines of each light screen show without
   scrolling or scripts. layout.overflow, layout.first-screen, layout.small-text, layout.split and
   layout.broken-words. *)
open Lfm_base
open Layout_base

(* HTML elements by interned tag: an integer compare, and a misspelt name fails at start-up. *)
let t_h1 = Tag.v "h1"
let t_a = Tag.v "a"
let t_button = Tag.v "button"
let t_input = Tag.v "input"
let t_select = Tag.v "select"
let t_textarea = Tag.v "textarea"
let t_summary = Tag.v "summary"
let t_html = Tag.v "html"
let t_body = Tag.v "body"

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
    let m = Frames.make c v in
    while !i < n do
      let k = !i in
      if
        (not (Styles.rendered c v k))
        || Styles.get c v k Styles.Position = "fixed"
        || not (settled m k)
      then i := Dom.last d k + 1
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
  Check.page "layout.overflow" ~media:(Check.Screen "paper: printable.overflow, page by page")
    [ overflow ] (fun c ->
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

(* Shown before any scrolling: a box of more than 2 px on the screen, legible. In an area lfm
   cannot lay out yet, the element counts as shown: that area is reported as unverified, not as a
   missing heading. *)
let on_first_screen m c v i =
  let vw, vh =
    let w, h = Styles.size v in
    (float_of_int w, float_of_int h)
  in
  let x, y, w, h = Styles.box c v i in
  (not (settled m i))
  || (w > 2. && h > 2. && x < vw && x +. w > 0. && y < vh && y +. h > 0. && legible m c v i)

let first_screen_check =
  Check.page "layout.first-screen"
    ~media:
      (Check.Screen
         "screens scroll in frames; paper is judged page by page (printable.overflow, \
          printable.space, printable.safe-margin)") [ first_screen ] (fun c ->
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
            let m = Frames.make c v in
            let shown = on_first_screen m c v in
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

let small_check =
  Check.page "layout.small-text"
    ~media:(Check.Screen "paper: printable.text-size, with Text_size at 10 pt, 12 pt on the tablet")
    [ small_text ] (fun c ->
      if Styles.available c then begin
        let d = Ctx.dom c in
        let n = Dom.length d in
        (* Each element's smallest size under 9 px, and the screen it renders at. *)
        let small = Hashtbl.create 8 in
        List.iter
          (fun v ->
            let m = Frames.make c v in
            for i = 0 to n - 1 do
              if settled m i && legible m c v i && not (Ctx.Fact.get c unseen).(i) then
                let text = own_text d i in
                if String.length (String.trim text) >= 2 then
                  (* A box larger than 2 px: screen-reader helpers clipped to a pixel and what SVG
                   never paints ([defs], [title]) have none. The size is what renders: the font
                   size through every transform and an SVG's viewBox. *)
                  let _, _, w, h = Styles.box c v i in
                  if w > 2. && h > 2. then
                    let size =
                      Value.px0 (Styles.get c v i Styles.Font_size) *. Styles.scale c v i
                    in
                    if Text_size.under ~min:9. size then
                      match Hashtbl.find_opt small i with
                      | Some (s', _, _) when s' <= size -> ()
                      | _ -> Hashtbl.replace small i (size, v, Text.squash text)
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
                  Printf.sprintf "%s (\"%s\") at %s px on %s" (Dom.label d i) text
                    (Text_size.shown size) (screen_name v))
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

(* ── layout.split ── *)

let units =
  [
    "€";
    "EUR";
    "USD";
    "CHF";
    "GBP";
    "%";
    "‰";
    "°C";
    "°F";
    "°";
    "kg";
    "g";
    "mg";
    "ml";
    "cl";
    "l";
    "km";
    "m";
    "cm";
    "mm";
    "m²";
    "m³";
    "h";
    "min";
    "s";
    "ms";
    "kWh";
    "kW";
    "W";
    "V";
    "Hz";
    "px";
    "KB";
    "MB";
    "GB";
    "TB";
    "km/h";
    "mph";
    "x";
    "×";
    "Std.";
    "Min.";
  ]

(* A number with its unit, a currency with its number, and short compounds (E-Mail, U-Bahn). Rust's
   regex has no lookaround: the boundaries are checked against [letters], and the longest unit is
   tried first, so the answers are those of the backtracking original. *)
let patterns =
  let unit =
    List.sort (fun a b -> compare (String.length b) (String.length a)) units
    |> List.map (fun u -> String.concat "\\." (String.split_on_char '.' u))
    |> String.concat "|"
  in
  [
    Printf.sprintf {|[€$£¥]\s+\d[\d.,']*|\d[\d.,']*\s+(?:%s)|} unit;
    {|[\p{L}\p{N}]{1,2}-\p{L}{2,}|};
    {|[\p{L}\p{N}]|};
  ]

(* The byte offsets of a text where a letter or number starts, from the third pattern. *)
let letter_starts text spans =
  let a = Array.make (String.length text + 1) false in
  List.iter (fun (s, _) -> a.(s) <- true) spans;
  a

(* The start of the character before byte [i]. *)
let rec previous text i =
  if i <= 0 then -1
  else if Char.code text.[i - 1] land 0xC0 = 0x80 then previous text (i - 1)
  else i - 1

let line_of (lines : (int * int) array) b =
  let rec go k =
    if k >= Array.length lines then -1
    else
      let a, e = lines.(k) in
      if b >= a && b < e then k else go (k + 1)
  in
  go 0

(* Where values break: each match of [text] whose first and last byte lie on different lines, as
   its byte range. *)
let breaks (t : Lfm_native.Style.text) ~units ~compounds ~letters =
  let letter = letter_starts t.text letters in
  let after_ok e = e >= String.length t.text || not letter.(e) in
  let before_ok s = s = 0 || not letter.(previous t.text s) in
  List.filter
    (fun (s, e) -> e > s && line_of t.lines s <> line_of t.lines (e - 1))
    (List.filter (fun (_, e) -> after_ok e) units
    @ List.filter (fun (s, _) -> before_ok s) compounds)

let split_check =
  Check.page "layout.split"
    ~media:
      (Check.Screen
         "screens scroll in frames; paper is judged page by page (printable.overflow, \
          printable.space, printable.safe-margin)") [ split ] (fun c ->
      if Styles.available c then begin
        let d = Ctx.dom c in
        let found = ref [] and seen = Hashtbl.create 8 in
        List.iter
          (fun v ->
            let m = Frames.make c v in
            let texts = Styles.texts c v in
            (* Only texts that break at all are matched. *)
            let multi =
              List.filter
                (fun (t : Lfm_native.Style.text) -> Array.length t.lines > 1)
                (Array.to_list texts)
            in
            if multi <> [] then
              match
                Lfm_native.Regex.scan patterns
                  (List.map (fun (t : Lfm_native.Style.text) -> t.text) multi)
              with
              | Ok [| Ok u; Ok cp; Ok l |] ->
                  List.iteri
                    (fun k (t : Lfm_native.Style.text) ->
                      List.iter
                        (fun (s, e) ->
                          let owner =
                            Array.fold_left
                              (fun acc (r : Lfm_native.Style.run) ->
                                if acc < 0 && r.start <= s && s < r.stop then r.owner else acc)
                              (-1) t.runs
                          in
                          let el = if owner >= 0 then owner else t.root in
                          let value = Text.squash (String.sub t.text s (e - s)) in
                          if
                            Frames.alpha m el >= 0.15
                            && settled m el
                            && not (Hashtbl.mem seen (value, el))
                          then begin
                            Hashtbl.replace seen (value, el) ();
                            found := (el, value, v) :: !found
                          end)
                        (breaks t ~units:u.(k) ~compounds:cp.(k) ~letters:l.(k)))
                    multi
              | _ -> ())
          screens;
        match List.rev !found with
        | [] -> ()
        | (el, _, _) :: _ as all ->
            let shown =
              List.filteri (fun k _ -> k < 5) all
              |> List.map (fun (i, value, v) ->
                  Printf.sprintf "\"%s\" in %s at %s" value (Dom.label d i) (screen_name v))
            in
            let more =
              match List.length all - 5 with
              | k when k > 0 -> Printf.sprintf "; and %d more" k
              | _ -> ""
            in
            Ctx.report c split ~el
              (Printf.sprintf "A value breaks across two lines: %s%s." (String.concat "; " shown)
                 more)
              ~fix:
                "Keep a number with its unit, or a short compound like E-Mail, on one line: a \
                 no-break space (&nbsp;) or non-breaking hyphen (U+2011) inside it, or \
                 white-space: nowrap on it."
      end)

(* ── layout.broken-words: a word broken without its hyphen ── *)

let broken_check =
  Check.page "layout.broken-words"
    ~media:(Check.Screen "paper: printable.broken-words, with Word_break") [ broken_words ]
    (fun c ->
      if Styles.available c then begin
        let d = Ctx.dom c in
        let found = ref [] and seen = Hashtbl.create 8 in
        List.iter
          (fun v ->
            let m = Frames.make c v in
            Array.iter
              (fun (t : Lfm_native.Style.text) ->
                if Array.length t.lines > 1 then
                  List.iter
                    (fun (w : Word_break.t) ->
                      let owner =
                        Array.fold_left
                          (fun acc (r : Lfm_native.Style.run) ->
                            if acc < 0 && r.start <= w.break && w.break < r.stop then r.owner
                            else acc)
                          (-1) t.runs
                      in
                      let el = if owner >= 0 then owner else t.root in
                      let word = Word_break.shown t.text w in
                      if
                        Frames.alpha m el >= 0.15
                        && settled m el
                        && not (Hashtbl.mem seen (word, el))
                      then begin
                        Hashtbl.replace seen (word, el) ();
                        found := (el, word, v) :: !found
                      end)
                    (Word_break.broken t))
              (Styles.texts c v))
          screens;
        match List.rev !found with
        | [] -> ()
        | (el, _, _) :: _ as all ->
            let shown =
              List.filteri (fun k _ -> k < 5) all
              |> List.map (fun (i, word, v) ->
                  Printf.sprintf "\"%s\" in %s at %s" word (Dom.label d i) (screen_name v))
            in
            let more =
              match List.length all - 5 with
              | k when k > 0 -> Printf.sprintf "; and %d more" k
              | _ -> ""
            in
            Ctx.report c broken_words ~el
              (Printf.sprintf "A word breaks without a hyphen: %s%s." (String.concat "; " shown)
                 more)
              ~fix:
                "Let it hyphenate: hyphens: auto where it breaks, with the page's lang; or give \
                 the word room at that width."
      end)

(* ── Tests ── *)

let%test "split: matched only on lines that break, with the boundaries of the original" =
  let t lines text = { Lfm_native.Style.root = 0; text; lines; runs = [||] } in
  let one = t [| (0, 7); (7, 8) |] "49 € x" in
  (* "49 €" spans bytes 0..6 ("€" is three bytes), line one ends after the space. *)
  breaks (t [| (0, 3); (3, 6) |] "49 €") ~units:[ (0, 6) ] ~compounds:[] ~letters:[ (0, 1); (1, 2) ]
  = [ (0, 6) ]
  && breaks one ~units:[ (0, 6) ] ~compounds:[] ~letters:[ (0, 1); (1, 2); (7, 8) ] = []
  && breaks
       (t [| (0, 4); (4, 7) |] "5 mx")
       ~units:[ (0, 3) ]
       ~compounds:[]
       ~letters:[ (0, 1); (2, 3); (3, 4) ]
     = []
  && breaks
       (t [| (0, 3); (3, 7) |] "AB-CD")
       ~units:[]
       ~compounds:[ (1, 5) ]
       ~letters:[ (0, 1); (1, 2); (3, 4); (4, 5) ]
     = []
