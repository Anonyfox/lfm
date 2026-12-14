(* What design.machine reads of a page (section 13): about thirty numbers from the page painted at
   the desktop (the colours it spends, ramps, blobs, flat surfaces, empty stretches) and from its
   style model (centred text, the hero formula, card rows, repeated layouts, display type, faces,
   corners, shadows, glass). The same code counts them for the corpus the model is fitted on and
   for every page lfm checks. *)
open Lfm_base

let names =
  [|
    "saturated";
    "hue-entropy";
    "violet-blue";
    "mean-saturation";
    "ground";
    "dark";
    "palette";
    "flat";
    "ramps";
    "blobs";
    "empty-rows";
    "centred";
    "formula";
    "card-rows";
    "repeated-layouts";
    "media";
    "display-scale";
    "faces";
    "weight-contrast";
    "radius";
    "rounded";
    "shadows";
    "glass";
    "gradient-text";
    "eyebrows";
    "sections";
    "length";
  |]

(* What each says in a finding, as it moved: higher, then lower than human pages. *)
let words =
  [|
    ("much saturated colour", "little saturated colour");
    ("colour spread over many hues", "colour held to one or two hues");
    ("violet and blue as the colour", "little violet or blue");
    ("saturated surfaces", "muted surfaces");
    ("a light ground", "a dark ground");
    ("dark surfaces", "few dark surfaces");
    ("many colours", "few colours");
    ("large flat surfaces", "few flat surfaces");
    ("gradients", "few gradients");
    ("soft coloured blobs", "no soft blobs");
    ("empty stretches", "dense content");
    ("centred text on the first screen", "text set to a reading edge");
    ("the centred hero with two buttons", "a hero of its own");
    ("rows of identical cards", "few card rows");
    ("sections repeating one layout", "sections with layouts of their own");
    ("much media", "little media");
    ("oversized display type", "modest display type");
    ("many typefaces", "one or two typefaces");
    ("strong weight contrast", "little weight contrast");
    ("rounded corners", "square corners");
    ("rounded boxes everywhere", "few rounded boxes");
    ("shadowed boxes everywhere", "few shadows");
    ("glass panels", "no glass");
    ("gradient text", "no gradient text");
    ("small uppercase labels", "no small uppercase labels");
    ("many sections", "few sections");
    ("a long page", "a short page");
  |]

let px s = Value.px0 s
let log1 x = Float.log (1. +. x)

let body c =
  let d = Ctx.dom c in
  let rec go i =
    if i >= Dom.length d then -1 else if Dom.name d i = "body" then i else go (i + 1)
  in
  go 0

let first_family s =
  match Value.split s with
  | f :: _ -> String.lowercase_ascii (String.trim (Text.replace_all f ~sub:"\"" ~by:""))
  | [] -> ""

(* Rows of three or more siblings of one size, 120 px tall or more, at the desktop. *)
let card_rows c =
  let d = Ctx.dom c and v = Shape.desktop in
  let n = Dom.length d in
  let rows = ref 0 in
  for i = 0 to n - 1 do
    if Styles.rendered c v i then begin
      let kids = ref [] and k = ref (Dom.first_child d i) in
      while !k >= 0 do
        if Styles.rendered c v !k then begin
          let _, _, w, h = Styles.box c v !k in
          if w > 0. && h >= 120. then kids := (w, h) :: !kids
        end;
        k := Dom.next_sibling d !k
      done;
      match !kids with
      | (w, h) :: (_ :: _ :: _ as rest) ->
          if
            List.for_all
              (fun (w', h') -> Float.abs (w' -. w) <= 2. && Float.abs (h' -. h) <= 0.1 *. h)
              rest
          then incr rows
      | _ -> ()
    end
  done;
  !rows

let of_page c =
  match Lfm_native.Style.painted (Option.get (Ctx.styles c)) with
  | None -> None
  | Some (w, h, rgb) when w > 0 && h > 0 ->
      (* Media is left out: the look of the page, not its photos. *)
      let skip =
        List.filter_map
          (fun i ->
            Option.map
              (fun (r : Shape.rect) ->
                let q f = int_of_float (f *. 0.25) in
                (q r.x, q r.y, q r.w + 1, q r.h + 1))
              (Shape.media_box c Shape.desktop i))
          (List.init (Dom.length (Ctx.dom c)) Fun.id)
      in
      let px_ = Pixels.v ~skip ~width:w ~height:h rgb in
      let col = Pixels.colour px_ in
      let sur = Pixels.surface px_ ~ground:col.ground in
      let d = Ctx.dom c and v = Shape.desktop in
      let n = Dom.length d in
      let secs : Sections.t = Ctx.Fact.get c Sections.fact in
      let regs = Shape.measure c secs in
      let b = body c in
      let body_size =
        if b < 0 then 16. else Float.max 1. (px (Styles.get c v b Styles.Font_size))
      in
      let vw, vh = Styles.size v in
      let shown i = Styles.rendered c v i in
      (* Centred text on the first screen, by characters. *)
      let centred, total = (ref 0, ref 0) in
      let faces = Hashtbl.create 8 and weights = ref [] in
      let largest = ref body_size and radius = ref [] and shadows = ref 0 and large = ref 0 in
      let glass = ref 0 and gradient_text = ref 0 and eyebrows = ref 0 in
      for i = 0 to n - 1 do
        if shown i then begin
          let get = Styles.get c v i in
          let _, y, bw, bh = Styles.box c v i in
          let own_text =
            let rec go = function
              | Lfm_html.Html.Text t :: _ when String.trim t <> "" -> true
              | _ :: r -> go r
              | [] -> false
            in
            go (Dom.children d i)
          in
          if own_text then begin
            let chars = String.length (String.trim (Dom.text d i)) in
            if y < float vh then begin
              total := !total + chars;
              if get Styles.Text_align = "center" then centred := !centred + chars
            end;
            Hashtbl.replace faces (first_family (get Styles.Font_family)) ();
            (match float_of_string_opt (get Styles.Font_weight) with
            | Some w -> weights := w :: !weights
            | None -> ());
            let size = px (get Styles.Font_size) in
            if size > !largest then largest := size;
            if
              get Styles.Text_transform = "uppercase"
              && px (get Styles.Letter_spacing) > 0.
              && size <= 0.9 *. body_size
              && chars <= 40
            then incr eyebrows;
            if Text.contains (get Styles.Background_clip) "text" then incr gradient_text
          end;
          if Float.min bw bh >= 96. then begin
            incr large;
            let r = px (get Styles.Border_radius_top_left) in
            radius := Float.min 48. r :: !radius;
            if not (Value.none (get Styles.Box_shadow)) then incr shadows
          end;
          if not (Value.none (get Styles.Backdrop_filter)) then incr glass
        end
      done;
      let count = Array.length regs in
      let repeated =
        if count < 2 then 0.
        else
          let same = ref 0 in
          for k = 1 to count - 1 do
            if regs.(k).skeleton = regs.(k - 1).skeleton then incr same
          done;
          float !same /. float (count - 1)
      in
      let page_h = float h /. 0.25 in
      let media =
        let frame = { Shape.x = 0.; y = 0.; w = float vw; h = page_h } in
        Shape.coverage frame (List.filter_map (fun i -> Shape.media_box c v i) (List.init n Fun.id))
      in
      let formula =
        match secs.list with
        | [||] -> 0.
        | _ ->
            let first = 0 in
            let h1_centred =
              List.exists
                (fun i ->
                  secs.of_el.(i) = first
                  && Dom.name d i = "h1"
                  && shown i
                  && Styles.get c v i Styles.Text_align = "center")
                (List.init n Fun.id)
            in
            let ctas =
              List.filter
                (fun i ->
                  secs.of_el.(i) = first
                  && shown i
                  && (Dom.name d i = "a" || Dom.name d i = "button")
                  &&
                  let _, y, bw, bh = Styles.box c v i in
                  y < float vh
                  && bw >= 80. && bh >= 32.
                  && not
                       (Value.clear (Styles.get c v i Styles.Background_color)
                       && Value.none (Styles.get c v i Styles.Border_top_width)))
                (List.init n Fun.id)
            in
            if h1_centred && List.length ctas >= 2 then 1. else 0.
      in
      let ws = !weights in
      let weight_contrast =
        match ws with
        | [] -> 0.
        | _ -> (List.fold_left Float.max 0. ws -. List.fold_left Float.min 1000. ws) /. 100.
      in
      let mean l =
        match l with [] -> 0. | l -> List.fold_left ( +. ) 0. l /. float (List.length l)
      in
      let share k = if !large = 0 then 0. else float k /. float !large in
      Some
        [|
          col.saturated;
          col.hue_entropy;
          col.violet_blue;
          col.mean_saturation;
          col.ground;
          col.dark;
          log1 (float col.palette);
          sur.flat;
          sur.ramps;
          sur.blobs;
          sur.empty_rows;
          (if !total = 0 then 0. else float !centred /. float !total);
          formula;
          log1 (float (card_rows c));
          repeated;
          media;
          !largest /. body_size;
          float (Hashtbl.length faces);
          weight_contrast;
          mean !radius;
          share (List.length (List.filter (fun r -> r >= 12.) !radius));
          share !shadows;
          log1 (float !glass);
          log1 (float !gradient_text);
          log1 (float !eyebrows);
          log1 (float count);
          log1 (page_h /. float vh);
        |]
  | Some _ -> None
