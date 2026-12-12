(* The design family's type signals: eyebrows, stock typefaces and accent words, emoji, arrows and
   separators, window chrome and monospace microcopy. *)
open Lfm_base
module Stock = Lfm_palette.Stock
open Design_base

(* HTML elements by interned tag: an integer compare, and a misspelt name fails at start-up. *)
let t_a = Tag.v "a"
let t_body = Tag.v "body"
let t_br = Tag.v "br"
let t_button = Tag.v "button"
let t_h1 = Tag.v "h1"
let t_h2 = Tag.v "h2"
let t_h3 = Tag.v "h3"
let t_li = Tag.v "li"
let t_p = Tag.v "p"

(* ── Eyebrows ── *)

let eyebrow_class c =
  List.mem c
    [
      "eyebrow";
      "kicker";
      "overline";
      "pre-title";
      "pretitle";
      "tagline";
      "section-label";
      "label-top";
    ]

let all_caps t =
  let letters = ref 0 and upper = ref 0 in
  String.iter
    (fun c ->
      if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') then (
        incr letters;
        if c >= 'A' && c <= 'Z' then incr upper))
    t;
  !letters >= 3 && !upper = !letters && Utf8.uppercase t = t

(* A label restates its heading when they share a word of four letters or more. *)
let repeats label heading =
  let ws s =
    List.filter
      (fun w -> Utf8.length w >= 4)
      (String.split_on_char ' '
         (String.map
            (fun c -> if (c >= 'a' && c <= 'z') || Char.code c >= 128 then c else ' ')
            (Utf8.lowercase s)))
  in
  let h = ws heading in
  List.exists (fun w -> List.mem w h) (ws label)

let eyebrows_check a =
  for h = 0 to a.n - 1 do
    if a.shown.(h) && (Dom.is a.d h t_h1 || Dom.is a.d h t_h2 || Dom.is a.d h t_h3) then
      let e = prev_sibling a h in
      if
        e >= 0 && a.shown.(e)
        && List.mem (Dom.name a.d e) [ "p"; "span"; "div"; "small"; "strong"; "em"; "b" ]
        && not (Dom.foreign a.d e)
      then begin
        let t = text a e in
        if t <> "" && words t <= 9 && Utf8.length t <= 64 && List.length (kids a e) <= 3 then begin
          let get = get a phone e in
          let size = Value.px0 (get Styles.Font_size) in
          let upper = get Styles.Text_transform = "uppercase" || all_caps t in
          let tracked = size > 0. && Value.px0 (get Styles.Letter_spacing) /. size >= 0.05 in
          let small = size > 0. && size <= 15. in
          if (upper && (tracked || small)) || List.exists eyebrow_class (classes a e) then
            if
              String.exists (fun c -> (c >= '0' && c <= '9') || c = '%' || c = '$') t
              || Text.contains t "€" || Text.contains t "£" || Text.contains t "¥"
            then
              if not (repeats t (text a h)) then add a ~el:e eyebrows "label above heading"
              else
                add a ~el:e ~strong:true eyebrows "eyebrow labels"
                  ~message:
                    (Printf.sprintf
                       "Eyebrow %s above heading %s: a small tracked label restating the heading."
                       (quote a e) (quote a h))
                  ~fix:"Delete it, or merge its information into the heading."
            else
              add a ~el:e ~strong:true eyebrows "eyebrow labels"
                ~message:
                  (Printf.sprintf
                     "Eyebrow %s above heading %s: a small tracked label framing the heading."
                     (quote a e) (quote a h))
                ~fix:
                  "Delete it, or merge its information into the heading. Keep a label only for \
                   time, step, price or status."
        end
      end
  done

(* ── Typography ── *)

let family a v i = Stock.first_family (get a v i Styles.Font_family)

(* Visually hidden helpers (screen-reader text) are not part of what a heading shows. *)
let visually_hidden a i =
  List.exists (fun c -> c = "sr-only" || c = "visually-hidden") (classes a i)
  ||
  (* Absolute and clipped to a pixel, as sr-only does. *)
  let _, _, w, h = Styles.box a.c phone i in
  Styles.rendered a.c phone i && get a phone i Styles.Position = "absolute" && (w <= 1. || h <= 1.)

let type_check a =
  let first p = List.find_opt p (range a.n) in
  match
    (first (fun i -> Dom.is a.d i t_body), first (fun i -> a.shown.(i) && Dom.is a.d i t_h1))
  with
  | Some body, Some h1 ->
      let fb = family a phone body and fh = family a phone h1 in
      if
        fb = fh && Stock.generic_sans fb
        && not
             (List.exists
                (fun i ->
                  a.shown.(i) && heading a i && Styles.rendered a.c phone i
                  && family a phone i <> fb)
                (range a.n))
      then
        add a ~el:h1 ~strong:true type_ "one stock sans"
          ~message:
            (Printf.sprintf
               "%s sets both the display headline and the body: the one-sans generator default."
               (Text.quote fb))
          ~fix:
            "Give display a typeface chosen for this subject; keep a readable text face for copy.";
      if Stock.display fh then add a ~el:h1 type_ "display roster face";
      List.iter
        (fun h ->
          if a.shown.(h) && (Dom.is a.d h t_h1 || Dom.is a.d h t_h2) && Styles.rendered a.c phone h
          then begin
            let ks = kids a h in
            let hidden = List.filter (visually_hidden a) ks in
            let shown_words =
              words (text a h) - List.fold_left (fun n k -> n + words (text a k)) 0 hidden
            in
            if shown_words >= 4 then
              List.iter
                (fun k ->
                  let t = text a k in
                  if
                    t <> ""
                    && words t <= 2
                    && (not (Dom.is a.d k t_br))
                    && (not (List.mem k hidden))
                    && Styles.rendered a.c phone k
                  then begin
                    let g p = get a phone k p and gh p = get a phone h p in
                    let italic =
                      g Styles.Font_style = "italic" && gh Styles.Font_style <> "italic"
                    in
                    let face = family a phone k <> family a phone h in
                    let gradient = Text.contains (g Styles.Background_clip) "text" in
                    let color = g Styles.Color <> gh Styles.Color in
                    if (italic && face) || gradient then
                      add a ~el:k ~strong:true type_ "accent word"
                        ~message:
                          (Printf.sprintf
                             "Accent word %s styled apart inside heading %s: the italic-serif or \
                              gradient word formula."
                             (quote a k) (quote a h))
                        ~fix:
                          "Use one face and one colour for the headline; let the words carry the \
                           emphasis."
                    else if italic || face || color then add a ~el:k type_ "accent word"
                  end)
                ks
          end)
        (range a.n)
  | _ -> ()

(* ── Emoji ── *)

let emoji_cp r =
  (r >= 0x1F300 && r <= 0x1F64F)
  || (r >= 0x1F680 && r <= 0x1F6FF)
  || (r >= 0x1F900 && r <= 0x1F9FF)
  || (r >= 0x1FA70 && r <= 0x1FAFF)
  || (r >= 0x1F1E6 && r <= 0x1F1FF)
  || (r >= 0x2648 && r <= 0x2653)
  || List.mem r
       [
         0x231A;
         0x231B;
         0x23E9;
         0x23EA;
         0x23EB;
         0x23EC;
         0x23F0;
         0x23F3;
         0x25FD;
         0x25FE;
         0x2614;
         0x2615;
         0x267F;
         0x2693;
         0x26A1;
         0x26AA;
         0x26AB;
         0x26BD;
         0x26BE;
         0x26C4;
         0x26C5;
         0x26CE;
         0x26D4;
         0x26EA;
         0x26F2;
         0x26F3;
         0x26F5;
         0x26FA;
         0x26FD;
         0x2705;
         0x270A;
         0x270B;
         0x2728;
         0x274C;
         0x274E;
         0x2753;
         0x2754;
         0x2755;
         0x2757;
         0x2795;
         0x2796;
         0x2797;
         0x27B0;
         0x27BF;
         0x2B1B;
         0x2B1C;
         0x2B50;
         0x2B55;
       ]

(* The first emoji: one by itself, or a symbol followed by the emoji presentation selector. *)
let find_emoji cps =
  let rec go = function
    | r :: _ when emoji_cp r -> Some r
    | r :: 0xFE0F :: _ when r > 0xFF -> Some r
    | _ :: rest -> go rest
    | [] -> None
  in
  go cps

let utf8 r =
  let b = Buffer.create 4 in
  Buffer.add_utf_8_uchar b (Uchar.of_int r);
  Buffer.contents b

(* Every emoji is three or four bytes in UTF-8, the first 0xE2 or above. *)
let may_have_emoji t = String.exists (fun c -> c >= '\xe2') t

let emoji_check a =
  for i = 0 to a.n - 1 do
    if a.shown.(i) && not (Dom.foreign a.d i) then
      match Dom.name a.d i with
      | "li" when may_have_emoji (text a i) -> (
          let cps = codepoints (text a i) in
          match find_emoji (List.filteri (fun k _ -> k < 3) cps) with
          | Some r ->
              add a ~el:i ~strong:true emoji "emoji as interface"
                ~message:
                  (Printf.sprintf "Emoji %s used as a list bullet in %s." (utf8 r) (quote a i))
                ~fix:"Use typographic bullets, numbers or a real glyph that names the item."
          | None -> ())
      | ( "h1" | "h2" | "h3" | "h4" | "h5" | "h6" | "button" | "summary" | "label" | "legend" | "th"
        | "dt" | "a" ) as n
        when may_have_emoji (text a i) && (n <> "a" || words (text a i) <= 8) -> (
          match find_emoji (codepoints (text a i)) with
          | Some r ->
              add a ~el:i ~strong:true emoji "emoji as interface"
                ~message:
                  (if r = 0x2728 then
                     Printf.sprintf "Sparkle ✨ in <%s> %s: the generic 'AI, new' glyph." n
                       (quote a i)
                   else
                     Printf.sprintf
                       "Emoji %s in <%s> %s: emoji as interface decoration reads as generated."
                       (utf8 r) n (quote a i))
                ~fix:"Remove it, or use a purpose-made glyph that names the thing."
          | None -> ())
      | _ -> ()
  done

(* ── Arrows and separators ── *)

let arrow_cps = [ 0x2192; 0x2197; 0x279C; 0x27F6; 0x2794; 0xBB; 0x203A; 0x2198 ]

let arrows_check a =
  let total = ref 0 and arrowed = ref [] in
  for i = 0 to a.n - 1 do
    if a.shown.(i) && (Dom.is a.d i t_a || Dom.is a.d i t_button) then begin
      let p = Dom.parent a.d i in
      let prose =
        p >= 0 && (Dom.is a.d p t_p || Dom.is a.d p t_li) && words (text a p) > words (text a i) + 3
      in
      let t = text a i in
      if (not prose) && t <> "" then begin
        incr total;
        (* An arrow drawn by ::after counts as one typed at the end. *)
        let drawn =
          match Styles.pseudo_get a.c phone i Styles.After Styles.Content with
          | c when String.length c >= 2 && c.[0] = '"' && c.[String.length c - 1] = '"' ->
              String.trim (String.sub c 1 (String.length c - 2))
          | _ -> ""
        in
        match List.rev (codepoints (t ^ drawn)) with
        | last :: _ when List.mem last arrow_cps ->
            let outside =
              Dom.attr a.d i "target" = Some "_blank"
              || String.starts_with ~prefix:"http"
                   (Option.value ~default:"" (Dom.attr a.d i "href"))
            in
            if not (last = 0x2197 && outside) then arrowed := i :: !arrowed
        | _ -> ()
      end
    end
  done;
  let arrowed = List.rev !arrowed in
  let n = List.length arrowed in
  match arrowed with
  | first :: _ when !total >= 4 && n >= 3 && n * 2 >= !total ->
      add a ~el:first ~strong:true arrows "arrow on every action"
        ~message:
          (Printf.sprintf
             "%d of %d buttons and links end in an arrow glyph: the appended-arrow default." n
             !total)
        ~fix:"Keep an arrow only where it states a direction (external, next step, scroll)."
  | first :: _ :: _ -> add a ~el:first arrows "appended arrows"
  | _ -> ()

let count_sub s sub =
  let rec go k n =
    match Text.find ~from:k s sub with Some j -> go (j + String.length sub) (n + 1) | None -> n
  in
  go 0 0

let chrome_check a =
  let meta =
    List.filter
      (fun i ->
        a.shown.(i)
        && List.exists
             (function
               | Lfm_html.Html.Text s -> Text.contains s " · " || Text.contains s " • " | _ -> false)
             (Dom.children a.d i)
        && count_sub (text a i) "·" + count_sub (text a i) "•" >= 2)
      (range a.n)
  in
  (match meta with
  | first :: _ :: _ :: _ :: _ ->
      add a ~el:first ~strong:true chrome "middot meta strings"
        ~message:
          (Printf.sprintf "%d 'A · B · C' meta strings: template chrome repeated across %s."
             (List.length meta) (Ctx.this a.c))
        ~fix:"Write the information as a sentence, a labelled value or a list."
  | first :: _ :: _ -> add a ~el:first chrome "middot meta strings"
  | _ -> ());
  (* Fake window controls: red, yellow and green dots, in that order. *)
  for p = 0 to a.n - 1 do
    if a.shown.(p) then
      match kids a p with
      | k1 :: k2 :: k3 :: _ when List.for_all (fun k -> a.shown.(k)) [ k1; k2; k3 ] ->
          let dots = [ k1; k2; k3 ] in
          let hues =
            List.for_all2
              (fun k set ->
                List.exists
                  (fun c -> Stock.nearest ~limit:0.04 set c <> None)
                  (colors a (get a phone k Styles.Background_color)))
              dots Stock.window_controls
          in
          let named =
            List.exists
              (fun c ->
                List.mem
                  (Text.replace_all c ~sub:"-" ~by:"")
                  [ "windowdots"; "windowcontrols"; "trafficlights"; "browserdots" ])
              (classes a p)
          in
          if
            hues
            || (named && List.for_all (fun k -> text a k = "" && Dom.first_child a.d k < 0) dots)
          then
            add a ~el:p ~strong:true chrome "fake window chrome"
              ~message:
                "Fake window dots (red, yellow, green): mock browser chrome around a product image."
              ~fix:"Show the real interface or object at true scale, without fake frames."
      | _ -> ()
  done

(* ── Monospace microcopy ── *)

let code_context =
  [
    "code";
    "pre";
    "kbd";
    "samp";
    "var";
    "output";
    "time";
    "data";
    "td";
    "th";
    "input";
    "select";
    "textarea";
    "svg";
    "button";
    "label";
  ]

let mono_check a =
  let rows = Hashtbl.create 16 in
  (* A monospace face the concept declares for a role is a decision, not a default. *)
  let declared =
    match (Ctx.page a.c).concept with
    | Some c -> List.concat_map Concept_rules.families c.families
    | None -> []
  in
  let hits =
    List.filter
      (fun i ->
        a.shown.(i)
        && by_row a rows phone i (fun () ->
            let f = family a phone i in
            Stock.mono f && not (List.mem (Stock.family f) declared))
        && (not (inside a i [ "footer" ]))
        && (not (inside a i code_context))
        && (let own =
              String.concat ""
                (List.filter_map
                   (function Lfm_html.Html.Text s -> Some s | _ -> None)
                   (Dom.children a.d i))
            in
            let letters = ref 0 in
            String.iter
              (fun c -> if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') then incr letters)
              own;
            !letters >= 3)
        && not (exempted a "monospace microcopy" i))
      (range a.n)
  in
  match hits with
  | first :: _ when List.length hits >= 8 ->
      add a ~el:first ~strong:true mono "monospace microcopy"
        ~message:
          (Printf.sprintf
             "Monospace on %d labels and captions that are not code: the console microcopy default."
             (List.length hits))
        ~fix:
          "Set labels in the text face (tabular figures for numbers); keep mono for code and \
           technical values."
  | first :: _ when List.length hits >= 3 -> add a ~el:first mono "monospace microcopy"
  | _ -> ()
