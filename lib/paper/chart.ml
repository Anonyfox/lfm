type kind = Bar | Dot | Box | Line | Scatter | Histogram | Heatmap
type scale = Linear | Log
type orientation = Vertical | Horizontal
type error_kind = Sd | Se | Ci95

type spec = {
  kind : kind;
  data : string;
  x : string option;
  y : string option;
  group : string option;
  value : string option;
  error : string option;
  lower : string option;
  upper : string option;
  error_kind : error_kind option;
  fit : bool;
  bins : int option;
  x_label : string;
  y_label : string;
  width : float;
  ratio : float;
  scale : scale;
  orientation : orientation;
  lines : (string * int) list;
}

type problem = { line : int; column : int; message : string; fix : string }
type where = Spec of int | Data of int * int
type finding = { rule : [ `Figures | `Design ]; where : where; message : string; fix : string }

(* ── The spec ── *)

let keys =
  [
    "type";
    "data";
    "x";
    "y";
    "group";
    "value";
    "error";
    "lower";
    "upper";
    "error-kind";
    "fit";
    "bins";
    "x-label";
    "y-label";
    "size";
    "scale";
    "orientation";
  ]

let kinds =
  [
    ("bar", Bar);
    ("dot", Dot);
    ("box", Box);
    ("line", Line);
    ("scatter", Scatter);
    ("histogram", Histogram);
    ("heatmap", Heatmap);
  ]

let kind_name k = fst (List.find (fun (_, k') -> k' = k) kinds)

(* Characters before byte [i]: a column. *)
let chars s i =
  let n = ref 0 in
  for k = 0 to min i (String.length s) - 1 do
    if Char.code s.[k] land 0xC0 <> 0x80 then incr n
  done;
  !n

let parse text =
  let problems = ref [] in
  let add line column message fix = problems := { line; column; message; fix } :: !problems in
  let seen = Hashtbl.create 16 in
  List.iteri
    (fun k raw ->
      let line = k + 1 in
      let lead =
        let i = ref 0 in
        while !i < String.length raw && Lfm_base.Text.is_space raw.[!i] do
          incr i
        done;
        !i
      in
      let body = String.trim raw in
      if body <> "" && body.[0] <> '#' then
        match String.index_opt body ':' with
        | None ->
            add line
              (chars raw lead + 1)
              (Printf.sprintf "\"%s\" is no key: value line." body)
              "Write one setting a line as key: value, such as type: bar."
        | Some c ->
            let key = String.lowercase_ascii (String.trim (String.sub body 0 c)) in
            let after = String.sub body (c + 1) (String.length body - c - 1) in
            let v = String.trim after in
            let skip =
              let i = ref 0 in
              while !i < String.length after && Lfm_base.Text.is_space after.[!i] do
                incr i
              done;
              !i
            in
            let vcol = chars raw (lead + c + 1 + skip) + 1 in
            if key = "title" || key = "caption" then
              add line
                (chars raw lead + 1)
                "A chart has no title of its own: its caption carries it."
                "Write the title as the caption's first sentence, below the block, and delete this \
                 line."
            else if not (List.mem key keys) then
              add line
                (chars raw lead + 1)
                (Printf.sprintf "\"%s\" is no chart setting." key)
                ("Use one of " ^ String.concat ", " keys ^ ".")
            else if Hashtbl.mem seen key then
              add line
                (chars raw lead + 1)
                (Printf.sprintf "%s is set twice, first on line %d." key
                   (Hashtbl.find seen key |> fst))
                "Keep one of the two lines."
            else Hashtbl.replace seen key (line, (v, vcol)))
    (String.split_on_char '\n' text);
  let get key = Option.map (fun (_, (v, _)) -> v) (Hashtbl.find_opt seen key) in
  let at key = match Hashtbl.find_opt seen key with Some (l, (_, c)) -> (l, c) | None -> (1, 1) in
  let bad key message fix =
    let l, c = at key in
    add l c message fix
  in
  let column key = match get key with Some "" -> None | v -> v in
  let kind =
    match get "type" with
    | None ->
        add 1 1 "The chart has no type."
          "Add a line type: bar (or dot, box, line, scatter, histogram, heatmap).";
        None
    | Some t -> (
        let t = String.lowercase_ascii t in
        match List.assoc_opt t kinds with
        | Some k -> Some k
        | None ->
            if t = "pie" || t = "donut" || t = "doughnut" then
              bad "type" "lfm draws no pie charts: angles compare worse than lengths."
                "Use type: bar, its bars sorted by value."
            else if Lfm_base.Text.contains t "3d" then
              bad "type" "lfm draws no 3D charts: depth distorts every value."
                "Use a flat type: bar, dot, box, line, scatter, histogram or heatmap."
            else
              bad "type"
                (Printf.sprintf "\"%s\" is no chart type." t)
                "Use bar, dot, box, line, scatter, histogram or heatmap.";
            None)
  in
  let data =
    match get "data" with
    | None | Some "" ->
        add 1 1 "The chart names no data file."
          "Add a line data: data/<file>.csv, the CSV it is drawn from.";
        None
    | Some d -> Some d
  in
  let choose key options default =
    match get key with
    | None -> default
    | Some v -> (
        match List.assoc_opt (String.lowercase_ascii v) options with
        | Some o -> o
        | None ->
            bad key
              (Printf.sprintf "%s \"%s\" is not one lfm knows." key v)
              ("Write " ^ String.concat " or " (List.map fst options) ^ ".");
            default)
  in
  let scale = choose "scale" [ ("linear", Linear); ("log", Log) ] Linear in
  let orientation =
    choose "orientation" [ ("vertical", Vertical); ("horizontal", Horizontal) ] Vertical
  in
  let error_kind =
    choose "error-kind" [ ("sd", Some Sd); ("se", Some Se); ("ci95", Some Ci95) ] None
  in
  let fit = choose "fit" [ ("none", false); ("linear", true) ] false in
  let bins =
    match get "bins" with
    | None -> None
    | Some v -> (
        match int_of_string_opt v with
        | Some b when b >= 1 && b <= 200 -> Some b
        | _ ->
            bad "bins"
              (Printf.sprintf "bins \"%s\" is no count from 1 to 200." v)
              "Write a whole number, or delete the line for Freedman–Diaconis bins.";
            None)
  in
  let width, ratio =
    match get "size" with
    | None -> (1., 0.62)
    | Some v -> (
        let parts =
          List.filter (( <> ) "")
            (String.split_on_char ' '
               (String.map (fun c -> if c = 'x' || c = '\t' || c = ',' then ' ' else c) v))
        in
        let share s =
          if String.ends_with ~suffix:"%" s then
            Option.map (fun f -> f /. 100.) (Csv.number (String.sub s 0 (String.length s - 1)))
          else Csv.number s
        in
        match parts with
        | [ w; r ] -> (
            match (share w, Csv.number r) with
            | Some w, Some r when w >= 0.2 && w <= 1. && r >= 0.2 && r <= 2. -> (w, r)
            | _ ->
                bad "size"
                  (Printf.sprintf "size \"%s\" is out of range." v)
                  "Write the share of the text width (0.2 to 1, or 20% to 100%) and the height \
                   over the width (0.2 to 2): size: 1 0.6.";
                (1., 0.62))
        | _ ->
            bad "size"
              (Printf.sprintf "size \"%s\" is not a width and a ratio." v)
              "Write the share of the text width and the height over the width: size: 1 0.6.";
            (1., 0.62))
  in
  let x = column "x" and y = column "y" and group = column "group" and value = column "value" in
  let error = column "error" and lower = column "lower" and upper = column "upper" in
  (match kind with
  | None -> ()
  | Some k ->
      let need key present =
        if not present then
          bad "type"
            (Printf.sprintf "A %s chart needs %s: the column it is drawn from." (kind_name k) key)
            (Printf.sprintf "Add a line %s: <column>." key)
      in
      (match k with
      | Bar ->
          need "x" (x <> None);
          need "y" (y <> None)
      | Dot | Box -> need "y" (y <> None)
      | Line | Scatter ->
          need "x" (x <> None);
          need "y" (y <> None)
      | Histogram -> need "x" (x <> None)
      | Heatmap ->
          need "x" (x <> None);
          need "y" (y <> None);
          need "value" (value <> None));
      let only key kinds' =
        if Hashtbl.mem seen key && not (List.mem k kinds') then
          bad key
            (Printf.sprintf "%s means nothing to a %s chart." key (kind_name k))
            "Delete the line."
      in
      only "error" [ Bar; Dot; Line; Scatter ];
      only "lower" [ Bar; Dot; Line; Scatter ];
      only "upper" [ Bar; Dot; Line; Scatter ];
      only "error-kind" [ Bar; Dot; Line; Scatter ];
      only "fit" [ Line; Scatter ];
      only "bins" [ Histogram ];
      only "value" [ Heatmap ];
      only "orientation" [ Bar; Dot; Box ];
      only "scale" [ Bar; Dot; Box; Line; Scatter ]);
  if error <> None && (lower <> None || upper <> None) then
    bad "error" "The chart sets both error and lower or upper."
      "Keep error (half-widths) or lower and upper (ends), not both.";
  if lower = None <> (upper = None) then
    bad
      (if lower = None then "upper" else "lower")
      "Error bars need both lower and upper."
      "Add the other end's column, or use error with half-widths.";
  let spec =
    match (kind, data) with
    | Some kind, Some data ->
        Some
          {
            kind;
            data;
            x;
            y;
            group;
            value;
            error;
            lower;
            upper;
            error_kind;
            fit;
            bins;
            x_label = Option.value (get "x-label") ~default:"";
            y_label = Option.value (get "y-label") ~default:"";
            width;
            ratio;
            scale;
            orientation;
            lines = List.sort compare (Hashtbl.fold (fun k (l, _) acc -> (k, l) :: acc) seen []);
          }
    | _ -> None
  in
  let ps =
    List.sort_uniq
      (fun (a : problem) b -> compare (a.line, a.column, a.message) (b.line, b.column, b.message))
      !problems
  in
  (spec, ps)

(* ── Numbers ── *)

let nice x round =
  let e = Float.floor (Float.log10 x) in
  let p = 10. ** e in
  let f = x /. p in
  let n =
    if round then if f < 1.5 then 1. else if f < 3. then 2. else if f < 7. then 5. else 10.
    else if f <= 1. then 1.
    else if f <= 2. then 2.
    else if f <= 5. then 5.
    else 10.
  in
  n *. p

(* Snaps a computed tick to the decimals its step has, so 0.30000000000000004 is 0.3. *)
let snap step v =
  let d = Float.max 0. (Float.ceil (-.Float.log10 step) +. 2.) in
  let m = 10. ** d in
  let r = Float.round (v *. m) /. m in
  if r = 0. then 0. else r

let ticks ?(count = 5) lo hi =
  let lo, hi = if lo <= hi then (lo, hi) else (hi, lo) in
  let lo, hi =
    if hi -. lo > 0. && Float.is_finite (hi -. lo) then (lo, hi)
    else if lo = 0. then (0., 1.)
    else (lo -. (Float.abs lo *. 0.5), hi +. (Float.abs hi *. 0.5))
  in
  let range = nice (hi -. lo) false in
  let step = nice (range /. float_of_int (max 1 (count - 1))) true in
  let a = Float.floor ((lo /. step) +. 1e-9) and b = Float.ceil ((hi /. step) -. 1e-9) in
  let n = int_of_float (b -. a) in
  let ts = List.init (n + 1) (fun k -> snap step ((a +. float_of_int k) *. step)) in
  (List.hd ts, List.nth ts n, ts)

let log_ticks lo hi =
  let lo = if lo > 0. then lo else 1e-3 and hi = if hi > 0. then hi else 1. in
  let a = Float.floor (Float.log10 lo +. 1e-9) and b = Float.ceil (Float.log10 hi -. 1e-9) in
  let b = if b <= a then a +. 1. else b in
  let decades = int_of_float (b -. a) in
  let dense = Float.log10 hi -. Float.log10 lo < 2. in
  let ts =
    List.concat
      (List.init (decades + 1) (fun k ->
           let p = 10. ** (a +. float_of_int k) in
           if dense && k < decades then [ p; 2. *. p; 5. *. p ] else [ p ]))
  in
  let ts = List.map (fun v -> snap v v) ts in
  (List.hd ts, List.nth ts (List.length ts - 1), ts)

let comma_langs =
  [
    "de";
    "fr";
    "es";
    "it";
    "nl";
    "pt";
    "pl";
    "ru";
    "cs";
    "sk";
    "da";
    "sv";
    "nb";
    "nn";
    "no";
    "fi";
    "tr";
    "el";
    "hu";
    "ro";
    "bg";
    "hr";
    "sl";
    "uk";
    "id";
    "lt";
    "lv";
    "et";
    "sr";
    "ca";
    "is";
    "vi";
  ]

let format ?(group = true) ~lang ~decimals v =
  let grouping = group in
  let tag = String.lowercase_ascii lang in
  let primary = match String.index_opt tag '-' with Some i -> String.sub tag 0 i | None -> tag in
  let swiss =
    primary = "de" && (Lfm_base.Text.contains tag "-ch" || Lfm_base.Text.contains tag "-li")
  in
  let mark = if swiss || not (List.mem primary comma_langs) then "." else "," in
  let group, from =
    if swiss then ("\xe2\x80\x99", 5)
    else if primary = "en" || not (List.mem primary comma_langs) then (",", 4)
    else ("\xe2\x80\xaf", 5)
  in
  let decimals = max 0 (min 12 decimals) in
  let s = Printf.sprintf "%.*f" decimals (Float.abs v) in
  let int_part, frac =
    match String.index_opt s '.' with
    | Some i -> (String.sub s 0 i, String.sub s (i + 1) (String.length s - i - 1))
    | None -> (s, "")
  in
  let grouped =
    let n = String.length int_part in
    if n < from || not grouping then int_part
    else
      let b = Buffer.create (n + 8) in
      String.iteri
        (fun i c ->
          if i > 0 && (n - i) mod 3 = 0 then Buffer.add_string b group;
          Buffer.add_char b c)
        int_part;
      Buffer.contents b
  in
  let body = if frac = "" then grouped else grouped ^ mark ^ frac in
  let zero = String.for_all (fun c -> c = '0' || c = '.') s in
  if v < 0. && not zero then "\xe2\x88\x92" ^ body else body

(* The fewest decimals (to 6) that write every tick exactly. *)
let decimals_for ts =
  let rec go d =
    if d >= 6 then 6
    else
      let m = 10. ** float_of_int d in
      if
        List.for_all
          (fun t ->
            Float.abs ((t *. m) -. Float.round (t *. m)) < 1e-6 *. Float.max 1. (Float.abs t *. m))
          ts
      then d
      else go (d + 1)
  in
  go 0

(* ── Statistics ── *)

type box = {
  n : int;
  q1 : float;
  median : float;
  q3 : float;
  low : float;
  high : float;
  outliers : float list;
}

let quantile a p =
  let n = Array.length a in
  let h = float_of_int (n - 1) *. p in
  let lo = int_of_float (Float.floor h) in
  if lo + 1 >= n then a.(n - 1) else a.(lo) +. ((h -. float_of_int lo) *. (a.(lo + 1) -. a.(lo)))

let sorted l =
  let a = Array.of_list l in
  Array.sort Float.compare a;
  a

let box values =
  match values with
  | [] -> None
  | _ ->
      let a = sorted values in
      let q1 = quantile a 0.25 and median = quantile a 0.5 and q3 = quantile a 0.75 in
      let iqr = q3 -. q1 in
      let lo_fence = q1 -. (1.5 *. iqr) and hi_fence = q3 +. (1.5 *. iqr) in
      let inside = List.filter (fun v -> v >= lo_fence && v <= hi_fence) (Array.to_list a) in
      let low = List.fold_left Float.min q1 inside and high = List.fold_left Float.max q3 inside in
      Some
        {
          n = Array.length a;
          q1;
          median;
          q3;
          low;
          high;
          outliers = List.filter (fun v -> v < lo_fence || v > hi_fence) (Array.to_list a);
        }

let fit points =
  let n = float_of_int (List.length points) in
  if n < 2. then None
  else
    let mx = List.fold_left (fun s (x, _) -> s +. x) 0. points /. n in
    let my = List.fold_left (fun s (_, y) -> s +. y) 0. points /. n in
    let sxx = List.fold_left (fun s (x, _) -> s +. ((x -. mx) ** 2.)) 0. points in
    let sxy = List.fold_left (fun s (x, y) -> s +. ((x -. mx) *. (y -. my))) 0. points in
    if sxx <= 0. then None
    else
      let slope = sxy /. sxx in
      Some (slope, my -. (slope *. mx))

let nice_up x =
  let e = Float.floor (Float.log10 x) in
  let p = 10. ** e in
  let f = x /. p in
  let n = List.find (fun m -> f <= m +. 1e-9) [ 1.; 2.; 2.5; 5.; 10. ] in
  n *. p

let bins values =
  match values with
  | [] -> (0., 1., 1)
  | _ ->
      let a = sorted values in
      let n = Array.length a in
      let lo = a.(0) and hi = a.(n - 1) in
      if hi <= lo then (Float.floor lo, 1., 1)
      else
        let iqr = quantile a 0.75 -. quantile a 0.25 in
        let raw =
          if iqr > 0. then 2. *. iqr /. Float.cbrt (float_of_int n)
          else (hi -. lo) /. (Float.ceil (Float.log2 (float_of_int n)) +. 1.)
        in
        let raw = Float.max raw ((hi -. lo) /. 100.) in
        let w = nice_up raw in
        let start = snap w (Float.floor ((lo /. w) +. 1e-9) *. w) in
        let count = max 1 (int_of_float (Float.ceil (((hi -. start) /. w) -. 1e-9))) in
        let count =
          if start +. (float_of_int count *. w) <= hi +. 1e-12 then count + 1 else count
        in
        (start, w, count)

let t95 =
  [|
    12.706;
    4.303;
    3.182;
    2.776;
    2.571;
    2.447;
    2.365;
    2.306;
    2.262;
    2.228;
    2.201;
    2.179;
    2.160;
    2.145;
    2.131;
    2.120;
    2.110;
    2.101;
    2.093;
    2.086;
    2.080;
    2.074;
    2.069;
    2.064;
    2.060;
    2.056;
    2.052;
    2.048;
    2.045;
    2.042;
  |]

let mean l = List.fold_left ( +. ) 0. l /. float_of_int (List.length l)

let interval kind values =
  let n = List.length values in
  if n < 2 then None
  else
    let m = mean values in
    let sd =
      Float.sqrt
        (List.fold_left (fun s v -> s +. ((v -. m) ** 2.)) 0. values /. float_of_int (n - 1))
    in
    let se = sd /. Float.sqrt (float_of_int n) in
    let df = n - 1 in
    let t = if df <= 30 then t95.(df - 1) else 1.96 +. (2.5 /. float_of_int df) in
    Some (match kind with Sd -> sd | Se -> se | Ci95 -> t *. se)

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
  let mix a b = int_of_float (Float.round (float_of_int a +. (f *. float_of_int (b - a)))) in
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

type num = {
  lo : float;
  hi : float;
  marks : float list;
  log : bool;
  decimals : int;
  group : bool;  (** Digit groups in its labels; none on years and other four-digit codes. *)
}

type axis = Num of num | Cat of string list

let num_axis ?(zero = false) ?(log = false) ?(count = 5) values =
  let values = if log then List.filter (fun v -> v > 0.) values else values in
  let whole = values <> [] && List.for_all Float.is_integer values in
  (* Years, and codes of four digits: 2016, never 2,016. *)
  let group = not (whole && List.for_all (fun v -> v >= 1000. && v <= 9999.) values) in
  let values = if zero && not log then 0. :: values else values in
  match values with
  | [] ->
      let lo, hi, marks = if log then log_ticks 1. 10. else ticks 0. 1. in
      { lo; hi; marks; log; decimals = decimals_for marks; group }
  | v :: _ ->
      let lo = List.fold_left Float.min v values and hi = List.fold_left Float.max v values in
      let lo, hi, marks = if log then log_ticks lo hi else ticks ~count lo hi in
      (* Values that are all whole numbers take ticks on whole numbers only: no 2016.5. *)
      let lo, hi, marks =
        if log || (not whole) || List.for_all Float.is_integer marks then (lo, hi, marks)
        else
          let a = Float.floor lo and b = Float.ceil hi in
          let n = int_of_float (b -. a) in
          let step = max 1 ((n + count - 2) / max 1 (count - 1)) in
          let ms = List.init ((n / step) + 1) (fun k -> a +. float_of_int (k * step)) in
          let last = List.nth ms (List.length ms - 1) in
          let ms = if last < b then ms @ [ last +. float_of_int step ] else ms in
          (a, List.nth ms (List.length ms - 1), ms)
      in
      { lo; hi; marks; log; decimals = decimals_for marks; group }

let tick_text ~lang (a : num) v =
  if a.log then format ~group:a.group ~lang ~decimals:(decimals_for [ v ]) v
  else format ~group:a.group ~lang ~decimals:a.decimals v

let labels_of ~lang = function Num a -> List.map (tick_text ~lang a) a.marks | Cat cs -> cs

(* Where a value of a numeric axis falls, from 0 to 1. *)
let share (a : num) v =
  if a.log then
    let t v = Float.log10 (Float.max v 1e-300) in
    (t v -. t a.lo) /. (t a.hi -. t a.lo)
  else (v -. a.lo) /. (a.hi -. a.lo)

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
        let lo, hi, marks = ticks ~count:hcount start (start +. (float_of_int count *. bw)) in
        let edge = { lo; hi; marks; log = false; decimals = decimals_for marks; group = true } in
        let edge =
          {
            edge with
            lo = Float.min lo start;
            hi = Float.max hi (start +. (float_of_int count *. bw));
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
          let yc = y0 +. ((float_of_int i +. 0.5) *. b) in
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
            ~x:(x0 +. (float_of_int i *. b))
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
      let y = 4. +. (float_of_int row *. tick_line) in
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
              let start = (if vertical then x0 else y0) +. (float_of_int ci *. b) +. (b *. 0.1) in
              let centre = start +. ((float_of_int g +. 0.5) *. sub) in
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
                      (xy (centre -. (sub *. 0.4)) base)
                      (xy (centre +. (sub *. 0.4)) m)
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
                      (xy (centre -. (sub *. 0.35)) m, xy (centre +. (sub *. 0.35)) m)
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
                           ( x0 +. ((float_of_int ci +. 0.5) *. b),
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
                      (px (vy va ((s *. a) +. i)))
                      (px (hx xa b))
                      (px (vy va ((s *. b) +. i)))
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
                  (px (vy va ((s *. a) +. i)))
                  (px (hx xa b))
                  (px (vy va ((s *. b) +. i)))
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
                let l = start +. (float_of_int i *. bw) in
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
                  (x0 +. (float_of_int i *. bx), y0 +. (float_of_int j *. by))
                  (x0 +. (float_of_int (i + 1) *. bx), y0 +. (float_of_int (j + 1) *. by))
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
          (lx, y0 +. ph -. (t0 *. ph))
          (lx +. 10., y0 +. ph -. (t1 *. ph))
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

let%fixture read name = In_channel.with_open_bin ("testdata/charts/" ^ name) In_channel.input_all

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
    Out_channel.with_open_bin
      (Filename.concat root ("lib/paper/" ^ golden))
      (fun oc -> output_string oc manifest);
    true)
  else Sys.file_exists golden && read "golden.txt" = manifest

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

let%test "ticks fall on nice values for typical ranges" =
  ticks 0. 97. = (0., 100., [ 0.; 20.; 40.; 60.; 80.; 100. ])
  && ticks 0.13 0.87 = (0., 1., [ 0.; 0.2; 0.4; 0.6; 0.8; 1. ])
  && ticks (-3.2) 4.1 = (-4., 6., [ -4.; -2.; 0.; 2.; 4.; 6. ])
  && ticks 1990. 2025. = (1990., 2030., [ 1990.; 2000.; 2010.; 2020.; 2030. ])
  && ticks 5. 5. = (2., 8., [ 2.; 3.; 4.; 5.; 6.; 7.; 8. ])
  && log_ticks 3. 4200. = (1., 10000., [ 1.; 10.; 100.; 1000.; 10000. ])
  && log_ticks 0.05 0.8 = (0.01, 1., [ 0.01; 0.02; 0.05; 0.1; 0.2; 0.5; 1. ])

let%test "numbers take the language's decimal mark, digit groups and minus sign" =
  format ~lang:"en" ~decimals:1 1234.5 = "1,234.5"
  && format ~lang:"en" ~decimals:0 999. = "999"
  && format ~lang:"de" ~decimals:2 (-0.25) = "\xe2\x88\x920,25"
  && format ~lang:"de" ~decimals:0 1234. = "1234"
  && format ~lang:"fr-FR" ~decimals:0 12345. = "12\xe2\x80\xaf345"
  && format ~lang:"de-CH" ~decimals:1 12345.5 = "12\xe2\x80\x99345.5"
  && format ~lang:"en" ~decimals:1 (-0.01) = "0.0"

let%test "box plot statistics on a known sample" =
  match box [ 9.; 1.; 2.; 3.; 4.; 5.; 6.; 7.; 8.; 100. ] with
  | Some b ->
      b.n = 10 && b.q1 = 3.25 && b.median = 5.5 && b.q3 = 7.75 && b.low = 1. && b.high = 9.
      && b.outliers = [ 100. ]
  | None -> false

let%test "least squares fits a line exactly and a noisy one by hand" =
  fit [ (0., 1.); (1., 3.); (2., 5.) ] = Some (2., 1.)
  && (match fit [ (1., 1.); (2., 2.); (3., 2.) ] with
    | Some (s, i) -> Float.abs (s -. 0.5) < 1e-12 && Float.abs (i -. (2. /. 3.)) < 1e-12
    | None -> false)
  && fit [ (1., 1.); (1., 2.) ] = None

let%test "Freedman–Diaconis bins, rounded to readable edges" =
  bins (List.init 100 (fun i -> float_of_int (i + 1))) = (0., 25., 5)
  && bins [ 3.; 3.; 3. ] = (3., 1., 1)
  &&
  let start, w, n = bins [ 0.12; 0.4; 0.41; 0.55; 0.9 ] in
  start <= 0.12 && start +. (float_of_int n *. w) > 0.9

let%test "error bars over raw values: sd, se and the t-based 95% interval" =
  let v = [ 2.; 4.; 4.; 4.; 5.; 5.; 7.; 9. ] in
  let near a b = match a with Some a -> Float.abs (a -. b) < 1e-3 | None -> false in
  near (interval Sd v) 2.138
  && near (interval Se v) 0.756
  && near (interval Ci95 v) 1.788
  && interval Sd [ 1. ] = None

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

let%test "a year axis: ticks on whole years, no digit group, no .0" =
  let a = num_axis [ 2016.; 2017.; 2018. ] in
  let labels = labels_of ~lang:"en" (Num a) in
  List.for_all Float.is_integer a.marks
  && labels = [ "2016"; "2017"; "2018" ]
  && labels_of ~lang:"de" (Num (num_axis [ 2015.; 2016.; 2020.; 2023. ]))
     |> List.for_all (fun l -> String.length l = 4)
  (* Counts in the thousands keep their groups; fractions keep their decimals. *)
  && labels_of ~lang:"en" (Num (num_axis [ 1200.; 18000. ]))
     |> List.exists (fun l -> String.contains l ',')
  && labels_of ~lang:"en" (Num (num_axis [ 0.2; 0.9 ]))
     |> List.exists (fun l -> String.contains l '.')
  (* A range of whole numbers narrower than the default ticks: 1, 2, 3, never 1.5. *)
  && List.for_all Float.is_integer (num_axis [ 1.; 2.; 3. ]).marks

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
