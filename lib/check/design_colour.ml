(* The design family's colour and surface signals: stock accents and violet gradients, gradient
   text, glows and orbs, glass, stock shadows and side stripes, grey body text on dark grounds, and
   component-kit tokens. *)
open Lfm_base
module Color = Lfm_palette.Color
module Stock = Lfm_palette.Stock
open Design_base

(* HTML elements by interned tag: an integer compare, and a misspelt name fails at start-up. *)
let t_a = Tag.v "a"
let t_button = Tag.v "button"
let t_p = Tag.v "p"

(* ── Colour: stock accents and violet gradients ── *)

let violet_gradient cols =
  let cols = List.filter (fun (c : Color.t) -> c.alpha > 0.) cols in
  let purple = List.length (List.filter Stock.purpleish cols) in
  let foreign =
    List.exists
      (fun c ->
        let h = Color.hue c in
        (not (Stock.purpleish c))
        && Color.chroma c >= 0.06
        && (not (h >= 200. && h < 270.))
        && not (h >= 330. || h < 20.))
      cols
  in
  purple > 0 && (not foreign) && List.length cols >= 2

let palette_check a =
  let rows = Ints.Tbl.create 64 in
  for i = 0 to a.n - 1 do
    if a.shown.(i) then
      List.iter
        (fun v ->
          let r = Styles.row a.c v i in
          let foreign = Dom.foreign a.d i in
          let key = (2 * r) + Bool.to_int foreign in
          if r >= 0 && not (Ints.Tbl.mem rows key) then begin
            Ints.Tbl.add rows key ();
            let get = get a v i in
            let bg = get Styles.Background_image in
            let gradient = Text.contains bg "gradient(" && violet_gradient (colors a bg) in
            if gradient && once a "violet gradient" then
              add a ~el:i ~strong:true palette "violet gradient"
                ~message:
                  (Printf.sprintf
                     "Violet gradient on %s%s: the most recognised generated-page colour move."
                     (Dom.label a.d i) (scheme v))
                ~fix:
                  "Use a flat, subject-derived colour, or a gradient that depicts something real \
                   (light, material, sky).";
            let sources =
              [ ("color", get Styles.Color); ("background-color", get Styles.Background_color) ]
              @ (if gradient then [] else [ ("background-image", bg) ])
              @ (if Value.px0 (get Styles.Border_left_width) > 0. then
                   [ ("border-color", get Styles.Border_left_color) ]
                 else [])
              @ [ ("box-shadow", get Styles.Box_shadow); ("text-shadow", get Styles.Text_shadow) ]
              @ if foreign then [ ("fill", get Styles.Fill); ("stroke", get Styles.Stroke) ] else []
            in
            List.iter
              (fun (prop, value) ->
                List.iter
                  (fun (c : Color.t) ->
                    if c.alpha > 0. then
                      match Stock.nearest Stock.accents c with
                      | Some s when once a ("accent " ^ s.name) ->
                          add a ~el:i ~strong:true palette "stock accent colour"
                            ~message:
                              (Printf.sprintf "%s (%s) is the stock generator accent; %s uses it%s."
                                 s.name prop (Dom.label a.d i) (scheme v))
                            ~fix:
                              "Derive the accent from the subject's own world and name its role in \
                               the brief."
                      | _ -> ())
                  (colors a value))
              sources
          end)
        a.variants
  done

(* ── Gradient text ── *)

let gradient_text_check a =
  let rows = Ints.Tbl.create 16 in
  for i = 0 to a.n - 1 do
    if a.shown.(i) then
      match
        List.find_opt
          (fun v ->
            by_row a rows v i (fun () ->
                Text.contains (get a v i Styles.Background_clip) "text"
                && Text.contains (get a v i Styles.Background_image) "gradient("
                && Value.clear (get a v i Styles.Text_fill_color)))
          a.variants
      with
      | Some _ when text a i <> "" ->
          add a ~el:i ~strong:true gradient_text "gradient text"
            ~message:
              (Printf.sprintf
                 "Gradient-filled text %s (background-clip: text): a top generated-page tell."
                 (quote a i))
            ~fix:"Carry emphasis with size, weight, position or a solid colour."
      | _ -> ()
  done

let glow_check a =
  let blurred b = match Value.blur b with Some b -> b >= 24. | None -> false in
  let v, orbs =
    most a "blur orbs"
      ~also:(fun v i ->
        round a v i || Text.contains (get a v i Styles.Background_image) "radial-gradient")
      ~extra:(fun v i ->
        List.exists
          (fun k ->
            blurred (Styles.pseudo_get a.c v i k Styles.Filter)
            && (pseudo_round a v i k
               || Text.contains
                    (Styles.pseudo_get a.c v i k Styles.Background_image)
                    "radial-gradient"))
          (pseudos a v i))
      (fun v i -> blurred (get a v i Styles.Filter))
  in
  (match orbs with
  | first :: _ :: _ ->
      add a ~el:first ~strong:true glow "blur orbs"
        ~message:
          (Printf.sprintf
             "%d heavily blurred decorative shapes (orbs, blobs)%s: stock generated atmosphere."
             (List.length orbs) (scheme v))
        ~fix:"Use a real subject image, a flat field or light that belongs to the object."
  | [ one ] -> add a ~el:one glow "blur orb"
  | [] -> ());
  let is_glow value =
    List.exists
      (fun (s : Value.shadow) ->
        (not s.inset)
        && (match s.lengths with
          | x :: y :: blur :: _ -> x = 0. && y = 0. && blur >= 20.
          | _ -> false)
        && List.exists (fun c -> Color.chroma c > 0.1 && c.Color.alpha > 0.) s.colors)
      (Value.shadows value)
  in
  let shadows = Hashtbl.create 16 in
  let glowing value =
    match Hashtbl.find_opt shadows value with
    | Some answer -> answer
    | None ->
        let answer = is_glow value in
        Hashtbl.add shadows value answer;
        answer
  in
  let v, glows =
    most a "coloured glows"
      ~also:(fun v i ->
        glowing (get a v i Styles.Box_shadow)
        ||
        (* Text shadows inherit: the element that sets one, not every child of it. *)
        let p = Dom.parent a.d i in
        p < 0 || not (String.equal (get a v i Styles.Text_shadow) (get a v p Styles.Text_shadow)))
      ~extra:(fun v i ->
        List.exists
          (fun k -> glowing (Styles.pseudo_get a.c v i k Styles.Box_shadow))
          (pseudos a v i))
      (fun v i -> glowing (get a v i Styles.Box_shadow) || glowing (get a v i Styles.Text_shadow))
  in
  match glows with
  | first :: _ :: _ :: _ ->
      add a ~el:first ~strong:true glow "coloured glows"
        ~message:
          (Printf.sprintf "Coloured zero-offset glows on %d elements%s: the neon-glow default."
             (List.length glows) (scheme v))
        ~fix:"Reserve glow for a light source; separate surfaces by tone instead."
  | first :: _ -> add a ~el:first glow "coloured glow"
  | [] -> ()

let glass_check a =
  let _, hits =
    most a "glassmorphism" (fun v i -> Value.blur (get a v i Styles.Backdrop_filter) <> None)
  in
  match hits with
  | first :: _ :: _ :: _ ->
      add a ~el:first ~strong:true glass "glassmorphism"
        ~message:
          (Printf.sprintf "Backdrop blur on %d separate elements: reflex glassmorphism."
             (List.length hits))
        ~fix:"Use solid surfaces; keep blur for the one layer that truly floats over content."
  | first :: _ -> add a ~el:first glass "backdrop blur"
  | [] -> ()

(* Tailwind's shadow-sm to shadow-2xl: offset-y, blur and spread of the first layer. *)
let tailwind_shadow value =
  List.exists
    (fun (s : Value.shadow) ->
      (match s.lengths with
        | [ 0.; y; b; sp ] ->
            List.mem (y, b, sp)
              [ (1., 3., 0.); (4., 6., -1.); (10., 15., -3.); (20., 25., -5.); (25., 50., -12.) ]
        | _ -> false)
      && List.exists (fun c -> Color.chroma c < 0.01 && c.Color.l < 0.1 && c.alpha > 0.) s.colors)
    (Value.shadows value)

(* A copy of the box pushed out from under it: offset both ways, no blur, no spread. *)
let hard_shadow value =
  List.exists
    (fun (s : Value.shadow) ->
      (not s.inset)
      && (match s.lengths with
        | x :: y :: rest ->
            Float.abs x >= 3. && Float.abs y >= 3. && List.for_all (fun l -> l = 0.) rest
        | _ -> false)
      && List.exists (fun c -> c.Color.alpha > 0.) s.colors)
    (Value.shadows value)

let surfaces_check a =
  let _, hits = most a "stock shadow" (fun v i -> tailwind_shadow (get a v i Styles.Box_shadow)) in
  (match hits with
  | first :: _ :: _ :: _ ->
      add a ~el:first ~strong:true surfaces "stock shadow"
        ~message:
          (Printf.sprintf
             "Tailwind's default soft shadow on %d boxes: the uniform card-kit surface."
             (List.length hits))
        ~fix:"Vary shape and elevation by role; shadows only for layers that float."
  | first :: _ -> add a ~el:first surfaces "stock shadow"
  | [] -> ());
  let weak kind test prop =
    match
      most a kind
        ~extra:(fun v i ->
          List.exists (fun k -> test (Styles.pseudo_get a.c v i k prop)) (pseudos a v i))
        (fun v i -> test (get a v i prop))
    with
    | _, first :: _ -> add a ~el:first surfaces kind
    | _, [] -> ()
  in
  weak "hard offset shadow" hard_shadow Styles.Box_shadow;
  weak "repeating stripes"
    (fun v -> Text.contains v "repeating-linear-gradient")
    Styles.Background_image;
  (* Weak: one radius and shadow on many boxes, pills everywhere, a dot-grid backdrop. *)
  let same = Hashtbl.create 16 and pills = ref 0 in
  List.iter
    (fun i ->
      if a.shown.(i) && Styles.rendered a.c phone i then begin
        let get = get a phone i in
        let radius = get Styles.Border_radius_top_left and shadow = get Styles.Box_shadow in
        if (not (Value.none shadow)) && Value.px0 radius >= 8. then
          Hashtbl.replace same (radius, shadow)
            (1 + Option.value ~default:0 (Hashtbl.find_opt same (radius, shadow)));
        if (Dom.is a.d i t_a || Dom.is a.d i t_button) && Value.px0 radius >= 99. then incr pills;
        let size = Value.px0 (get Styles.Background_size) in
        if
          size > 0. && size <= 40.
          && Text.contains (get Styles.Background_image) "radial-gradient"
          && once a "dot grid"
        then add a ~el:i surfaces "dot-grid backdrop"
      end)
    (range a.n);
  if Hashtbl.fold (fun _ n m -> max n m) same 0 >= 8 then add a surfaces "uniform radius and shadow";
  if !pills >= 6 then add a surfaces "pills everywhere"

let stripes_check a =
  let _, hits =
    most a "side-stripe accent"
      ~also:(fun _ i ->
        not
          (List.mem (Dom.name a.d i)
             [ "blockquote"; "li"; "tr"; "td"; "th"; "ins"; "del"; "hr"; "q" ]))
      (fun v i ->
        let get = get a v i in
        let w = Value.px0 (get Styles.Border_left_width) in
        w >= 2. && w <= 8.
        && get Styles.Border_left_style <> "none"
        && (not (Value.clear (get Styles.Border_left_color)))
        && List.for_all
             (fun p -> Value.px0 (get p) = 0.)
             [ Styles.Border_top_width; Styles.Border_right_width; Styles.Border_bottom_width ]
        && ((not (Value.clear (get Styles.Background_color)))
           || Value.px0 (get Styles.Border_radius_top_left) > 0.
           || (not (Value.none (get Styles.Box_shadow)))
           || Value.px0 (get Styles.Padding_left) > 0.))
  in
  match hits with
  | first :: _ :: _ ->
      add a ~el:first ~strong:true stripes "side-stripe accent"
        ~message:
          (Printf.sprintf
             "Coloured left-border stripe on %d boxes: a strong generated-card fingerprint."
             (List.length hits))
        ~fix:
          "Separate items by tone, spacing or a meaningful marker; keep stripes for quotations, \
           timelines or diffs."
  | _ -> ()

(* ── Grey body text on dark grounds (weak) ── *)

let contrast_check a =
  List.iter
    (fun (v : Styles.variant) ->
      if match v with Styles.Screen { viewport = Phone; _ } -> true | _ -> false then
        List.iter
          (fun p ->
            if a.shown.(p) && Dom.is a.d p t_p && Styles.rendered a.c v p && words (text a p) >= 8
            then
              (* The first opaque colour behind it; gradients and images are unknowable here. *)
              let rec backdrop e =
                if e < 0 then None
                else if not (Value.none (get a v e Styles.Background_image)) then None
                else
                  match colors a (get a v e Styles.Background_color) with
                  | c :: _ when c.alpha > 0.95 -> Some c
                  | _ -> backdrop (Dom.parent a.d e)
              in
              match (backdrop p, colors a (get a v p Styles.Color)) with
              | Some bg, fg :: _ when bg.l <= 0.35 ->
                  let fg = if fg.alpha < 1. then Color.over fg bg else fg in
                  if Color.contrast fg bg < 7. && once a "grey body" then
                    add a ~el:p defaults "grey body text on dark"
              | _ -> ())
          (range a.n))
    a.variants

(* ── Component kit tokens ── *)

let kit_check a =
  let found =
    List.sort_uniq compare (List.filter Stock.kit_token (List.map snd (Styles.custom a.c)))
  in
  let root = if a.n > 0 then Some 0 else None in
  if List.length found >= 4 then
    add a ?el:root ~strong:true kit "untouched component kit"
      ~message:
        (Printf.sprintf
           "%d theme tokens still hold the component kit's default values (shadcn/ui): the kit was \
            never themed."
           (List.length found))
      ~fix:"Set the tokens from the concept's palette, type and form; the kit's structure may stay."
  else if List.length found >= 2 then add a ?el:root kit "default kit tokens"
