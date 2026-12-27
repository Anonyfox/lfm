(* The design family's section patterns: the hero formula, repeated grids (icon cards, stat
   strips), decorative numbering, scroll reveals, proof furniture, stock landing-page sections, and a
   page without imagery. *)
open Lfm_base
module Stock = Lfm_palette.Stock
open Design_base

(* HTML elements by interned tag: an integer compare, and a misspelt name fails at start-up. *)
let t_a = Tag.v "a"
let t_b = Tag.v "b"
let t_body = Tag.v "body"
let t_button = Tag.v "button"
let t_canvas = Tag.v "canvas"
let t_details = Tag.v "details"
let t_h1 = Tag.v "h1"
let t_header = Tag.v "header"
let t_i = Tag.v "i"
let t_img = Tag.v "img"
let t_main = Tag.v "main"
let t_meta = Tag.v "meta"
let t_output = Tag.v "output"
let t_section = Tag.v "section"
let t_source = Tag.v "source"
let t_strong = Tag.v "strong"
let t_time = Tag.v "time"
let t_video = Tag.v "video"

(* ── The page's words: hero badges, proof claims and stock headings of its language's pack ── *)

(* The stock headings by kind, as design.sections names them, in the order a heading is judged. *)
let heading_kinds =
  [
    ("sections/how-it-works", "how it works");
    ("sections/testimonials", "testimonials");
    ("sections/pricing", "pricing tiers");
    ("sections/faq", "FAQ");
  ]

(* A language's proof claims, each kind of stock heading, hero badge openings and "most popular"
   labels, folded once: every pack's for a language without one. *)
let claims =
  Lfm_lang.Once.table (fun key ->
      let lang = if key = "" then "und" else key in
      let pattern s = Lfm_lang.Pack.pattern s (Lfm_lang.Pack.entries ~lang s) in
      Some
        (Lfm_lang.Fold.patterns
           ((pattern "proof" :: List.map (fun (s, _) -> pattern s) heading_kinds)
           @ [ pattern "badge"; pattern "popular" ])))

(* For each text, the patterns that match it, in order. *)
let judge a texts =
  if texts = [] then [||]
  else
    let lang = Ctx.Fact.get a.c Copy_rules.language in
    let key = if Lfm_lang.Pack.known lang then Lang_tag.primary lang else "" in
    match
      Lfm_lang.Fold.scan (Option.get (claims key)) (List.map Lfm_lang.Split.normalise texts)
    with
    | Ok found ->
        Array.init (List.length texts) (fun t ->
            let rec first k =
              if k >= Array.length found then []
              else
                match found.(k) with
                | Ok per when per.(t) <> [] -> k :: first (k + 1)
                | _ -> first (k + 1)
            in
            first 0)
    | Error e ->
        Ctx.report a.c Base_rules.internal
          ("The badges, proof claims and section headings could not be read: " ^ e)
          ~fix:"Report this to lfm with the page.";
        Array.make (List.length texts) []

let proof_claim = 0
let badge_opening = List.length heading_kinds + 1
let popular_label = badge_opening + 1

(* ── The hero formula ── *)

(* What a badge says that is no language's: a sparkle, a version. The words ("New", "Neu") are the
   pack's [badge]. *)
let badge_mark t =
  String.starts_with ~prefix:"✨" t
  || (String.length t >= 2 && (t.[0] = 'v' || t.[0] = 'V') && t.[1] >= '0' && t.[1] <= '9')

let pill a v i =
  let r = get a v i Styles.Border_radius_top_left in
  let _, _, _, h = Styles.box a.c v i in
  match (Value.percent r, Value.px r) with
  | Some p, _ -> p >= 40.
  | _, Some px -> px >= 100. || (h > 0. && px >= 0.45 *. h)
  | _ -> false

let framed a v i =
  Value.px0 (get a v i Styles.Border_left_width) > 0.
  || (not (Value.clear (get a v i Styles.Background_color)))
  || not (Value.none (get a v i Styles.Background_image))

let hero_check a =
  match List.find_opt (fun i -> a.shown.(i) && Dom.is a.d i t_h1) (range a.n) with
  | None -> ()
  | Some h1 ->
      let rec climb p =
        let up = Dom.parent a.d p in
        if
          up < 0 || Dom.is a.d p t_section || Dom.is a.d p t_header || Dom.is a.d up t_main
          || Dom.is a.d up t_body
        then p
        else climb up
      in
      let top = if Dom.parent a.d h1 < 0 then h1 else climb (Dom.parent a.d h1) in
      let visible n = a.shown.(n) && Styles.rendered a.c phone n && not (Dom.foreign a.d n) in
      (* What might be a badge: short text before the headline, not the h1's own wrappers (their
         text holds the headline). Its words are judged at once. *)
      let candidate n =
        visible n && n < h1
        && Dom.last a.d n < h1
        && (not (Text.one_of (Dom.name a.d n) [ "a"; "img"; "svg" ]))
        &&
        let t = text a n in
        t <> "" && words t <= 7 && List.length (kids a n) <= 3
      in
      let candidates = List.filter candidate (List.init (max 0 (h1 - top)) (fun k -> top + k)) in
      let judged = judge a (List.map (text a) candidates) in
      let worded = Hashtbl.create 4 in
      List.iteri
        (fun k n -> if List.mem badge_opening judged.(k) then Hashtbl.replace worded n ())
        candidates;
      let badge_text n = badge_mark (text a n) || Hashtbl.mem worded n in
      let badge = ref None and actions = ref 0 in
      for n = top to Dom.last a.d top do
        if visible n then
          if n < h1 then
            begin if !badge = None && candidate n then
              let pill = pill a phone n and framed = framed a phone n in
              let named =
                List.exists
                  (fun c ->
                    List.exists (fun k -> Text.contains c k) [ "badge"; "pill"; "chip"; "tag" ])
                  (classes a n)
              in
              if (pill && framed) || (badge_text n && (pill || framed || named)) then
                badge := Some n
            end
          else if n > Dom.last a.d h1 && (Dom.is a.d n t_a || Dom.is a.d n t_button) then
            incr actions
      done;
      Option.iter
        (fun b ->
          add a ~el:b ~strong:true hero "hero badge"
            ~message:
              (Printf.sprintf
                 "Pill badge %s above the hero headline: the stock 'New, Introducing' chip."
                 (quote a b))
            ~fix:
              "Delete it unless it states a real, current, dated status; then make it plain text.")
        !badge;
      let centered = get a phone h1 Styles.Text_align = "center" in
      if centered && !actions >= 2 && !badge <> None then
        add a ~el:h1 ~strong:true hero "centred hero formula"
          ~message:"Centred hero formula: badge, centred headline, subline and paired buttons."
          ~fix:
            "Lead with the product, object or action; compose the hero around what this subject \
             needs."
      else if centered then add a ~el:h1 hero "centred hero"

(* ── Repeated grids: icon cards, stat strips ── *)

let leading_icon a i =
  match kids a i with
  | first :: rest when rest <> [] ->
      let rec down e depth =
        match kids a e with
        | [ only ] when depth < 2 && text a e = "" -> down only (depth + 1)
        | _ -> e
      in
      let e = down first 0 in
      let icon =
        Text.one_of (Dom.name a.d e) [ "svg"; "img"; "i" ]
        || List.exists (fun c -> Text.contains c "icon") (classes a e)
      in
      icon
      && (text a first = "" || Dom.is a.d first t_i)
      && List.exists (fun k -> heading a k || Dom.is a.d k t_strong || Dom.is a.d k t_b) rest
  | _ -> false

(* A figure as stat strips show them: 10k+, 99.9%, 24/7, ~3x, 1,200. *)
let stat_number t =
  let n = String.length t in
  let k = ref 0 in
  if !k < n && String.contains "~<>+" t.[!k] then incr k else if Text.at t !k "≈" then k := !k + 3;
  if !k >= n || not (t.[!k] >= '0' && t.[!k] <= '9') then false
  else begin
    while !k < n && ((t.[!k] >= '0' && t.[!k] <= '9') || t.[!k] = '.' || t.[!k] = ',') do
      incr k
    done;
    if !k < n && t.[!k] = ' ' then incr k;
    (match
       List.find_opt (Text.at t !k)
         [ "min"; "ms"; "/7"; "/5"; "×"; "%"; "+"; "x"; "k"; "K"; "M"; "B"; "h"; "s" ]
     with
    | Some s -> k := !k + String.length s
    | None -> ());
    if !k < n && t.[!k] = '+' then incr k;
    !k = n
  end

let card_like a g =
  List.for_all
    (fun k ->
      let get = get a phone k in
      ((not (Value.clear (get Styles.Background_color)))
      || (not (Value.none (get Styles.Box_shadow)))
      || Value.px0 (get Styles.Border_left_width) > 0.
      || Value.px0 (get Styles.Border_top_width) > 0.
      || Value.px0 (get Styles.Border_radius_top_left) >= 6.)
      && List.exists (heading a) (List.init (Dom.last a.d k - k) (fun j -> k + 1 + j)))
    g

let grids_check a =
  for p = 0 to a.n - 1 do
    if
      a.shown.(p)
      && (not (Dom.foreign a.d p))
      && not (Text.one_of (Dom.name a.d p) [ "nav"; "table"; "tbody"; "select"; "form" ])
    then begin
      let ks = List.filter (fun k -> a.shown.(k)) (kids a p) in
      let total = List.length ks in
      if total >= 3 then begin
        let groups = Hashtbl.create 4 and order = ref [] in
        List.iter
          (fun k ->
            let s = shape a k in
            match Hashtbl.find_opt groups s with
            | Some l -> Hashtbl.replace groups s (k :: l)
            | None ->
                order := s :: !order;
                Hashtbl.replace groups s [ k ])
          ks;
        List.iter
          (fun s ->
            let g = List.rev (Hashtbl.find groups s) in
            let size = List.length g in
            if size >= 3 && size * 4 >= total * 3 then
              if List.for_all (leading_icon a) g then
                add a ~el:p ~strong:true cards icon_cards
                  ~message:
                    (Printf.sprintf
                       "%d identical icon-topped cards (icon, heading, text) in one row: the stock \
                        feature grid."
                       size)
                  ~fix:
                    "Lay out by content weight: a lead item, a comparison table, a sequence or a \
                     list. Equal cards only for true peers."
              else
                (* Every card's figure, or none as soon as one card has none. *)
                let figure k =
                  List.find_map
                    (fun e ->
                      let t = text a e in
                      if
                        Dom.first_child a.d e < 0
                        && String.length t <= 12
                        && stat_number t
                        && (not (Dom.is a.d e t_output))
                        && (not (Dom.is a.d e t_time))
                        && text a k <> t
                      then Some t
                      else None)
                    (List.init (Dom.last a.d k - k + 1) (fun j -> k + j))
                in
                let rec all acc = function
                  | [] -> Some (List.rev acc)
                  | k :: rest -> (
                      match figure k with Some t -> all (t :: acc) rest | None -> None)
                in
                match all [] g with
                | Some figures when not (inside a p [ "form"; "fieldset"; "output"; "table"; "dl" ])
                  -> begin
                    let round =
                      List.length
                        (List.filter
                           (fun t ->
                             String.exists (fun c -> String.contains "+%kKMB" c) t
                             || String.ends_with ~suffix:"000" (Text.replace_all t ~sub:"," ~by:"")
                             || String.starts_with ~prefix:"99.9" t)
                           figures)
                    in
                    if round >= 2 then
                      add a ~el:p ~strong:true stats stat_strip
                        ~message:
                          (Printf.sprintf "Stat strip of %d big round numbers with small labels."
                             size)
                        ~fix:
                          "Show sourced numbers where they prove a specific claim, next to their \
                           source."
                    else add a ~el:p stats "number strip"
                  end
                | _ -> if card_like a g then add a ~el:p cards "equal card grid")
          (List.rev !order)
      end
    end
  done

(* ── Decorative numbering ── *)

(* The number a label opens with, when it is zero-padded or 10: "01", "02 / Research", "(03)", "10".
   No date, time, price or phone number: what follows the number is no digit. *)
let padded t =
  let n = String.length t in
  let digit i = i < n && t.[i] >= '0' && t.[i] <= '9' in
  let i = if n > 0 && String.contains "([#/." t.[0] then 1 else 0 in
  if not (digit i && digit (i + 1)) then None
  else
    let v = int_of_string (String.sub t i 2) in
    let rec skip j = if j < n && String.contains " ./|:)]-" t.[j] then skip (j + 1) else j in
    let j = skip (i + 2) in
    if v < 1 || v > 10 || (j < n && (j = i + 2 || digit j)) then None else Some v

(* The first run of 01, 02, 03 in document order that ends before 10; other labels between its
   members, a repeat of one (a menu shown twice) included, do not break it. *)
let numbered labels =
  let whole (first, last) = if last >= 3 && last <= 9 then Some (first, last) else None in
  let rec go run = function
    | [] -> Option.bind run whole
    | (i, v) :: rest -> (
        match run with
        | Some (first, last) when v = last + 1 -> go (Some (first, v)) rest
        | Some r when v = 1 -> (
            match whole r with Some r -> Some r | None -> go (Some (i, 1)) rest)
        | None when v = 1 -> go (Some (i, 1)) rest
        | _ -> go run rest)
  in
  go None labels

let numbering_check a =
  let report el n =
    add a ~el ~strong:true numbering "01, 02, 03 numbering"
      ~message:
        (Printf.sprintf "%d labels count up from %s: ornament that claims an order." n
           (Text.quote "01"))
      ~fix:"Drop the numbers; where the order matters, use an ordered list with its own 1, 2, 3."
  in
  let labels =
    List.filter_map
      (fun i ->
        if a.shown.(i) && Dom.first_child a.d i < 0 && not (Dom.foreign a.d i) then
          match padded (text a i) with
          | Some v
            when not
                   (inside a i [ "table"; "time"; "form"; "pre"; "code"; "select"; "samp"; "kbd" ])
            ->
              Some (i, v)
          | _ -> None
        else None)
      (range a.n)
  in
  match numbered labels with
  | Some (first, n) -> report first n
  | None -> (
      let _, counted =
        most a "01, 02, 03 numbering"
          ~extra:(fun v i ->
            List.exists
              (fun k ->
                Text.contains (Styles.pseudo_get a.c v i k Styles.Content) "decimal-leading-zero")
              (pseudos a v i))
          (fun _ _ -> false)
      in
      match counted with
      | first :: _
        when List.compare_length_with counted 3 >= 0 && List.compare_length_with counted 9 <= 0 ->
          report first (List.length counted)
      | _ -> ())

(* ── Motion: scroll reveals ── *)

let reveal_class c =
  String.starts_with ~prefix:"motion-safe:animate-" c
  || List.mem
       (Text.replace_all c ~sub:"-" ~by:"")
       [
         "reveal";
         "fadeup";
         "fadein";
         "fadeinup";
         "animateonscroll";
         "animatein";
         "animatefade";
         "slideup";
         "aos";
         "scrollreveal";
         "jsreveal";
       ]

let motion_check a =
  let rows = Ints.Tbl.create 16 in
  let reveal =
    List.filter
      (fun i ->
        a.shown.(i)
        && (not (exempted a "uniform reveal" i))
        && (List.exists (Dom.has a.d i) [ "data-aos"; "data-sal"; "data-animate"; "data-reveal" ]
           || List.exists reveal_class (classes a i)
           || (not (heading a i))
              && by_row a rows phone i (fun () ->
                  List.exists
                    (fun name ->
                      match Styles.animation a.c name with
                      | Some x -> x.starts_hidden
                      | None -> false)
                    (List.map String.trim
                       (String.split_on_char ',' (get a phone i Styles.Animation_name))))))
      (range a.n)
  in
  (* Cards and buttons that rise on hover, six or more: weak alone, part of the combination. *)
  (match Styles.hover_lifted a.c with
  | n, Some first when n >= 6 && not (exempted a "hover lift" first) ->
      add a ~el:first motion "hover lift everywhere"
  | _ -> ());
  match reveal with
  | first :: _ :: _ :: _ :: _ ->
      add a ~el:first ~strong:true motion "uniform reveal"
        ~message:
          (Printf.sprintf "Scroll-reveal on %d blocks: the uniform fade-and-rise default."
             (List.length reveal))
        ~fix:
          "Spend motion on one orchestrated moment tied to the concept and on feedback for \
           interaction."
  | first :: _ -> add a ~el:first motion "reveal hook"
  | [] -> ()

let proof_check a =
  let urls = Ints.Tbl.create 16 and candidates = ref [] in
  for i = 0 to a.n - 1 do
    if not (Dom.in_template a.d i) then begin
      (* Stand-in images: placeholder services and stock hosts, in markup or a CSS background. *)
      let refs =
        if Dom.is a.d i t_img || Dom.is a.d i t_source then
          String.concat " "
            (List.filter
               (fun s -> not (String.starts_with ~prefix:"data:" (lower s)))
               (List.filter_map (Dom.attr a.d i) [ "src"; "srcset" ]))
        else ""
      in
      let refs =
        if
          a.shown.(i)
          && by_row a urls phone i (fun () ->
              Text.contains (get a phone i Styles.Background_image) "url(")
        then refs ^ " " ^ get a phone i Styles.Background_image
        else refs
      in
      (match if refs = "" then None else Stock.stand_in_host refs with
      | Some host when once a "stand-in media" ->
          add a ~el:i ~strong:true proof "placeholder people or images"
            ~message:
              (Printf.sprintf
                 "Image from %s on %s: stand-in faces and stock photos read as fabricated proof."
                 host (Dom.label a.d i))
            ~fix:"Use real, permitted photos of the actual people and product, or no image."
      | _ -> ());
      if Dom.is a.d i t_img && a.shown.(i) && not (Dom.reasoned a.d i) then begin
        let rec tilted p =
          p >= 0
          && (not (Dom.is a.d p t_section || Dom.is a.d p t_main))
          &&
          let t = lower (get a phone p Styles.Transform) in
          List.exists (Text.contains t) [ "rotatex"; "rotatey"; "perspective"; "matrix3d" ]
          || tilted (Dom.parent a.d p)
        in
        if tilted i && once a "tilted mockup" then add a ~el:i proof "tilted product mockup"
      end;
      if
        a.shown.(i)
        && Text.one_of (Dom.name a.d i) [ "h2"; "h3"; "p"; "span"; "div"; "strong" ]
        && (not (Dom.foreign a.d i))
        && List.length (kids a i) <= 4
      then begin
        let t = text a i in
        if String.length t <= 160 then begin
          candidates := (i, t) :: !candidates
        end
      end
    end
  done;
  (* Short texts that might claim proof or be a "most popular" badge, judged at once in the page's
     language; the first of each says. *)
  let candidates = Array.of_list (List.rev !candidates) in
  let judged = judge a (Array.to_list (Array.map snd candidates)) in
  Array.iteri
    (fun k (i, t) ->
      if words t <= 14 && List.mem proof_claim judged.(k) && once a "proof" then
        add a ~el:i ~strong:true proof proof_furniture
          ~message:
            (Printf.sprintf "Generic proof claim %s: stock 'trusted by' furniture." (quote a i))
          ~fix:"Show verifiable proof beside the claim it supports, or remove it.";
      if List.mem popular_label judged.(k) && once a "popular" then
        add a ~el:i proof "'most popular' badge")
    candidates

(* ── Stock sections ── *)

let sections_check a =
  let found = Hashtbl.create 8 and details = ref 0 and headings = ref [] in
  let mark k = Hashtbl.replace found k () in
  for i = 0 to a.n - 1 do
    if a.shown.(i) then begin
      if Dom.is a.d i t_details then incr details;
      if heading a i then headings := text a i :: !headings
    end
  done;
  (* A heading is the first kind it names, or a proof claim (a logo strip's heading). *)
  Array.iter
    (fun ks ->
      (* Badge openings and "most popular" labels are no kind of section. *)
      match List.filter (fun k -> k > proof_claim && k <= List.length heading_kinds) ks with
      | k :: _ -> mark (snd (List.nth heading_kinds (k - 1)))
      | [] -> if ks <> [] then mark "logo strip")
    (judge a (List.rev !headings));
  if !details >= 4 then mark "FAQ";
  List.iter
    (fun s ->
      if s.kind = icon_cards then mark "feature grid"
      else if s.kind = proof_furniture then mark "logo strip"
      else if s.kind = stat_strip then mark "stat strip")
    a.signals;
  let list = List.sort compare (Hashtbl.fold (fun k () l -> k :: l) found []) in
  if List.length list >= 4 then
    add a ~strong:true sections "stock section order"
      ~message:("Stock landing-page sections present: " ^ String.concat ", " list ^ ".")
      ~fix:"Keep a section only when it makes its own claim or does its own job for this offer."
  else if List.length list = 3 then add a sections "stock sections"

(* ── No imagery at all (weak) ── *)

let imagery a =
  List.exists
    (fun i ->
      Dom.is a.d i t_meta
      && List.mem
           (lower
              (Option.value ~default:"" (Dom.attr a.d i "property")
              ^ Option.value ~default:"" (Dom.attr a.d i "name")))
           [ "og:image"; "twitter:image" ]
      || a.shown.(i)
         && (Dom.is a.d i t_img || Dom.is a.d i t_video || Dom.is a.d i t_canvas
            || (Dom.foreign a.d i
                && Dom.name a.d i = "svg"
                && (let p = Dom.parent a.d i in
                    p < 0 || not (Dom.foreign a.d p))
                && not (Styles.available a.c)
               ||
               let _, _, w, _ = Styles.box a.c phone i in
               w >= 64.)
            || Text.contains (get a phone i Styles.Background_image) "url("))
    (range a.n)
