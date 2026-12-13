type content = Empty | Const of Value.t | Formula of Ast.t
type entry = { value : Value.t; volatile : bool }
type kept = Seen | Kept of Value.grid * bool

type t = {
  sheets : (string, int) Hashtbl.t;
  content : string -> int -> int -> content;
  keep : string -> int -> int -> int -> int -> bool;
  today : int;
  memo : (int, entry) Hashtbl.t;
  busy : (int, unit) Hashtbl.t;
  mutable cycle : string option;
  unportable : (int, string) Hashtbl.t;
  areas : (int * int * int * int * int, kept) Hashtbl.t;
  (* The flag of the formula being computed: reading a volatile cell or area sets it. *)
  mutable reading : bool ref;
  mutable source : Eval.source;
}

(* One int per cell: the sheet, then 14 bits of column and 21 of row. *)
let key sheet col row = (((sheet lsl 14) lor (col - 1)) lsl 21) lor row

let rec at t name col row =
  match Hashtbl.find_opt t.sheets name with
  | None -> Value.Error Ref
  | Some sheet -> (
      match t.content name col row with
      | Empty -> Blank
      | Const v -> v
      | Formula n -> (
          let k = key sheet col row in
          match Hashtbl.find_opt t.memo k with
          | Some e ->
              if e.volatile then t.reading := true;
              e.value
          | None ->
              if Hashtbl.mem t.busy k then (
                if t.cycle = None then t.cycle <- Some (name ^ "!" ^ Ast.cell_name col row);
                Error Ref)
              else (
                Hashtbl.replace t.busy k ();
                let v, volatile =
                  compute t ~sheet:name ~row n ~on_unportable:(fun why ->
                      if not (Hashtbl.mem t.unportable k) then Hashtbl.replace t.unportable k why)
                in
                Hashtbl.remove t.busy k;
                Hashtbl.replace t.memo k { value = v; volatile };
                v)))

and compute t ~sheet ~row n ~on_unportable =
  let outer = t.reading in
  let flag = ref false in
  t.reading <- flag;
  let v =
    Eval.formula
      {
        source = t.source;
        sheet;
        row;
        today = t.today;
        volatile = flag;
        unportable = on_unportable;
      }
      n
  in
  t.reading <- outer;
  if !flag then outer := true;
  (v, !flag)

and area t sheet c1 r1 c2 r2 =
  let k = (Option.value (Hashtbl.find_opt t.sheets sheet) ~default:(-1), c1, r1, c2, r2) in
  match Hashtbl.find_opt t.areas k with
  | Some (Kept (g, volatile)) ->
      if volatile then t.reading := true;
      g
  | None when not (t.keep sheet c1 r1 c2 r2) ->
      (* Read once so far: the cells mark a volatile reader themselves. *)
      Hashtbl.replace t.areas k Seen;
      Eval.read_area (at t) sheet c1 r1 c2 r2
  | None | Some Seen ->
      let outer = t.reading in
      let flag = ref false in
      t.reading <- flag;
      let g = Eval.read_area (at t) sheet c1 r1 c2 r2 in
      t.reading <- outer;
      if !flag then outer := true;
      Hashtbl.replace t.areas k (Kept (g, !flag));
      g

let create ?(keep = fun _ _ _ _ _ -> false) ~today ~sheets content =
  let index = Hashtbl.create 16 in
  List.iteri (fun i s -> if not (Hashtbl.mem index s) then Hashtbl.replace index s i) sheets;
  let dummy =
    {
      Eval.cell = (fun _ _ _ -> Value.Blank);
      area = (fun _ _ _ _ _ -> Value.grid ~rows:1 ~cols:1 [| Blank |]);
    }
  in
  let t =
    {
      sheets = index;
      content;
      keep;
      today;
      memo = Hashtbl.create 1024;
      busy = Hashtbl.create 16;
      cycle = None;
      unportable = Hashtbl.create 16;
      areas = Hashtbl.create 64;
      reading = ref false;
      source = dummy;
    }
  in
  t.source <- { cell = at t; area = area t };
  t

let value t sheet col row =
  t.reading <- ref false;
  at t sheet col row

let entry t sheet col row =
  match Hashtbl.find_opt t.sheets sheet with
  | Some s -> Hashtbl.find_opt t.memo (key s col row)
  | None -> None

let volatile t sheet col row =
  match entry t sheet col row with Some e -> e.volatile | None -> false

let cycle t = t.cycle

let unportable t sheet col row =
  match Hashtbl.find_opt t.sheets sheet with
  | Some s -> Hashtbl.find_opt t.unportable (key s col row)
  | None -> None

let eval t ~sheet ~row n =
  t.reading <- ref false;
  fst (compute t ~sheet ~row n ~on_unportable:ignore)

let%fixture book ?keep cells =
  let tbl = Hashtbl.create 16 in
  List.iter
    (fun (a, src) ->
      let r = Option.get (Parse.reference a) in
      let content =
        if String.starts_with ~prefix:"=" src then Formula (Result.get_ok (Parse.parse src))
        else Const (match float_of_string_opt src with Some f -> Number f | None -> Text src)
      in
      Hashtbl.replace tbl (Option.value r.sheet ~default:"S", r.cell.col, r.cell.row) content)
    cells;
  create ?keep ~today:46314 ~sheets:[ "S"; "T" ] (fun s c r ->
      Option.value (Hashtbl.find_opt tbl (s, c, r)) ~default:Empty)

let%fixture cells =
  [
    ("A1", "=TODAY()");
    ("A2", "5");
    ("A3", "=A2*2");
    ("A4", "=SUM(A1:A3)");
    ("A5", "=SUM(A2:A3)");
    ("A6", "=SUM(A1:A3)+1");
    ("A7", "=A9");
    ("A8", "=ISNUMBER(A7)");
    ("B1", "=B2");
    ("B2", "=B1");
    ("C1", "=Other!A1");
    ("C2", {|=TRUE&"x"|});
    ("C3", "=T!A1*2");
    ("T!A1", "=A2+1");
    ("T!A2", "=S!A2");
  ]

let%test "each cell computed once over the book; volatility follows TODAY through cells and areas" =
  List.for_all
    (fun keep ->
      let b = book ~keep cells in
      let v = value b "S" in
      v 1 4 = Number 46329.
      && v 1 6 = Number 46330.
      && v 1 5 = Number 15.
      && volatile b "S" 1 4 && volatile b "S" 1 6
      && (not (volatile b "S" 1 5))
      && (not (volatile b "S" 1 3))
      && volatile b "S" 1 1)
    [ (fun _ _ _ _ _ -> false); (fun _ _ _ _ _ -> true) ]

let%test "a formula landing on an empty cell is the number 0" =
  let b = book cells in
  value b "S" 1 7 = Number 0. && value b "S" 1 8 = Logical true && value b "S" 1 9 = Blank

let%test "a cycle is #REF! and named once, by the cell met again" =
  let b = book cells in
  value b "S" 2 1 = Error Ref
  && value b "S" 2 2 = Error Ref
  && cycle b = Some "S!B1"
  &&
  (ignore (value b "S" 2 2);
   cycle b = Some "S!B1")

let%test "references across sheets; an unknown sheet is #REF!" =
  let b = book cells in
  value b "S" 3 1 = Error Ref
  && value b "S" 3 3 = Number 12.
  && value b "T" 1 2 = Number 5.
  && value b "Nope" 1 1 = Error Ref
  && cycle b = None

let%test "what a cell's formula computes differently is kept per cell" =
  let b = book cells in
  ignore (value b "S" 3 2);
  ignore (value b "S" 1 3);
  unportable b "S" 3 2 <> None && unportable b "S" 1 3 = None

let%test "a formula outside the cells reads the book" =
  let b = book cells in
  eval b ~sheet:"S" ~row:1 (Result.get_ok (Parse.parse "=A3+A5")) = Number 25.
