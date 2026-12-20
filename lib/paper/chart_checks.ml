open Chart_spec
open Chart_axis

let wong =
  [ "#000000"; "#E69F00"; "#56B4E9"; "#009E73"; "#F0E442"; "#0072B2"; "#D55E00"; "#CC79A7" ]

let viridis =
  [|
    (0x44, 0x01, 0x54);
    (0x48, 0x28, 0x78);
    (0x3E, 0x4A, 0x89);
    (0x31, 0x68, 0x8E);
    (0x26, 0x82, 0x8E);
    (0x1F, 0x9E, 0x89);
    (0x35, 0xB7, 0x79);
    (0x6D, 0xCD, 0x59);
    (0xB4, 0xDE, 0x2C);
    (0xFD, 0xE7, 0x25);
  |]

let sequential t =
  let t = if Float.is_nan t then 0. else Float.max 0. (Float.min 1. t) in
  let n = Array.length viridis - 1 in
  let p = t *. float_of_int n in
  let i = min (n - 1) (int_of_float p) in
  let f = p -. float_of_int i in
  let (r0, g0, b0), (r1, g1, b1) = (viridis.(i), viridis.(i + 1)) in
  let mix a b = int_of_float (Float.round (Float.fma f (float_of_int (b - a)) (float_of_int a))) in
  Printf.sprintf "#%02X%02X%02X" (mix r0 r1) (mix g0 g1) (mix b0 b1)

(* ── Findings ── *)

let units_free =
  [
    "n";
    "count";
    "counts";
    "number";
    "no.";
    "frequency";
    "proportion";
    "ratio";
    "fraction";
    "share";
    "percent";
    "percentage";
    "index";
    "score";
    "rank";
    "probability";
    "odds";
    "year";
    "rate";
    "z";
    "anzahl";
    "anteil";
    "häufigkeit";
    "verhältnis";
    "quote";
    "wahrscheinlichkeit";
    "jahr";
    "nombre";
    "fréquence";
    "année";
    "número";
    "frecuencia";
    "proporción";
    "año";
  ]

let has_unit label =
  let has_pair o c =
    match String.index_opt label o with
    | Some i -> ( match String.index_from_opt label i c with Some j -> j > i + 1 | None -> false)
    | None -> false
  in
  has_pair '(' ')' || has_pair '[' ']' || String.contains label '%'
  ||
  let words =
    List.filter (( <> ) "")
      (String.split_on_char ' '
         (String.map
            (fun c -> if c = ',' || c = ':' || c = ';' || c = '-' || c = '/' then ' ' else c)
            (String.lowercase_ascii label)))
  in
  List.exists (fun w -> List.mem w units_free) words

let line_of spec key = Option.value (List.assoc_opt key spec.lines) ~default:1

let english_list = function
  | [] -> "none"
  | [ a ] -> a
  | l ->
      let r = List.rev l in
      String.concat ", " (List.rev (List.tl r)) ^ " and " ^ List.hd r

(* Distinct values in the order they first appear. *)
let distinct l =
  let seen = Hashtbl.create 16 in
  List.filter
    (fun v ->
      if Hashtbl.mem seen v then false
      else (
        Hashtbl.replace seen v ();
        true))
    l

let check spec (csv : Csv.t) =
  let out = ref [] in
  let add rule where message fix = out := { rule; where; message; fix } :: !out in
  let named =
    List.filter_map
      (fun (key, c) -> Option.map (fun c -> (key, c)) c)
      [
        ("x", spec.x);
        ("y", spec.y);
        ("group", spec.group);
        ("value", spec.value);
        ("error", spec.error);
        ("lower", spec.lower);
        ("upper", spec.upper);
      ]
  in
  let present =
    List.filter
      (fun (key, c) ->
        if Csv.column csv c <> None then true
        else (
          add `Figures
            (Spec (line_of spec key))
            (Printf.sprintf
               "The chart's %s names the column \"%s\", which %s does not have; its columns are %s."
               key c spec.data
               (english_list (List.map (Printf.sprintf "\"%s\"") (Array.to_list csv.header))))
            (Printf.sprintf "Name one of the file's columns in %s, or add the column to the file."
               key);
          false))
      named
  in
  let numeric_keys =
    match spec.kind with
    | Bar | Dot | Box -> [ "y"; "error"; "lower"; "upper" ]
    | Line ->
        let x_text =
          match Option.bind spec.x (Csv.column csv) with
          | Some k -> Csv.kind csv k = Csv.Text
          | None -> false
        in
        (if x_text then [] else [ "x" ]) @ [ "y"; "error"; "lower"; "upper" ]
    | Scatter -> [ "x"; "y"; "error"; "lower"; "upper" ]
    | Histogram -> [ "x" ]
    | Heatmap -> [ "value" ]
  in
  let values = Hashtbl.create 8 in
  List.iter
    (fun (key, c) ->
      if List.mem key numeric_keys then begin
        let k = Option.get (Csv.column csv c) in
        let ok, bad = Csv.numbers csv k in
        Hashtbl.replace values key ok;
        List.iteri
          (fun i (p : Csv.problem) ->
            if i < 3 then
              add `Figures
                (Data (p.line, p.column))
                (Printf.sprintf "%s: %s, and the chart needs numbers in its %s." spec.data p.message
                   key)
                "Write a number there with a point as decimal mark (1.5, -2, 3e-4), or leave the \
                 cell empty for a missing value.")
          bad;
        let more = List.length bad - 3 in
        if more > 0 then
          add `Figures
            (Spec (line_of spec key))
            (Printf.sprintf "%d more cells of \"%s\" in %s are not numbers." more c spec.data)
            "Fix them as the ones above: numbers with a point, or empty cells."
      end)
    present;
  let numeric key = Hashtbl.mem values key in
  let axis key label label_key =
    if numeric key then
      if String.trim label = "" then
        add `Design
          (Spec (line_of spec key))
          (Printf.sprintf "The %s axis shows numbers but has no label." key)
          (Printf.sprintf "Add %s: the quantity and its unit, such as \"Dose (mg/kg)\"." label_key)
      else if not (has_unit label) then
        add `Design
          (Spec (line_of spec label_key))
          (Printf.sprintf "The %s label \"%s\" gives no unit." key label)
          "Add the unit in parentheses or brackets, such as \"Time (s)\"; a count or a ratio needs \
           none."
  in
  (match spec.kind with
  | Bar | Dot | Box | Line | Scatter ->
      axis "y" spec.y_label "y-label";
      if spec.kind <> Bar && spec.kind <> Dot && spec.kind <> Box then
        axis "x" spec.x_label "x-label"
  | Histogram -> axis "x" spec.x_label "x-label"
  | Heatmap -> ());
  let column_of key = Option.bind (List.assoc_opt key present) (Csv.column csv) in
  (match column_of "group" with
  | Some g ->
      let groups =
        distinct (List.filter (( <> ) "") (List.map (fun (r : Csv.row) -> r.cells.(g)) csv.rows))
      in
      let n = List.length groups in
      if n > 8 then
        add `Design
          (Spec (line_of spec "group"))
          (Printf.sprintf
             "The chart has %d groups; eight colours are as many as readers tell apart." n)
          "Show at most eight: merge the small groups into one, or split the chart into panels."
  | None -> ());
  (if spec.kind = Bar then
     match (column_of "y", Hashtbl.find_opt values "y") with
     | Some _, Some ok ->
         let lines = List.map fst ok in
         let cell (r : Csv.row) =
           ( (match column_of "x" with Some k -> r.cells.(k) | None -> ""),
             match column_of "group" with Some k -> r.cells.(k) | None -> "" )
         in
         let counts = Hashtbl.create 16 in
         List.iter
           (fun (r : Csv.row) ->
             if List.mem r.line lines then
               Hashtbl.replace counts (cell r)
                 (1 + Option.value (Hashtbl.find_opt counts (cell r)) ~default:0))
           csv.rows;
         let ns = Hashtbl.fold (fun _ n acc -> n :: acc) counts [] in
         let raw = ns <> [] && List.for_all (fun n -> n > 1) ns in
         let smallest = List.fold_left min max_int ns in
         if raw && smallest < 10 then
           add `Design
             (Spec (line_of spec "type"))
             (Printf.sprintf
                "Bars hide the values of small samples: the smallest group holds %d (Weissgerber \
                 et al. 2015)."
                smallest)
             "Write type: dot to show every value with its mean, or type: box."
     | _ -> ());
  if (spec.error <> None || spec.lower <> None) && spec.error_kind = None then
    add `Design
      (Spec (line_of spec (if spec.error <> None then "error" else "lower")))
      "The error bars do not say what they show."
      "Add error-kind: sd, se or ci95, and name it with n in the caption.";
  (if spec.scale = Log then
     let key = match spec.kind with Histogram | Heatmap -> "" | _ -> "y" in
     match Hashtbl.find_opt values key with
     | Some ok -> (
         match List.filter (fun (_, v) -> v <= 0.) ok with
         | [] -> ()
         | (line, v) :: _ as bad ->
             add `Design
               (Spec (line_of spec "scale"))
               (Printf.sprintf
                  "A log scale cannot show %d value%s at or below zero (line %d of %s: %s)."
                  (List.length bad)
                  (if List.length bad = 1 then "" else "s")
                  line spec.data
                  (format ~lang:"en" ~decimals:(decimals_for [ v ]) v))
               "Use scale: linear, or chart a quantity that is always positive.")
     | None -> ());
  List.rev !out

let%test "viridis runs from purple to yellow" =
  sequential 0. = "#440154" && sequential 1. = "#FDE725" && sequential 2. = "#FDE725"

let%test "the spec reads every key and places each problem at its line and column" =
  (match
     parse
       "# doses\n\
        type: Bar\n\
        data: data/d.csv\n\
        x: dose\n\
        y: r\n\
        size: 50% 0.4\n\
        scale: log\n\
        orientation: horizontal"
   with
    | Some s, [] ->
        s.kind = Bar && s.data = "data/d.csv" && s.width = 0.5 && s.ratio = 0.4 && s.scale = Log
        && s.orientation = Horizontal
        && List.assoc "y" s.lines = 5
    | _ -> false)
  &&
  let positions text = List.map (fun (p : problem) -> (p.line, p.column)) (snd (parse text)) in
  positions "type: pie\ndata: d.csv" = [ (1, 7) ]
  && positions "type: bar\ndata: d.csv\nx: a\ny: b\ntitle: Doses" = [ (5, 1) ]
  && positions "type: bar\ndata: d.csv\nx: a\ny: b\n  colour: red" = [ (5, 3) ]
  && positions "type: bar\ndata: d.csv\nx: a\ny: b\ny: c" = [ (5, 1) ]
  && positions "type: bar\ndata: d.csv\nx: a\ny: b\nsize: 3 9" = [ (5, 7) ]
  && positions "type: bar\ndata: d.csv\nx: a" = [ (1, 7) ]
  && positions "type: box\ndata: d.csv\ny: a\nbins: 4" = [ (4, 7) ]
  && fst (parse "data: d.csv") = None
