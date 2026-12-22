module M = Lfm_lang.Markdown
module Utf8 = Lfm_base.Utf8

type faces = { text : Sfnt.face option; bold : Sfnt.face option; head : Sfnt.face option }

let faces fonts (theme : Theme.t) =
  let bold family =
    match
      List.find_opt (fun (f : Fonts.face) -> f.face.slot = Sfnt.Bold) (Fonts.of_family fonts family)
    with
    | Some f -> Some f.face
    | None -> Fonts.regular fonts family
  in
  let heading = if theme.heading = "" then theme.text else theme.heading in
  { text = Fonts.regular fonts theme.text; bold = bold theme.text; head = bold heading }

let measure ~tabular = function None -> fun _ -> 0.5 | Some f -> Sfnt.advance ~tabular f

(* The widest word of a cell, in em. A word runs on across runs of another look; only a space or a
   line break ends it (a no-break space does not). *)
let word ~plain ~bold (cell : M.inline list) =
  let widest = ref 0. and w = ref 0. in
  let stop () =
    widest := Float.max !widest !w;
    w := 0.
  in
  List.iter
    (fun (r : M.inline) ->
      if r.break then stop ();
      let em = if r.bold then bold else plain in
      let n = String.length r.text in
      let i = ref 0 in
      while !i < n do
        let d = String.get_utf_8_uchar r.text !i in
        i := !i + Uchar.utf_decode_length d;
        let u = Uchar.utf_decode_uchar d in
        match Uchar.to_int u with 0x20 | 0x09 | 0x0A -> stop () | _ -> w := !w +. em u
      done)
    cell;
  stop ();
  !widest

(* Room for what the advances leave out: the rules beside a cell, and programs' own rounding. *)
let slack = 1.02

(* [need] cut down to a total of 1: every column keeps its need up to a level they share. *)
let level need =
  let sorted = List.sort Float.compare (Array.to_list need) in
  let rec go left n = function
    | [] -> infinity
    | x :: rest ->
        let even = left /. float n in
        if x <= even then go (left -. x) (n - 1) rest else even
  in
  let top = go 1. (Array.length need) sorted in
  Array.map (Float.min top) need

let fit share need =
  if Array.fold_left ( +. ) 0. need >= 1. then level need
  else begin
    let n = Array.length share in
    let held = Array.make n false in
    let rec settle () =
      let left = ref 1. and free = ref 0. in
      Array.iteri
        (fun i s -> if held.(i) then left := !left -. need.(i) else free := !free +. s)
        share;
      let scale = !left /. !free in
      let more = ref false in
      Array.iteri
        (fun i s ->
          if (not held.(i)) && s *. scale < need.(i) then begin
            held.(i) <- true;
            more := true
          end)
        share;
      if !more then settle ()
      else Array.mapi (fun i s -> if held.(i) then need.(i) else s *. scale) share
    in
    settle ()
  end

let shares f ~size ~head_size ~pad ~width (t : M.table) =
  let n = List.length t.align in
  let line = Array.make n 0. and need = Array.make n 0. in
  let row ~size ~plain ~bold cells =
    List.iteri
      (fun i c ->
        if i < n then begin
          line.(i) <- Float.max line.(i) (Float.min (float (Utf8.length (M.plain c))) 36.);
          need.(i) <- Float.max need.(i) (word ~plain:(plain i) ~bold:(bold i) c *. size)
        end)
      cells
  in
  let head = measure ~tabular:false f.head in
  row ~size:head_size ~plain:(fun _ -> head) ~bold:(fun _ -> head) t.head;
  (* Columns of numbers are set in tabular figures. *)
  let numeric = Array.init n (M.numeric t) in
  let set face =
    let plain = measure ~tabular:false face and tabular = measure ~tabular:true face in
    fun i -> if numeric.(i) then tabular else plain
  in
  let plain = set f.text and bold = set f.bold in
  List.iter (row ~size ~plain ~bold) t.rows;
  let line = Array.map (fun x -> Float.max x 6. +. 3.) line in
  let total = Array.fold_left ( +. ) 0. line in
  let share = Array.map (fun x -> x /. total) line in
  let need = Array.map (fun w -> ((w *. slack) +. (2. *. pad)) /. width) need in
  let fits = ref true in
  Array.iteri (fun i s -> if s < need.(i) then fits := false) share;
  Array.to_list (if !fits then share else fit share need)

(* The cells' side padding in a document, mm: print.ml's CSS and docx.ml's cell margins. *)
let cell_pad = 1.5

let on_paper f (m : Theme.metrics) ~width t =
  let pt mm = mm *. 72. /. 25.4 in
  shares f ~size:m.theme.base ~head_size:(m.small +. 0.5) ~pad:(pt cell_pad) ~width:(pt width) t

(* ── Tests ── *)

let%fixture table ?(head = [ "A"; "B"; "C" ]) rows =
  let cells = List.map (fun s -> if s = "" then [] else [ M.run s ]) in
  { M.align = List.map (fun _ -> None) head; head = cells head; rows = List.map cells rows }

let%fixture bare () = { text = None; bold = None; head = None }
let%fixture share ~width t = shares (bare ()) ~size:10. ~head_size:10. ~pad:4. ~width t
let%fixture near a b = Float.abs (a -. b) < 1e-9

let%test "the longest lines share the table" =
  match
    share ~width:480.
      (table ~head:[ "Item"; "Qty" ]
         [ [ "A long description of the item that goes on"; "3" ]; [ "short"; "12" ] ])
  with
  | [ a; b ] -> near a (39. /. 48.) && near b (9. /. 48.)
  | _ -> false

(* Nine letters at 5 pt and the padding are 53.9 pt, where the longest lines gave them 42. *)
let%test "a column is as wide as its one long word, the others give the room" =
  let row = [ "Barhocker mit Lehne, dunkel gebeizt"; "gebraucht"; "3.600" ] in
  match share ~width:200. (table [ row ]) with
  | [ a; b; c ] ->
      near b (((45. *. slack) +. 8.) /. 200.) && c *. 200. >= 25. +. 8. && near (a +. b +. c) 1.
  | _ -> false

let%test "a word runs on across bold and no-break spaces, and ends at a space or a break" =
  let w = word ~plain:(fun _ -> 1.) ~bold:(fun _ -> 2.) in
  let bold s = { (M.run s) with bold = true } in
  w [ M.run "ab"; bold "cd"; M.run "e f" ] = 7.
  && w [ M.run "12\u{00A0}kg" ] = 5.
  && w [ M.run "abc"; { (M.run "de") with break = true } ] = 3.

let%test "words wider than the table: the longest gives way, the others keep theirs" =
  match share ~width:200. (table [ [ String.make 80 'x'; "gebraucht"; "gut" ] ]) with
  | [ a; b; c ] ->
      near b (((45. *. slack) +. 8.) /. 200.)
      && near c (((15. *. slack) +. 8.) /. 200.)
      && near (a +. b +. c) 1.
  | _ -> false

let%prop "shares are positive, one a column, and sum to 1 [budget 100ms: 300 tables]" =
  let open Fennec_hunt_prop.Gen in
  let cell = string_size ~gen:(oneof_list [ 'a'; 'W'; '7'; ' '; '-' ]) (int_range 0 60) in
  Fennec_hunt_prop.forall ~count:300
    ~print:(fun rows -> String.concat " / " (List.map (String.concat " | ") rows))
    (list_size (int_range 0 6) (list_size (return 3) cell))
    (fun rows ->
      let s = share ~width:300. (table rows) in
      List.length s = 3
      && List.for_all (fun x -> x > 0.) s
      && Float.abs (List.fold_left ( +. ) (-1.) s) < 1e-6)
