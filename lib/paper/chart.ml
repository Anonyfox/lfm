include Chart_spec
include Chart_axis
include Chart_statistics
include Chart_checks

(* ── Drawing ── *)

let px v =
  let s = Printf.sprintf "%.2f" v in
  let s =
    if String.contains s '.' then (
      let n = ref (String.length s) in
      while s.[!n - 1] = '0' do
        decr n
      done;
      if s.[!n - 1] = '.' then decr n;
      String.sub s 0 !n)
    else s
  in
  if s = "-0" then "0" else s

let escape s =
  let b = Buffer.create (String.length s) in
  String.iter
    (function
      | '&' -> Buffer.add_string b "&amp;"
      | '<' -> Buffer.add_string b "&lt;"
      | '>' -> Buffer.add_string b "&gt;"
      | '"' -> Buffer.add_string b "&quot;"
      | c -> Buffer.add_char b c)
    s;
  Buffer.contents b

let pt = 4. /. 3.
let tick_fs = 7. *. pt
let label_fs = 8. *. pt

(* A generous width of text at a size: no font is measured here, so labels get room to spare. *)
let text_width s fs =
  let n = ref 0 in
  String.iter (fun c -> if Char.code c land 0xC0 <> 0x80 then incr n) s;
  float_of_int !n *. fs *. 0.58

let cell (r : Csv.row) = function Some k -> r.cells.(k) | None -> ""
let num_cell (r : Csv.row) = function Some k -> Csv.number r.cells.(k) | None -> None

let render ?(theme = Lfm_office.Theme.base) ~lang ~width spec (csv : Csv.t) =
  let rows = csv.rows and col c = Option.bind c (Csv.column csv) in
  let w = Float.round (width *. spec.width) in
  let h = Float.round (w *. spec.ratio) in
  let xk = col spec.x and yk = col spec.y and gk = col spec.group and vk = col spec.value in
  let ek = col spec.error and lk = col spec.lower and uk = col spec.upper in
  let groups =
    match gk with Some k -> distinct (List.map (fun r -> cell r (Some k)) rows) | None -> [ "" ]
  in
  let groups = if groups = [] then [ "" ] else groups in
  let ng = List.length groups in
  let stroke_kind = match spec.kind with Line | Scatter | Dot -> true | _ -> false in
  let colour i =
    if ng = 1 then "#0072B2"
    else
      let pal = if stroke_kind then List.filter (( <> ) "#F0E442") wong @ [ "#999999" ] else wong in
      List.nth pal (i mod List.length pal)
  in
  let log = spec.scale = Log in
  let svg = Buffer.create 4096 and html = Buffer.create 2048 in
  let el fmt = Printf.bprintf svg fmt in
  let errors_of rows values m =
    match (ek, lk, uk) with
    | Some _, _, _ -> (
        match List.filter_map (fun r -> num_cell r ek) rows with
        | [] -> None
        | es ->
            let e = mean es in
            Some (m -. e, m +. e))
    | None, Some _, Some _ -> (
        match
          ( List.filter_map (fun r -> num_cell r lk) rows,
            List.filter_map (fun r -> num_cell r uk) rows )
        with
        | [], _ | _, [] -> None
        | ls, us -> Some (mean ls, mean us))
    | _ -> (
        match spec.error_kind with
        | Some k -> Option.map (fun e -> (m -. e, m +. e)) (interval k values)
        | None -> None)
  in
  (* Category charts: each (category, group) cell's rows and values. *)
  let cats =
    match spec.kind with
    | Bar | Dot | Box | Line | Heatmap -> (
        match xk with
        | Some k -> distinct (List.map (fun r -> cell r (Some k)) rows)
        | None -> [ "" ])
    | _ -> []
  in
  let cell_rows c g =
    List.filter
      (fun r ->
        (xk = None || cell r xk = c) && (gk = None || cell r gk = g) && num_cell r yk <> None)
      rows
  in
  let cell_values c g = List.filter_map (fun r -> num_cell r yk) (cell_rows c g) in
  (* The axes: [h] drawn along the bottom, [v] up the side. *)
  let value_extent () =
    List.concat_map
      (fun c ->
        List.concat_map
          (fun g ->
            let vs = cell_values c g in
            if vs = [] then []
            else
              let m = mean vs in
              let e =
                match errors_of (cell_rows c g) vs m with Some (a, b) -> [ a; b ] | None -> []
              in
              match spec.kind with Bar -> m :: e | Box -> vs | _ -> (m :: e) @ vs)
          groups)
      cats
  in
  let x_text = match xk with Some k -> Csv.kind csv k = Csv.Text | None -> false in
  let hist =
    lazy
      (let vs = List.filter_map (fun r -> num_cell r xk) rows in
       let start, bw, count =
         match spec.bins with
         | Some n -> (
             match vs with
             | [] -> (0., 1., n)
             | v :: _ ->
                 let lo = List.fold_left Float.min v vs and hi = List.fold_left Float.max v vs in
                 (lo, (if hi > lo then (hi -. lo) /. float_of_int n else 1.), n))
         | None -> bins vs
       in
       let counts =
         List.map
           (fun g ->
             let a = Array.make count 0 in
             List.iter
               (fun r ->
                 match num_cell r xk with
                 | Some v when gk = None || cell r gk = g ->
                     let i = int_of_float (Float.floor (((v -. start) /. bw) +. 1e-9)) in
                     let i = max 0 (min (count - 1) i) in
                     a.(i) <- a.(i) + 1
                 | _ -> ())
               rows;
             a)
           groups
       in
       (start, bw, count, counts))
  in
  let hcount = max 3 (min 7 (int_of_float (w /. 70.)))
  and vcount = max 3 (min 6 (int_of_float (h /. 40.))) in
  let haxis, vaxis, hlabel, vlabel =
    match spec.kind with
    | Bar | Dot | Box ->
        let value =
          Num
            (num_axis ~zero:(spec.kind = Bar) ~log
               ~count:(if spec.orientation = Vertical then vcount else hcount)
               (value_extent ()))
        in
        if spec.orientation = Vertical then (Cat cats, value, spec.x_label, spec.y_label)
        else (value, Cat cats, spec.y_label, spec.x_label)
    | Line ->
        let ys = value_extent () in
        let ha =
          if x_text || xk = None then Cat cats
          else Num (num_axis ~count:hcount (List.filter_map (fun r -> num_cell r xk) rows))
        in
        (ha, Num (num_axis ~log ~count:vcount ys), spec.x_label, spec.y_label)
    | Scatter ->
        let ys =
          List.concat_map
            (fun r ->
              match num_cell r yk with
              | Some y when num_cell r xk <> None ->
                  y :: (match errors_of [ r ] [ y ] y with Some (a, b) -> [ a; b ] | None -> [])
              | _ -> [])
            rows
        in
        ( Num
            (num_axis ~count:hcount
               (List.filter_map
                  (fun r -> if num_cell r yk <> None then num_cell r xk else None)
                  rows)),
          Num (num_axis ~log ~count:vcount ys),
          spec.x_label,
          spec.y_label )
    | Histogram ->
        let start, bw, count, counts = Lazy.force hist in
        let top = List.fold_left (fun m a -> Array.fold_left max m a) 1 counts in
        let lo, hi, marks = ticks ~count:hcount start (Float.fma (float_of_int count) bw start) in
        let edge = { lo; hi; marks; log = false; decimals = decimals_for marks; group = true } in
        let edge =
          {
            edge with
            lo = Float.min lo start;
            hi = Float.max hi (Float.fma (float_of_int count) bw start);
          }
        in
        let _, chi, cmarks = ticks ~count:vcount 0. (float_of_int top) in
        let cmarks = List.filter (fun m -> Float.is_integer m) cmarks in
        ( Num edge,
          Num { lo = 0.; hi = chi; marks = cmarks; log = false; decimals = 0; group = true },
          spec.x_label,
          spec.y_label )
    | Heatmap ->
        let rows =
          match yk with Some k -> distinct (List.map (fun r -> cell r (Some k)) rows) | None -> []
        in
        (Cat cats, Cat rows, spec.x_label, spec.y_label)
  in
  let heat =
    lazy
      (let vs = List.filter_map (fun r -> num_cell r vk) rows in
       let lo, hi =
         match vs with
         | [] -> (0., 1.)
         | v :: _ -> (List.fold_left Float.min v vs, List.fold_left Float.max v vs)
       in
       let lo, hi, marks = ticks ~count:4 lo hi in
       { lo; hi; marks; log = false; decimals = decimals_for marks; group = true })
  in
  (* Margins, from the labels they hold. *)
  let tick_line = tick_fs *. 1.2 and label_line = label_fs *. 1.25 in
  let vlabels = labels_of ~lang vaxis and hlabels = labels_of ~lang haxis in
  let widest l = List.fold_left (fun m s -> Float.max m (text_width s tick_fs)) 0. l in
  let vcat_cap = w *. 0.3 in
  let vtick_w =
    match vaxis with Cat _ -> Float.min vcat_cap (widest vlabels) | _ -> widest vlabels
  in
  let legend_items = if ng > 1 then List.mapi (fun i g -> (colour i, g)) groups else [] in
  let swatch = tick_fs *. 0.8 in
  let legend_rows =
    let rows = ref [] and cur = ref [] and x = ref 0. in
    List.iter
      (fun (c, g) ->
        let iw = swatch +. 4. +. text_width g tick_fs +. 10. in
        if !cur <> [] && !x +. iw > w then (
          rows := List.rev !cur :: !rows;
          cur := [];
          x := 0.);
        cur := (!x, c, g) :: !cur;
        x := !x +. iw)
      legend_items;
    if !cur <> [] then rows := List.rev !cur :: !rows;
    List.rev !rows
  in
  (* Room for half the top tick label above the plot, under the legend. *)
  let top = 4. +. (float_of_int (List.length legend_rows) *. tick_line) +. (tick_line /. 2.) in
  let left = 2. +. (if vlabel = "" then 0. else label_line +. 2.) +. vtick_w +. 6. in
  let heat_legend_w =
    if spec.kind = Heatmap then
      let a = Lazy.force heat in
      12. +. 10. +. 4. +. widest (List.map (tick_text ~lang a) a.marks)
    else 0.
  in
  let right =
    match haxis with
    | Num _ ->
        Float.max 6. ((text_width (List.nth hlabels (List.length hlabels - 1)) tick_fs /. 2.) +. 2.)
        +. heat_legend_w
    | _ -> 6. +. heat_legend_w
  in
  let pw0 = Float.max 10. (w -. left -. right) in
  let two_lines =
    match haxis with
    | Cat cs -> cs <> [] && widest cs > pw0 /. float_of_int (List.length cs)
    | _ -> false
  in
  let bottom =
    2. +. 5.
    +. (tick_line *. if two_lines then 2. else 1.)
    +. if hlabel = "" then 0. else label_line +. 2.
  in
  let x0 = left and y0 = top in
  let pw = Float.max 10. (w -. left -. right) and ph = Float.max 10. (h -. top -. bottom) in
  let hx a v = x0 +. (share a v *. pw) and vy a v = y0 +. ph -. (share a v *. ph) in
  let band n = function `H -> pw /. float_of_int (max 1 n) | `V -> ph /. float_of_int (max 1 n) in
  let ink = theme.ink and grid = theme.stroke in
  let thin = px (0.5 *. pt) and mid = px (0.75 *. pt) and thick = px (1. *. pt) in
  let label ?(align = "center") ?(extra = "") ~fs ~x ~y ~bw text =
    Printf.bprintf html
      "<div \
       style=\"position:absolute;left:%spx;top:%spx;width:%spx;text-align:%s;font-size:%spx;line-height:1.2;%s\">%s</div>"
      (px x) (px y) (px bw) align (px fs) extra text
  in
  (* Grid and axes. *)
  (match vaxis with
  | Num a when spec.kind <> Heatmap ->
      List.iter
        (fun m ->
          let y = vy a m in
          el "<line x1=\"%s\" y1=\"%s\" x2=\"%s\" y2=\"%s\" stroke=\"%s\" stroke-width=\"%s\"/>"
            (px x0) (px y)
            (px (x0 +. pw))
            (px y) grid thin;
          el "<line x1=\"%s\" y1=\"%s\" x2=\"%s\" y2=\"%s\" stroke=\"%s\" stroke-width=\"%s\"/>"
            (px (x0 -. 3.))
            (px y) (px x0) (px y) ink mid;
          label ~align:"right" ~fs:tick_fs ~x:0.
            ~y:(y -. (tick_line /. 2.))
            ~bw:(x0 -. 6.)
            (escape (tick_text ~lang a m)))
        a.marks
  | Cat cs ->
      let b = band (List.length cs) `V in
      List.iteri
        (fun i c ->
          let yc = Float.fma (float_of_int i +. 0.5) b y0 in
          label ~align:"right" ~fs:tick_fs
            ~x:(x0 -. 6. -. vtick_w)
            ~y:(yc -. (tick_line /. 2.))
            ~bw:vtick_w (escape c))
        cs
  | _ -> ());
  (match haxis with
  | Num a ->
      List.iter
        (fun m ->
          let x = hx a m in
          if spec.kind = Scatter || spec.kind = Line then
            el "<line x1=\"%s\" y1=\"%s\" x2=\"%s\" y2=\"%s\" stroke=\"%s\" stroke-width=\"%s\"/>"
              (px x) (px y0) (px x)
              (px (y0 +. ph))
              grid thin;
          el "<line x1=\"%s\" y1=\"%s\" x2=\"%s\" y2=\"%s\" stroke=\"%s\" stroke-width=\"%s\"/>"
            (px x)
            (px (y0 +. ph))
            (px x)
            (px (y0 +. ph +. 3.))
            ink mid;
          let t = tick_text ~lang a m in
          let tw = text_width t tick_fs +. 4. in
          label ~fs:tick_fs ~x:(x -. (tw /. 2.)) ~y:(y0 +. ph +. 5.) ~bw:tw (escape t))
        a.marks
  | Cat cs ->
      let b = band (List.length cs) `H in
      List.iteri
        (fun i c ->
          label ~fs:tick_fs
            ~x:(Float.fma (float_of_int i) b x0)
            ~y:(y0 +. ph +. 5.)
            ~bw:b
            ~extra:(if two_lines then "" else "white-space:nowrap;")
            (escape c))
        cs);
  if spec.kind <> Heatmap then begin
    el "<line x1=\"%s\" y1=\"%s\" x2=\"%s\" y2=\"%s\" stroke=\"%s\" stroke-width=\"%s\"/>" (px x0)
      (px y0) (px x0)
      (px (y0 +. ph))
      ink mid;
    el "<line x1=\"%s\" y1=\"%s\" x2=\"%s\" y2=\"%s\" stroke=\"%s\" stroke-width=\"%s\"/>" (px x0)
      (px (y0 +. ph))
      (px (x0 +. pw))
      (px (y0 +. ph))
      ink mid
  end;
  (* Axis labels. *)
  if hlabel <> "" then
    label ~fs:label_fs ~x:x0
      ~y:(h -. 2. -. label_line)
      ~bw:pw ~extra:(Printf.sprintf "color:%s;" ink) (escape hlabel);
  if vlabel <> "" then
    label ~fs:label_fs ~x:2. ~y:(y0 +. ph) ~bw:ph
      ~extra:"white-space:nowrap;transform:rotate(-90deg);transform-origin:0 0;" (escape vlabel);
  (* Legend. *)
  List.iteri
    (fun row items ->
      let y = Float.fma (float_of_int row) tick_line 4. in
      List.iter
        (fun (x, c, g) ->
          let x = x +. x0 in
          let x =
            if x +. swatch +. 4. +. text_width g tick_fs > w then
              Float.max 0. (w -. swatch -. 4. -. text_width g tick_fs)
            else x
          in
          el "<rect x=\"%s\" y=\"%s\" width=\"%s\" height=\"%s\" fill=\"%s\"/>" (px x)
            (px (y +. ((tick_line -. swatch) /. 2.)))
            (px swatch) (px swatch) c;
          label ~align:"left" ~fs:tick_fs
            ~x:(x +. swatch +. 4.)
            ~y
            ~bw:(text_width g tick_fs +. 4.)
            ~extra:"white-space:nowrap;" (escape g))
        items)
    legend_rows;
  (* Marks. *)
  let error_bar xy a lo hi cap =
    let (xa, ya), (xb, yb) = (xy a lo, xy a hi) in
    el "<line x1=\"%s\" y1=\"%s\" x2=\"%s\" y2=\"%s\" stroke=\"%s\" stroke-width=\"%s\"/>" (px xa)
      (px ya) (px xb) (px yb) ink mid;
    if xa = xb then (
      el "<line x1=\"%s\" y1=\"%s\" x2=\"%s\" y2=\"%s\" stroke=\"%s\" stroke-width=\"%s\"/>"
        (px (xa -. cap))
        (px ya)
        (px (xa +. cap))
        (px ya) ink mid;
      el "<line x1=\"%s\" y1=\"%s\" x2=\"%s\" y2=\"%s\" stroke=\"%s\" stroke-width=\"%s\"/>"
        (px (xb -. cap))
        (px yb)
        (px (xb +. cap))
        (px yb) ink mid)
    else (
      el "<line x1=\"%s\" y1=\"%s\" x2=\"%s\" y2=\"%s\" stroke=\"%s\" stroke-width=\"%s\"/>" (px xa)
        (px (ya -. cap))
        (px xa)
        (px (ya +. cap))
        ink mid;
      el "<line x1=\"%s\" y1=\"%s\" x2=\"%s\" y2=\"%s\" stroke=\"%s\" stroke-width=\"%s\"/>" (px xb)
        (px (yb -. cap))
        (px xb)
        (px (yb +. cap))
        ink mid)
  in
  let rect (xa, ya) (xb, yb) attrs =
    el "<rect x=\"%s\" y=\"%s\" width=\"%s\" height=\"%s\" %s/>"
      (px (Float.min xa xb))
      (px (Float.min ya yb))
      (px (Float.abs (xb -. xa)))
      (px (Float.abs (yb -. ya)))
      attrs
  in
  (match (spec.kind, haxis, vaxis) with
  | (Bar | Dot | Box), _, _ ->
      let value = match (haxis, vaxis) with Num a, _ | _, Num a -> a | _ -> num_axis [] in
      let vertical = spec.orientation = Vertical in
      let b = band (List.length cats) (if vertical then `H else `V) in
      let sub = b *. 0.8 /. float_of_int ng in
      (* [xy c v]: the point at offset [c] along the category axis and value [v]. *)
      let xy c v = if vertical then (c, vy value v) else (hx value v, c) in
      List.iteri
        (fun ci c ->
          List.iteri
            (fun g gname ->
              let start =
                Float.fma b 0.1 (Float.fma (float_of_int ci) b (if vertical then x0 else y0))
              in
              let centre = Float.fma (float_of_int g +. 0.5) sub start in
              let vs = cell_values c gname in
              let col = colour g in
              if vs <> [] then begin
                let m = mean vs in
                let err = errors_of (cell_rows c gname) vs m in
                match spec.kind with
                | Bar ->
                    let base =
                      if value.log then value.lo else Float.max value.lo (Float.min 0. value.hi)
                    in
                    rect
                      (xy (Float.fma (-.sub) 0.4 centre) base)
                      (xy (Float.fma sub 0.4 centre) m)
                      (Printf.sprintf "fill=\"%s\"" col);
                    Option.iter
                      (fun (lo, hi) -> error_bar xy centre lo hi (Float.min 3. (sub *. 0.2)))
                      err
                | Dot ->
                    let r = 2.2 in
                    let placed = ref [] in
                    let sorted_vs = List.sort Float.compare vs in
                    List.iter
                      (fun v ->
                        let x, y = xy centre v in
                        let along = if vertical then y else x in
                        let limit = sub *. 0.4 in
                        let rec try_off k =
                          let off =
                            (if k mod 2 = 0 then 1. else -1.)
                            *. float_of_int ((k + 1) / 2)
                            *. r *. 1.1
                          in
                          if Float.abs off > limit then 0.
                          else if
                            List.exists
                              (fun (o, a) -> Float.hypot (o -. off) (a -. along) < 2. *. r)
                              !placed
                          then try_off (k + 1)
                          else off
                        in
                        let off = try_off 0 in
                        placed := (off, along) :: !placed;
                        let cx, cy = if vertical then (x +. off, y) else (x, y +. off) in
                        el
                          "<circle cx=\"%s\" cy=\"%s\" r=\"%s\" fill=\"%s\" fill-opacity=\"0.75\"/>"
                          (px cx) (px cy) (px r) col)
                      sorted_vs;
                    let (ax, ay), (bx, by) =
                      (xy (Float.fma (-.sub) 0.35 centre) m, xy (Float.fma sub 0.35 centre) m)
                    in
                    el
                      "<line x1=\"%s\" y1=\"%s\" x2=\"%s\" y2=\"%s\" stroke=\"%s\" \
                       stroke-width=\"%s\"/>"
                      (px ax) (px ay) (px bx) (px by) ink thick;
                    Option.iter
                      (fun (lo, hi) -> error_bar xy centre lo hi (Float.min 3. (sub *. 0.2)))
                      err
                | _ -> (
                    match box vs with
                    | None -> ()
                    | Some s ->
                        let half = sub *. 0.3 in
                        rect
                          (xy (centre -. half) s.q1)
                          (xy (centre +. half) s.q3)
                          (Printf.sprintf
                             "fill=\"%s\" fill-opacity=\"0.25\" stroke=\"%s\" stroke-width=\"%s\""
                             col col mid);
                        let line (a, b) (c, d) wdt =
                          el
                            "<line x1=\"%s\" y1=\"%s\" x2=\"%s\" y2=\"%s\" stroke=\"%s\" \
                             stroke-width=\"%s\"/>"
                            (px a) (px b) (px c) (px d) col wdt
                        in
                        line (xy (centre -. half) s.median) (xy (centre +. half) s.median) thick;
                        line (xy centre s.q3) (xy centre s.high) mid;
                        line (xy centre s.q1) (xy centre s.low) mid;
                        line
                          (xy (centre -. (half /. 2.)) s.high)
                          (xy (centre +. (half /. 2.)) s.high)
                          mid;
                        line
                          (xy (centre -. (half /. 2.)) s.low)
                          (xy (centre +. (half /. 2.)) s.low)
                          mid;
                        List.iter
                          (fun o ->
                            let x, y = xy centre o in
                            el
                              "<circle cx=\"%s\" cy=\"%s\" r=\"1.8\" fill=\"none\" stroke=\"%s\" \
                               stroke-width=\"%s\"/>"
                              (px x) (px y) col mid)
                          s.outliers)
              end)
            groups)
        cats
  | Line, ha, Num va ->
      List.iteri
        (fun g gname ->
          let col = colour g in
          let points =
            match ha with
            | Num xa ->
                let xs =
                  List.sort_uniq Float.compare
                    (List.filter_map
                       (fun r -> if gk = None || cell r gk = gname then num_cell r xk else None)
                       rows)
                in
                List.filter_map
                  (fun xv ->
                    let rows =
                      List.filter
                        (fun r ->
                          (gk = None || cell r gk = gname)
                          && num_cell r xk = Some xv
                          && num_cell r yk <> None)
                        rows
                    in
                    let vs = List.filter_map (fun r -> num_cell r yk) rows in
                    if vs = [] then None
                    else
                      let m = mean vs in
                      Some (hx xa xv, m, errors_of rows vs m))
                  xs
            | _ ->
                let b = band (List.length cats) `H in
                List.concat
                  (List.mapi
                     (fun ci c ->
                       let vs = cell_values c gname in
                       if vs = [] then []
                       else
                         let m = mean vs in
                         [
                           ( Float.fma (float_of_int ci +. 0.5) b x0,
                             m,
                             errors_of (cell_rows c gname) vs m );
                         ])
                     cats)
          in
          let points = if log then List.filter (fun (_, m, _) -> m > 0.) points else points in
          if List.length points > 1 then
            el
              "<polyline points=\"%s\" fill=\"none\" stroke=\"%s\" stroke-width=\"%s\" \
               stroke-linejoin=\"round\"/>"
              (String.concat " " (List.map (fun (x, m, _) -> px x ^ "," ^ px (vy va m)) points))
              col thick;
          List.iter
            (fun (x, m, err) ->
              Option.iter (fun (lo, hi) -> error_bar (fun c v -> (c, vy va v)) x lo hi 2.5) err;
              el "<circle cx=\"%s\" cy=\"%s\" r=\"2\" fill=\"%s\"/>" (px x) (px (vy va m)) col)
            points;
          if spec.fit then
            match ha with
            | Num xa -> (
                let pts =
                  List.filter_map
                    (fun r ->
                      match (num_cell r xk, num_cell r yk) with
                      | Some a, Some b when gk = None || cell r gk = gname -> Some (a, b)
                      | _ -> None)
                    rows
                in
                match fit pts with
                | Some (s, i) ->
                    let xs = List.map fst pts in
                    let a = List.fold_left Float.min (List.hd xs) xs
                    and b = List.fold_left Float.max (List.hd xs) xs in
                    el
                      "<line x1=\"%s\" y1=\"%s\" x2=\"%s\" y2=\"%s\" stroke=\"%s\" \
                       stroke-width=\"%s\" stroke-dasharray=\"4 2\"/>"
                      (px (hx xa a))
                      (px (vy va (Float.fma s a i)))
                      (px (hx xa b))
                      (px (vy va (Float.fma s b i)))
                      col mid
                | None -> ())
            | _ -> ())
        groups
  | Scatter, Num xa, Num va ->
      List.iteri
        (fun g gname ->
          let col = colour g in
          let pts =
            List.filter_map
              (fun r ->
                match (num_cell r xk, num_cell r yk) with
                | Some a, Some b when (gk = None || cell r gk = gname) && ((not log) || b > 0.) ->
                    Some (r, a, b)
                | _ -> None)
              rows
          in
          List.iter
            (fun (r, a, b) ->
              Option.iter
                (fun (lo, hi) -> error_bar (fun c v -> (c, vy va v)) (hx xa a) lo hi 2.)
                (errors_of [ r ] [ b ] b);
              el "<circle cx=\"%s\" cy=\"%s\" r=\"2.2\" fill=\"%s\" fill-opacity=\"0.8\"/>"
                (px (hx xa a))
                (px (vy va b))
                col)
            pts;
          if spec.fit then
            match fit (List.map (fun (_, a, b) -> (a, b)) pts) with
            | Some (s, i) ->
                let xs = List.map (fun (_, a, _) -> a) pts in
                let a = List.fold_left Float.min (List.hd xs) xs
                and b = List.fold_left Float.max (List.hd xs) xs in
                el
                  "<line x1=\"%s\" y1=\"%s\" x2=\"%s\" y2=\"%s\" stroke=\"%s\" \
                   stroke-width=\"%s\"/>"
                  (px (hx xa a))
                  (px (vy va (Float.fma s a i)))
                  (px (hx xa b))
                  (px (vy va (Float.fma s b i)))
                  col thick
            | None -> ())
        groups
  | Histogram, Num xa, Num ca ->
      let start, bw, _, counts = Lazy.force hist in
      List.iteri
        (fun g a ->
          let opacity = if ng > 1 then "0.55" else "1" in
          Array.iteri
            (fun i n ->
              if n > 0 then
                let l = Float.fma (float_of_int i) bw start in
                rect
                  (hx xa l, vy ca 0.)
                  (hx xa (l +. bw), vy ca (float_of_int n))
                  (Printf.sprintf
                     "fill=\"%s\" fill-opacity=\"%s\" stroke=\"#FFFFFF\" stroke-width=\"%s\""
                     (colour g) opacity thin))
            a)
        counts
  | Heatmap, Cat xs, Cat ys ->
      let a = Lazy.force heat in
      let bx = band (List.length xs) `H and by = band (List.length ys) `V in
      List.iteri
        (fun j yv ->
          List.iteri
            (fun i xv ->
              let vs =
                List.filter_map
                  (fun r -> if cell r xk = xv && cell r yk = yv then num_cell r vk else None)
                  rows
              in
              if vs <> [] then
                rect
                  (Float.fma (float_of_int i) bx x0, Float.fma (float_of_int j) by y0)
                  (Float.fma (float_of_int (i + 1)) bx x0, Float.fma (float_of_int (j + 1)) by y0)
                  (Printf.sprintf "fill=\"%s\"" (sequential (share a (mean vs)))))
            xs)
        ys;
      (* The scale's legend: a bar of 32 steps, its ticks to the right. *)
      let lx = x0 +. pw +. 12. in
      let steps = 32 in
      for k = 0 to steps - 1 do
        let t0 = float_of_int k /. float_of_int steps
        and t1 = float_of_int (k + 1) /. float_of_int steps in
        rect
          (lx, Float.fma (-.t0) ph (y0 +. ph))
          (lx +. 10., Float.fma (-.t1) ph (y0 +. ph))
          (Printf.sprintf "fill=\"%s\"" (sequential ((t0 +. t1) /. 2.)))
      done;
      List.iter
        (fun m ->
          let y = y0 +. ph -. (share a m *. ph) in
          el "<line x1=\"%s\" y1=\"%s\" x2=\"%s\" y2=\"%s\" stroke=\"%s\" stroke-width=\"%s\"/>"
            (px (lx +. 10.))
            (px y)
            (px (lx +. 13.))
            (px y) ink mid;
          label ~align:"left" ~fs:tick_fs ~x:(lx +. 15.)
            ~y:(y -. (tick_line /. 2.))
            ~bw:(w -. lx -. 15.)
            ~extra:"white-space:nowrap;"
            (escape (tick_text ~lang a m)))
        a.marks
  | _ -> ());
  let family =
    if theme.text = "" then "sans-serif" else Printf.sprintf "'%s', sans-serif" theme.text
  in
  Printf.sprintf
    "<div class=\"lfm-chart\" \
     style=\"position:relative;width:%spx;height:%spx;font-family:%s;color:%s;overflow:hidden\"><svg \
     width=\"%s\" height=\"%s\" viewBox=\"0 0 %s %s\" xmlns=\"http://www.w3.org/2000/svg\" \
     aria-hidden=\"true\" style=\"position:absolute;left:0;top:0\">%s</svg>%s</div>"
    (px w) (px h) (escape family) ink (px w) (px h) (px w) (px h) (Buffer.contents svg)
    (Buffer.contents html)

(* ── Tests ── *)

let%fixture in_tree f = Lfm_base.Fs.fixture_tree "testdata" f
let%fixture read name = in_tree @@ fun () -> Lfm_base.Fs.read_exn ("testdata/charts/" ^ name)

let%fixture spec_of text =
  match parse text with
  | Some s, [] -> s
  | _, ps -> failwith (String.concat "; " (List.map (fun (p : problem) -> p.message) ps))

(* One chart of each kind, drawn from the fixtures. *)
let%fixture gallery =
  [
    ( "bar",
      "type: bar\n\
       data: data/summary.csv\n\
       x: condition\n\
       y: mean\n\
       error: sd\n\
       error-kind: sd\n\
       y-label: Concentration (mg/L)" );
    ( "bar-raw",
      "type: bar\n\
       data: data/doses.csv\n\
       x: dose\n\
       y: response\n\
       group: sex\n\
       error-kind: ci95\n\
       y-label: Response (mg/L)" );
    ( "dot",
      "type: dot\n\
       data: data/doses.csv\n\
       x: dose\n\
       y: response\n\
       group: sex\n\
       error-kind: se\n\
       y-label: Response (mg/L)" );
    ( "box",
      "type: box\n\
       data: data/doses.csv\n\
       x: dose\n\
       y: response\n\
       y-label: Response (mg/L)\n\
       orientation: horizontal\n\
       size: 80% 0.5" );
    ( "line",
      "type: line\n\
       data: data/growth.csv\n\
       x: day\n\
       y: od\n\
       group: strain\n\
       error-kind: sd\n\
       x-label: Time (d)\n\
       y-label: Optical density (OD600)\n\
       scale: log" );
    ( "scatter",
      "type: scatter\n\
       data: data/body.csv\n\
       x: height\n\
       y: weight\n\
       group: group\n\
       fit: linear\n\
       x-label: Height (cm)\n\
       y-label: Weight (kg)" );
    ( "histogram",
      "type: histogram\ndata: data/doses.csv\nx: response\nx-label: Response (mg/L)\ny-label: Count"
    );
    ( "heatmap",
      "type: heatmap\ndata: data/genes.csv\nx: sample\ny: gene\nvalue: expression\nsize: 0.7 0.6" );
  ]

let%fixture draw ?(lang = "en") text =
  let s = spec_of text in
  let csv, _ = Csv.parse (read (Filename.basename s.data)) in
  render ~lang ~width:480. s csv

let%test "every chart type draws the same bytes twice, as its golden manifest pins them" =
  let drawn = List.map (fun (name, text) -> (name, draw text, draw text)) gallery in
  let manifest =
    String.concat ""
      (List.map
         (fun (name, a, _) ->
           Printf.sprintf "%s %d %s\n" name (String.length a)
             (String.sub (Digest.to_hex (Digest.string a)) 0 16))
         drawn)
  in
  let golden = "testdata/charts/golden.txt" in
  List.for_all
    (fun (_, a, b) ->
      a = b
      && String.starts_with ~prefix:"<div class=\"lfm-chart\"" a
      && Lfm_base.Text.contains a "<svg"
      && not (Lfm_base.Text.contains a "nan"))
    drawn
  &&
  if Sys.getenv_opt "LFM_UPDATE_GOLDEN" = Some "1" then (
    let root = Option.value (Sys.getenv_opt "DUNE_SOURCEROOT") ~default:"../../../.." in
    Lfm_base.Fs.write_atomic (Filename.concat root ("lib/paper/" ^ golden)) manifest;
    true)
  else Lfm_base.Fs.exists golden && read "golden.txt" = manifest

let%test "each kind draws its marks" =
  let has name sub = Lfm_base.Text.contains (draw (List.assoc name gallery)) sub in
  has "bar" "<rect" && has "dot" "<circle" && has "box" "fill-opacity=\"0.25\""
  && has "line" "<polyline" && has "scatter" "<circle" && has "histogram" "<rect"
  && has "heatmap" (sequential (0.5 /. 32.))
  && has "scatter" ">Height (cm)<" && has "dot" ">Female<"

let%test "numbers on the axes are written as the paper's language writes them" =
  let de = draw ~lang:"de" (List.assoc "scatter" gallery) in
  Lfm_base.Text.contains de ">0,5<"
  || (Lfm_base.Text.contains de ">160<" && not (Lfm_base.Text.contains de ">1.5<"))

(* The findings of a spec over a CSV: each finding's rule and message. *)
let%fixture findings spec csv =
  List.map (fun f -> (f.rule, f.message)) (check (spec_of spec) (fst (Csv.parse csv)))

let%fixture any sub fs = List.exists (fun (_, m) -> Lfm_base.Text.contains m sub) fs
let%fixture rows n f = String.concat "" (List.init n f)

let%test "a named column the data lacks is an error; one it has is quiet" =
  let csv = "a,b\nx,1\n" in
  (match findings "type: bar\ndata: d.csv\nx: a\ny: c\ny-label: Mass (g)" csv with
    | [ (`Figures, m) ] ->
        Lfm_base.Text.contains m "\"c\"" && Lfm_base.Text.contains m "\"a\" and \"b\""
    | _ -> false)
  && findings "type: bar\ndata: d.csv\nx: a\ny: b\ny-label: Mass (g)" csv = []

let%test "a cell that is no number is an error at its place; an empty cell is missing data" =
  let spec = "type: scatter\ndata: d.csv\nx: a\ny: b\nx-label: Age (y)\ny-label: Mass (g)" in
  (match check (spec_of spec) (fst (Csv.parse "a,b\n1,2\n2,n/a\n")) with
    | [ { rule = `Figures; where = Data (3, 3); _ } ] -> true
    | _ -> false)
  && findings spec "a,b\n1,2\n2,\n" = []

let%test "a numeric axis label needs a unit unless it counts or compares" =
  let spec label = "type: scatter\ndata: d.csv\nx: a\ny: b\nx-label: Age (y)\ny-label: " ^ label in
  let csv = "a,b\n1,2\n2,3\n" in
  any "gives no unit" (findings (spec "Mass") csv)
  && findings (spec "Mass [g]") csv = []
  && findings (spec "Number of cells") csv = []
  && findings (spec "Proportion") csv = []
  && any "has no label" (findings "type: scatter\ndata: d.csv\nx: a\ny: b\nx-label: Age (y)" csv)

let%test "more than eight groups is too many colours; eight is not" =
  let spec =
    "type: scatter\ndata: d.csv\nx: a\ny: b\ngroup: g\nx-label: Age (y)\ny-label: Mass (g)"
  in
  let csv n = "a,b,g\n" ^ rows n (fun i -> Printf.sprintf "%d,%d,G%d\n" i i i) in
  any "9 groups" (findings spec (csv 9)) && findings spec (csv 8) = []

let%test "bars over fewer than ten values a group ask for dots; ten are quiet" =
  let spec = "type: bar\ndata: d.csv\nx: a\ny: b\ny-label: Mass (g)" in
  let csv n =
    "a,b\n" ^ rows (2 * n) (fun i -> Printf.sprintf "%s,%d\n" (if i mod 2 = 0 then "P" else "Q") i)
  in
  any "holds 9" (findings spec (csv 9))
  && findings spec (csv 10) = []
  && findings spec "a,b\nP,1\nQ,2\n" = []

let%test "error bars must say what they show" =
  let spec extra = "type: bar\ndata: d.csv\nx: a\ny: b\nerror: e\ny-label: Mass (g)" ^ extra in
  let csv = "a,b,e\nP,1,0.2\nQ,2,0.3\n" in
  any "do not say what they show" (findings (spec "") csv)
  && findings (spec "\nerror-kind: se") csv = []

let%test "a log scale over a value at or below zero is flagged; positive values are not" =
  let spec =
    "type: scatter\ndata: d.csv\nx: a\ny: b\nscale: log\nx-label: Age (y)\ny-label: Mass (g)"
  in
  any "line 3 of d.csv: 0" (findings spec "a,b\n1,2\n2,0\n")
  && findings spec "a,b\n1,2\n2,0.1\n" = []

(* Laid out by the engine that prints the paper: every label of a chart stays inside its frame,
   and the page prints as a PDF the proof reads back as laid out. *)
let%test
    "a chart lays out and prints with its labels inside the frame [budget 600ms: two charts styled \
     and one printed and rendered back]" =
  let page chart =
    Printf.sprintf
      {|<!doctype html><html lang="en"><head><title>Chart</title><style>body{margin:0;font:10pt sans-serif} body>section{width:210mm;height:297mm;padding:20mm;box-sizing:border-box}</style></head><body><section><figure style="margin:0">%s<figcaption>Figure 1. Response by dose.</figcaption></figure></section></body></html>|}
      chart
  in
  let pages =
    List.map (fun name -> (name, page (draw (List.assoc name gallery)))) [ "dot"; "box" ]
  in
  let inside =
    match
      Lfm_native.Style.compute ~print:(794, 1123) ~props:[ "display" ]
        (List.map
           (fun (k, html) -> (k, { Lfm_native.Style.html; base = "https://x.dev/"; sheets = [] }))
           pages)
    with
    | Ok docs ->
        List.for_all
          (fun (_, r) ->
            match r with
            | Error _ -> false
            | Ok doc ->
                let n = Lfm_native.Style.elements doc in
                let frame = ref None and labels = ref [] in
                for i = 0 to n - 1 do
                  match Lfm_native.Style.name doc i with
                  | "div" when !frame = None ->
                      frame := Some (Lfm_native.Style.box doc ~variant:0 i)
                  | "div" -> labels := i :: !labels
                  | _ -> ()
                done;
                let fx, fy, fw, fh = Option.get !frame in
                let texts = Lfm_native.Style.texts doc ~variant:0 in
                let runs =
                  Array.to_list texts
                  |> List.concat_map (fun (t : Lfm_native.Style.text) -> Array.to_list t.runs)
                  |> List.filter (fun (r : Lfm_native.Style.run) -> List.mem r.owner !labels)
                in
                List.length runs >= 10
                && List.for_all
                     (fun (r : Lfm_native.Style.run) ->
                       r.x >= fx -. 0.5
                       && r.y >= fy -. 0.5
                       && r.x +. r.w <= fx +. fw +. 0.5
                       && r.y +. r.h <= fy +. fh +. 0.5)
                     runs)
          docs
    | Error _ -> false
  in
  inside
  &&
  match
    Lfm_native.Print.pdf ~preview_scale:0.25 ~files:[]
      ~paper:{ px = (794, 1123); pt = (595.28, 841.89) }
      [
        ( (),
          {
            Lfm_native.Print.html = List.assoc "dot" pages;
            base = "https://x.dev/";
            title = "Chart";
            lang = "en";
            author = "";
            subject = "";
            outline = [];
            previews = [];
          } );
      ]
  with
  | Ok [ ((), Ok p) ] -> p.pages = 1 && List.for_all (fun s -> s < 0.01) p.proof
  | _ -> false

let%test "a line chart over years draws year labels as written" =
  let csv, _ = Csv.parse "year,hours\n2016,38.5\n2017,38.1\n2018,37.9\n" in
  match parse "type: line\ndata: d.csv\nx: year\ny: hours\nx-label: Year\ny-label: Hours (h)" with
  | Some spec, [] ->
      let html = render ~lang:"en" ~width:400. spec csv in
      Lfm_base.Text.contains html ">2016<"
      && Lfm_base.Text.contains html ">2018<"
      && (not (Lfm_base.Text.contains html "2,016"))
      && (not (Lfm_base.Text.contains html "2016.5"))
      && check spec csv = []
  | _ -> false
