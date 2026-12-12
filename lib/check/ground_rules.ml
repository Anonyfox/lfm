(* The design family's page rules: the ground a page is painted on (no warm off-white, no paper,
   notebook or receipt motifs) and its sections (no text walls). Read from computed styles and
   layout boxes in the light scheme at every viewport; data-reason does not exempt the ground. *)
open Lfm_base
module Color = Lfm_palette.Color

let ground =
  Rule.define "design.ground" "No warm off-white grounds and no paper, notebook or receipt motifs."
    ~help:
      "Errors for warm-light backgrounds (OKLCH L at least 0.88, chroma 0.004 to 0.045, hue 45 to \
       115 degrees) on the page ground or any visible surface of 256 px² or more; for paper, \
       parchment, grain and noise textures (feTurbulence, such file names) and ruled lines on a \
       ground or a layer that fills the screen; and for torn, zigzag or perforated edges: small \
       gradient tiles repeated along one axis, diagonal hard-stop teeth or radial dots, in a \
       background or mask. These designs repeat a recognisable generated-page signature. Use \
       white, a cool or neutral grey, dark, or a saturated subject colour, and remove the \
       decoration. The light scheme is checked at every viewport; data-reason does not exempt this \
       rule."

let media =
  Rule.define "design.media" ~severity:Severity.Warning
    "Sections break their text with headings, lists or media; an immersive page's sections carry \
     media."
    ~help:
      "Warns when a content section has consecutive paragraphs over 300 words with no heading, \
       list, table, figure, quotation, details, form or media between them, and, on a page whose \
       intensity is immersive, when a content section shows no media at all (an image, picture, \
       video, canvas, an SVG drawing over 48 px or a background image). Navigation, footers, \
       templates and hidden text are not content. Long runs are hard to scan, and visitors leave \
       them; an immersive page promises a visual experience in every section. Break the text with \
       a subheading, a list, a table or a visual, or cut it; give each section of an immersive \
       page its planned media, or lower the intensity."

let fix =
  "Use white, a cool or neutral grey, dark, or a saturated colour from the subject; remove paper, \
   parchment and notebook decoration."

let light = List.filter (fun v -> not (Styles.dark v)) Styles.all

(* HTML elements by interned tag: an integer compare, and a misspelt name fails at start-up. *)
let t_body = Tag.v "body"
let t_html = Tag.v "html"
let t_main = Tag.v "main"

(* ── Values ── *)

(* The URLs of a computed image value: [url("…")]. *)
let urls v =
  let rec from k acc =
    match Text.find ~from:k v "url(" with
    | None -> List.rev acc
    | Some j -> (
        let start = j + 4 in
        match String.index_from_opt v start ')' with
        | None -> List.rev acc
        | Some e ->
            let u = String.trim (String.sub v start (e - start)) in
            let u =
              let n = String.length u in
              if n >= 2 && (u.[0] = '"' || u.[0] = '\'') && u.[n - 1] = u.[0] then
                String.sub u 1 (n - 2)
              else u
            in
            from (e + 1) (u :: acc))
  in
  from 0 []

(* Lines of 2 px or thinner: a stop that thin, or two stops that close. *)
let thin_lines v =
  let n = String.length v in
  let stops = ref [] in
  let i = ref 0 in
  while !i < n do
    if
      (v.[!i] >= '0' && v.[!i] <= '9')
      && (!i = 0
         || not
              ((Char.code v.[!i - 1] >= 97 && Char.code v.[!i - 1] <= 122)
              || v.[!i - 1] = '-'
              || (v.[!i - 1] >= '0' && v.[!i - 1] <= '9')
              || v.[!i - 1] = '.'))
    then begin
      let j = ref !i in
      while !j < n && ((v.[!j] >= '0' && v.[!j] <= '9') || v.[!j] = '.') do
        incr j
      done;
      let num = float_of_string_opt (String.sub v !i (!j - !i)) in
      let unit =
        if Text.at v !j "px" then Some ("px", 1.)
        else if Text.at v !j "rem" then Some ("rem", 16.)
        else if Text.at v !j "em" then Some ("em", 16.)
        else None
      in
      (match (num, unit) with
      | Some x, Some (u, scale) -> stops := (x, u, scale) :: !stops
      | _ -> ());
      i := !j
    end
    else incr i
  done;
  let stops = List.rev !stops in
  List.exists (fun (x, _, scale) -> x > 0. && x *. scale <= 2.) stops
  ||
  let rec pairs = function
    | (a, u, scale) :: ((b, u', _) :: _ as rest) ->
        (u = u'
        &&
        let d = Float.abs (b -. a) *. scale in
        d > 0. && d <= 2.)
        || pairs rest
    | _ -> false
  in
  pairs stops

let paper_words = [ "paper"; "parchment"; "grain"; "noise"; "notebook" ]

let texture c image size repeat =
  let lower = String.lowercase_ascii image in
  Text.contains (Href.percent_decode lower) "feturbulence"
  || (Text.contains lower "repeating-linear-gradient("
     || Text.contains lower "linear-gradient("
        && (not (Value.none size))
        && not (Text.contains repeat "no-repeat"))
     && thin_lines lower
  || List.exists
       (fun u ->
         if String.starts_with ~prefix:"data:" (String.lowercase_ascii u) then
           match Value.data_payload u with
           | Some p -> Text.contains (String.lowercase_ascii p) "feturbulence"
           | None -> false
         else
           let path = match String.index_opt u '?' with Some k -> String.sub u 0 k | None -> u in
           let name = String.lowercase_ascii (Filename.basename path) in
           List.exists (Text.contains name) paper_words
           ||
           match Ctx.asset_at c u with
           | Some body -> Text.contains (String.lowercase_ascii body) "feturbulence"
           | None -> false)
       (urls image)

(* ── Torn, zigzag and perforated edges ── *)

let one_axis_repeat v =
  Text.contains v "repeat-x" || Text.contains v "repeat-y"
  ||
  match List.filter (( <> ) "") (String.split_on_char ' ' v) with
  | [ "repeat"; "no-repeat" ] | [ "no-repeat"; "repeat" ] -> true
  | _ -> false

let small_tile v =
  match List.filter (( <> ) "") (String.split_on_char ' ' v) with
  | [] -> false
  | ws ->
      List.for_all
        (fun w -> match Value.px w with Some x -> x > 0. && x <= 32. | None -> false)
        (List.filteri (fun k _ -> k < 2) ws)

let diagonal v =
  match String.trim v with
  | "to top left" | "to top right" | "to bottom left" | "to bottom right" | "to left top"
  | "to right top" | "to left bottom" | "to right bottom" ->
      true
  | v when String.ends_with ~suffix:"deg" v -> (
      match float_of_string_opt (String.sub v 0 (String.length v - 3)) with
      | Some a -> Float.abs (Float.rem (Float.abs a) 90. -. 45.) < 1.
      | None -> false)
  | _ -> false

(* A colour stop that does not advance past the one before it, in the same unit. *)
let hard_stop stops =
  let rec go prev unit = function
    | [] -> false
    | stop :: rest -> (
        let ws = List.filter (( <> ) "") (String.split_on_char ' ' stop) in
        let last = match List.rev ws with w :: _ :: _ -> Some w | _ -> None in
        match last with
        | None -> go prev unit rest
        | Some w -> (
            let pos =
              match (Value.percent w, Value.px w) with
              | Some p, _ -> Some (p, "%")
              | _, Some x -> Some (x, if w = "0" && unit <> "" then unit else "length")
              | _ -> None
            in
            match pos with
            | Some (p, u) -> (u = unit && p <= prev) || go p u rest
            | None -> go prev unit rest))
  in
  go 0. "" stops

let paper_edge image size repeat =
  let lower = String.lowercase_ascii image in
  Text.contains lower "gradient("
  &&
  let sizes = Value.split size and repeats = Value.split repeat in
  List.exists
    (fun (k, layer) ->
      let radial = String.starts_with ~prefix:"radial-gradient(" layer in
      (radial || String.starts_with ~prefix:"linear-gradient(" layer)
      &&
      match (String.index_opt layer '(', String.rindex_opt layer ')') with
      | Some o, Some e when e > o ->
          let args = Value.split (String.sub layer (o + 1) (e - o - 1)) in
          let nth l = match List.nth_opt l k with Some x -> x | None -> "" in
          one_axis_repeat (nth repeats)
          && small_tile (nth sizes)
          && (radial
             ||
             match args with
             | first :: stops -> List.length args > 2 && diagonal first && hard_stop stops
             | [] -> false)
      | _ -> false)
    (List.mapi (fun k l -> (k, l)) (Value.split lower))

(* ── The check ── *)

let ground_check =
  Check.page "design.ground"
    ~media:
      (Check.Screen
         "ruled lines and the sheet are a printable's job; its tints answer to printable.look")
    [ ground ] (fun c ->
      if Styles.available c then begin
        let d = Ctx.dom c in
        let n = Dom.length d in
        let reported = Hashtbl.create 8 in
        let report i key m =
          if not (Hashtbl.mem reported key) then begin
            Hashtbl.replace reported key ();
            Ctx.report c ground ~el:i m ~fix
          end
        in
        let warm = Hashtbl.create 16
        and edges = Hashtbl.create 16
        and textures = Hashtbl.create 16 in
        let by_row t v i f =
          let r = Styles.row c v i in
          r >= 0
          &&
          match Hashtbl.find_opt t r with
          | Some x -> x
          | None ->
              let x = f () in
              Hashtbl.replace t r x;
              x
        in
        List.iter
          (fun (v : Styles.variant) ->
            let w, h = Styles.size v in
            let vw = float_of_int w and vh = float_of_int h in
            for i = 0 to n - 1 do
              if (not (Dom.foreign d i)) && (not (Dom.in_template d i)) && not (Dom.closed d i) then begin
                let get = Styles.get c v i in
                let page_ground = Dom.is d i t_html || Dom.is d i t_body || Dom.is d i t_main in
                let x, y, w, h = Styles.box c v i in
                let covers = page_ground || (w >= 0.95 *. vw && h >= 0.95 *. vh) in
                (* Paint nobody sees: invisible, clipped away or off the page. *)
                let unseen () =
                  get Styles.Visibility <> "visible"
                  || String.trim (get Styles.Clip_path) = "inset(50%)"
                  || ((not page_ground) && (x +. w <= 0. || y +. h <= 0.))
                  ||
                  let rec faded p =
                    p >= 0
                    && (float_of_string_opt (Styles.get c v p Styles.Opacity) = Some 0.
                       || faded (Dom.parent d p))
                  in
                  faded i
                in
                (* Cards, bands, panels and highlighted phrases count; swatches and marker
                   lines do not. *)
                let significant () = covers || (w *. h >= 256. && w > 4. && h > 4.) in
                (if
                   by_row warm v i (fun () ->
                       match Color.parse (get Styles.Background_color) with
                       | col :: _ -> Color.warm_light col
                       | [] -> false)
                   && significant ()
                   && not (unseen ())
                 then
                   match Color.parse (get Styles.Background_color) with
                   | first :: _ ->
                       let col = Color.over first Color.white in
                       let hex = Color.to_hex col in
                       report i
                         (Dom.label d i ^ hex)
                         (Printf.sprintf
                            "%s has a prohibited warm-light background %s (OKLCH %.3f %.4f %.1f°)."
                            (Dom.label d i) hex col.l (Color.chroma col) (Color.hue col))
                   | [] -> ());
                if
                  covers
                  && by_row textures v i (fun () ->
                      texture c (get Styles.Background_image) (get Styles.Background_size)
                        (get Styles.Background_repeat))
                  && not (unseen ())
                then
                  report i
                    (Dom.label d i ^ " texture")
                    (Dom.label d i
                   ^ " has a prohibited paper, parchment or notebook ground texture.");
                if
                  by_row edges v i (fun () ->
                      paper_edge (get Styles.Background_image) (get Styles.Background_size)
                        (get Styles.Background_repeat)
                      || paper_edge (get Styles.Mask_image) (get Styles.Mask_size)
                           (get Styles.Mask_repeat))
                  && not (unseen ())
                then
                  report i
                    (Dom.label d i ^ " edge")
                    (Dom.label d i ^ " has a prohibited torn, zigzag or perforated edge.")
              end
            done)
          light
      end)

(* ── design.media: text walls ── *)

let breakers =
  [
    "h1";
    "h2";
    "h3";
    "h4";
    "h5";
    "h6";
    "ul";
    "ol";
    "menu";
    "dl";
    "table";
    "figure";
    "blockquote";
    "details";
    "form";
    "picture";
    "video";
    "canvas";
  ]

let media_check =
  Check.page "design.media" ~media:Check.Both [ media ] (fun c ->
      let d = Ctx.dom c in
      let s = Ctx.Fact.get c Sections.fact in
      let shown i =
        (not (Dom.in_template d i))
        && (not (Dom.closed d i))
        && if Styles.available c then Styles.rendered c Styles.phone i else not (Dom.hidden d i)
      in
      let has_media i =
        (match Dom.name d i with
          | "img" | "picture" | "video" | "canvas" -> not (Dom.foreign d i)
          | "svg" ->
              Dom.foreign d i
              && ((not (Styles.available c))
                 ||
                 let _, _, w, h = Styles.box c Styles.phone i in
                 w > 48. || h > 48.)
          | _ -> false)
        || Text.contains (Styles.get c Styles.phone i Styles.Background_image) "url("
      in
      let name k = match s.list.(k).heading with "" -> "Untitled section" | h -> Text.squash h in
      (* An immersive page carries media in every content section; anywhere in it counts, inside a
         figure or a list too. *)
      let immersive = (Ctx.page c).intensity = Intensity.Immersive in
      let has_any = Array.make (Array.length s.list) false in
      let section = ref (-1) and words = ref 0 and first = ref (-1) and blocked = ref (-1) in
      let flush () =
        if !words > 300 then begin
          let name = name !section in
          Ctx.report c media ~el:!first
            (Printf.sprintf "Section %s has a text wall of %d words in consecutive paragraphs."
               (Text.quote name) !words)
            ~fix:"Break it with a subheading, list, table or a visual, or cut it."
        end;
        words := 0;
        first := -1
      in
      for i = 0 to Dom.length d - 1 do
        let sec = s.of_el.(i) in
        if sec <> !section then begin
          if !section >= 0 then flush ();
          section := sec;
          blocked := -1
        end;
        if sec >= 0 && immersive && (not has_any.(sec)) && shown i && has_media i then
          has_any.(sec) <- true;
        if sec >= 0 && i > !blocked && shown i then begin
          let m = has_media i in
          let tag = if Dom.foreign d i then "" else Dom.name d i in
          if m || List.mem tag breakers then begin
            flush ();
            if List.mem tag breakers || Dom.name d i = "svg" then blocked := Dom.last d i
          end
          else if tag = "p" then begin
            if !first < 0 then first := i;
            words := !words + List.length (Text.words (A11y.visible_text d i))
          end
        end
      done;
      if !section >= 0 then flush ();
      if immersive then
        Array.iteri
          (fun k (sec : Sections.section) ->
            if not has_any.(k) then
              Ctx.report c media ~el:sec.el
                (Printf.sprintf "Immersive section %s has no media." (Text.quote (name k)))
                ~fix:
                  "Add the planned media for this section, or lower intensity in lfm.json to \
                   balanced or restrained.")
          s.list)

let checks = [ ground_check; media_check ]

(* ── Tests ── *)

let%fixture says s rule part = Probe.says ~styled:true checks s rule part
let%fixture quiet s rule = Probe.quiet ~styled:true checks s rule

let%test "ground: warm off-white surfaces and grounds; tiny, hidden and cool ones pass" =
  says "<style>body{background:#fdf6e3}</style><p>x" "design.ground"
    "<body> has a prohibited warm-light background #fdf6e3"
  && says "<style>.card{background:#faf3e0;width:300px;height:100px}</style><div class=card>x</div>"
       "design.ground" "<div.card>"
  && says "<style>mark{background:#fbf3df}</style><p>a <mark>highlighted phrase</mark>"
       "design.ground" "<mark>"
  && quiet "<style>mark{background:#fbf3df}</style><p>a <mark>b</mark>" "design.ground"
  && quiet
       "<style>body{background:#f6f7f9} .sw{background:#faf3e0;width:12px;height:8px}</style><div \
        class=sw></div>"
       "design.ground"
  && quiet
       "<style>.c{background:#faf3e0;width:300px;height:100px;opacity:0}</style><div \
        class=c>x</div>"
       "design.ground"
  && says "<style>body{background:#fdf6e3}</style><p data-reason=\"R1: the brand\">x"
       "design.ground" "warm-light"

let%test "ground: paper textures, ruled lines and torn edges" =
  says "<style>body{background-image:url(/img/paper-texture.jpg)}</style><p>x" "design.ground"
    "paper, parchment"
  && says
       "<style>body{background:url(\"data:image/svg+xml,%3Csvg \
        xmlns='http://www.w3.org/2000/svg'%3E%3Cfilter id='n'%3E%3CfeTurbulence \
        baseFrequency='.8'/%3E%3C/filter%3E%3C/svg%3E\")}</style><p>x"
       "design.ground" "ground texture"
  && says
       "<style>main{background:repeating-linear-gradient(transparent 0 23px,#9cf 23px \
        24px)}</style><main>x</main>"
       "design.ground" "ground texture"
  && says
       "<style>.r{height:40px;background:linear-gradient(135deg,#fff 25%,transparent 25%) 0 0/12px \
        12px repeat-x}</style><div class=r></div>"
       "design.ground" "torn, zigzag or perforated edge"
  && says
       "<style>.t{height:20px;background:radial-gradient(circle,#000 3px,transparent 4px) 0 0/10px \
        10px repeat-x}</style><div class=t></div>"
       "design.ground" "perforated edge"
  && quiet
       "<style>body{background:url(/img/team.jpg)} \
        .band{background:linear-gradient(90deg,#123,#456)}</style><div class=band>x</div><hr>"
       "design.ground"

let%test "media: text walls break at headings, lists and media" =
  let para n = "<p>" ^ String.concat " " (List.init n (fun _ -> "word")) ^ "</p>" in
  says
    ("<main><section><h2>Story</h2>" ^ para 200 ^ para 150 ^ "</section></main>")
    "design.media" "Section \"Story\" has a text wall of 350 words"
  && quiet
       ("<main><section><h2>Story</h2>" ^ para 200 ^ "<h3>Then</h3>" ^ para 150
      ^ "</section></main>")
       "design.media"
  && quiet
       ("<main><section>" ^ para 200 ^ "<img src=/a.png alt=a>" ^ para 150 ^ "</section></main>")
       "design.media"
  && quiet
       ("<main><section>" ^ para 200 ^ "</section><section>" ^ para 150 ^ "</section></main>")
       "design.media"

let%test
    "media: an immersive page shows media in every content section, anywhere in it; other pages \
     need none [budget 200ms: four styled pages]" =
  let found ?(intensity = Intensity.Immersive) s =
    let p = Probe.page ~styled:true s in
    Engine.run (Engine.plan checks) { p with intensity }
    |> List.filter_map (fun (d : Diagnostic.t) ->
        if Rule_id.to_string d.rule = "design.media" then Some d.message else None)
  in
  let img = "<img src=/a.png alt=a width=400 height=300>" in
  let page =
    "<main><section><h2>Story</h2><p>Text.</p></section><section><h2>Gallery</h2><figure>" ^ img
    ^ "</figure></section></main>"
  in
  found page = [ "Immersive section \"Story\" has no media." ]
  && found ~intensity:Balanced page = []
  && found
       ("<main><section><h2>A</h2><ul><li>" ^ img
      ^ "</ul></section><section \
         style=\"background:url(/b.jpg)\"><h2>B</h2><p>y</p></section></main>")
     = []
  && found ("<main><section><h2>Hidden</h2><p>x</p><div hidden>" ^ img ^ "</div></section></main>")
     = [ "Immersive section \"Hidden\" has no media." ]
