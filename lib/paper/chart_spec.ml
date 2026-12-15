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
