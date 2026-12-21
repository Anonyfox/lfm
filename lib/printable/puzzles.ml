module V = Lfm_tmpl.Value

type result = (V.t, string * string) Stdlib.result

let ints l = V.List (List.map (fun i -> V.Int i) l)
let strs l = V.List (List.map (fun s -> V.Str s) l)

(* Items once each, trimmed, compared without case, in the order given. *)
let unique items =
  let seen = Hashtbl.create 16 in
  List.filter_map
    (fun it ->
      let it = String.trim it in
      let k = Lfm_base.Utf8.lowercase it in
      if it = "" || Hashtbl.mem seen k then None
      else (
        Hashtbl.replace seen k ();
        Some it))
    items

(* ── Bingo ── *)

(* Whether a card, as item indices with [-1] for the free centre, has a full row, column or
   diagonal among the called items. *)
let has_line (card : int array array) called =
  let n = Array.length card in
  let on i j = card.(i).(j) < 0 || called.(card.(i).(j)) in
  let line f =
    let ok = ref true in
    for k = 0 to n - 1 do
      if !ok && not (f k) then ok := false
    done;
    !ok
  in
  let any = ref false in
  for i = 0 to n - 1 do
    if (not !any) && (line (on i) || line (fun k -> on k i)) then any := true
  done;
  !any || line (fun k -> on k k) || line (fun k -> on k (n - 1 - k))

(* The median call that completes the first line on any card, over 101 simulated games. *)
let first_win r cards items =
  let results =
    List.init 101 (fun _ ->
        let called = Array.make items false in
        let order = Rng.perm r items in
        let rec go n =
          if n >= items then n
          else (
            called.(order.(n)) <- true;
            if List.exists (fun c -> has_line c called) cards then n + 1 else go (n + 1))
        in
        go 0)
  in
  List.nth (List.sort compare results) 50

let bingo items ~count ~size ~free ~seed =
  let items = Array.of_list (unique items) in
  let n = Array.length items in
  let centre = free && size mod 2 = 1 in
  let need = (size * size) - if centre then 1 else 0 in
  if size < 3 || size > 7 then
    Error (Printf.sprintf "bingo cards of %d×%d; size takes 3 to 7." size size, "Use size=5.")
  else if count < 1 || count > 5000 then
    Error (Printf.sprintf "bingo deals %d cards; count takes 1 to 5000." count, "Deal fewer cards.")
  else if n < need + 2 then
    Error
      ( Printf.sprintf "bingo has %d distinct items for %d per card, so cards would barely differ."
          n need,
        Printf.sprintf "Give at least %d items." (need + 2) )
  else
    let r = Rng.make seed and uses = Array.make n 0 and seen = Hashtbl.create count in
    let rec deal k acc =
      if k > count then Ok (List.rev acc)
      else
        let rec pick attempt =
          if attempt > 200 then None
          else
            (* Least-used items first, ties broken at random: the deal stays balanced. *)
            let order = Rng.perm r n in
            let order =
              List.stable_sort (fun a b -> compare uses.(a) uses.(b)) (Array.to_list order)
              |> Array.of_list
            in
            let picked = Array.sub order 0 need in
            if attempt > 0 then picked.(Rng.int r need) <- order.(need + Rng.int r (n - need));
            let key = List.sort compare (Array.to_list picked) in
            if Hashtbl.mem seen key then pick (attempt + 1)
            else (
              Hashtbl.replace seen key ();
              Some picked)
        in
        match pick 0 with
        | None ->
            Error
              ( Printf.sprintf "bingo found only %d unique cards for %d items." (k - 1) n,
                "Add items, or deal fewer cards." )
        | Some picked ->
            Rng.shuffle r picked;
            let next = ref 0 in
            let card =
              Array.init size (fun i ->
                  Array.init size (fun j ->
                      if centre && i = size / 2 && j = size / 2 then -1
                      else
                        let it = picked.(!next) in
                        incr next;
                        uses.(it) <- uses.(it) + 1;
                        it))
            in
            deal (k + 1) (card :: acc)
    in
    Result.map
      (fun cards ->
        let name i = if i < 0 then "" else items.(i) in
        V.Map
          [
            ( "cards",
              V.List
                (List.mapi
                   (fun i c ->
                     V.Map
                       [
                         ("number", V.Int (i + 1));
                         ( "rows",
                           V.List
                             (Array.to_list
                                (Array.map (fun row -> strs (List.map name (Array.to_list row))) c))
                         );
                       ])
                   cards) );
            ("calls", strs (Array.to_list items));
            ("first_win", V.Int (first_win r cards n));
          ])
      (deal 1 [])

(* ── Word search ── *)

let directions = function
  | "easy" -> Some [ (0, 1); (1, 0) ]
  | "medium" -> Some [ (0, 1); (1, 0); (1, 1); (-1, 1) ]
  | "hard" -> Some [ (0, 1); (1, 0); (1, 1); (-1, 1); (0, -1); (-1, 0); (-1, -1); (1, -1) ]
  | _ -> None

let all_directions = Option.get (directions "hard")

(* A word's letters as puzzle books print them: uppercase, letters only, German umlauts and ß spelled
   out. *)
let letters ~lang w =
  let w = Lfm_base.Utf8.uppercase w in
  let w =
    if Lfm_base.Lang_tag.primary lang = "de" then
      List.fold_left
        (fun w (a, b) -> Lfm_base.Text.replace_all w ~sub:a ~by:b)
        w
        [ ("Ä", "AE"); ("Ö", "OE"); ("Ü", "UE"); ("ẞ", "SS"); ("ß", "SS") ]
    else w
  in
  Array.of_list
    (List.filter
       (fun c -> Lfm_base.Utf8.word c && not (c >= Char.code '0' && c <= Char.code '9'))
       (Array.to_list (Lfm_base.Utf8.code_points w)))

(* Filler weighted roughly by letter frequency, so the grid looks like the language. *)
let filler lang =
  Lfm_base.Utf8.code_points
    (match Lfm_base.Lang_tag.primary lang with
    | "de" -> "EEEEEENNNNIIIISSSSRRRRAAAATTTTDDDHHHUUULLLCCGGMMOOBBWFFKZPVJYXQ"
    | "fr" -> "EEEEEEAAAASSSSIIIITTTTNNNNRRRRUUUULLLOOODDDCCMMPPVQFBGHJXYZK"
    | "es" -> "EEEEEAAAAAOOOOSSSRRRNNNIIIDDDLLLCCTTUUMMPPBGVYQHFZJXK"
    | _ -> "EEEEEETTTTAAAAOOOIIINNNSSSHHHRRRDDLLCCUUMMWFGYPBVKJXQZ")

let utf8 cp =
  let b = Buffer.create 4 in
  Buffer.add_utf_8_uchar b (Uchar.of_int cp);
  Buffer.contents b

let place grid w dirs r =
  let n = Array.length grid and len = Array.length w in
  let dirs = Array.of_list dirs in
  let rec try_ k =
    if k = 300 then None
    else
      let dy, dx = dirs.(Rng.int r (Array.length dirs)) in
      let y = Rng.int r n and x = Rng.int r n in
      let ey = y + (dy * (len - 1)) and ex = x + (dx * (len - 1)) in
      if ey < 0 || ey >= n || ex < 0 || ex >= n then try_ (k + 1)
      else if
        not
          (List.for_all
             (fun i ->
               let g = grid.(y + (dy * i)).(x + (dx * i)) in
               g = 0 || g = w.(i))
             (List.init len Fun.id))
      then try_ (k + 1)
      else
        let cells = List.init len (fun i -> (y + (dy * i), x + (dx * i))) in
        List.iteri (fun i (cy, cx) -> grid.(cy).(cx) <- w.(i)) cells;
        Some (y, x, dy, dx, cells)
  in
  try_ 0

(* Whether every word reads exactly once in all eight directions; a palindrome reads twice from the
   same cells and counts once. *)
let each_once grid words =
  let n = Array.length grid in
  List.for_all
    (fun w ->
      let len = Array.length w in
      let hits = Hashtbl.create 2 in
      for y = 0 to n - 1 do
        for x = 0 to n - 1 do
          List.iter
            (fun (dy, dx) ->
              let ey = y + (dy * (len - 1)) and ex = x + (dx * (len - 1)) in
              if
                ey >= 0 && ey < n && ex >= 0 && ex < n
                && List.for_all
                     (fun i -> grid.(y + (dy * i)).(x + (dx * i)) = w.(i))
                     (List.init len Fun.id)
              then
                Hashtbl.replace hits
                  (List.sort compare (List.init len (fun i -> (y + (dy * i), x + (dx * i)))))
                  ())
            all_directions
        done
      done;
      Hashtbl.length hits = 1)
    words

let wordsearch ~lang words ~size ~difficulty ~seed =
  let words = unique words in
  let norm = List.map (fun w -> (w, letters ~lang w)) words in
  match directions difficulty with
  | None ->
      Error
        ( Printf.sprintf "wordsearch's difficulty is %s, not easy, medium or hard."
            (Lfm_base.Text.quote difficulty),
          "Write difficulty=\"medium\"." )
  | Some _ when size < 6 || size > 30 ->
      Error
        (Printf.sprintf "wordsearch grids of %d×%d; size takes 6 to 30." size size, "Use size=15.")
  | Some _ when words = [] -> Error ("wordsearch has no words.", "Pass a list of words.")
  | Some dirs -> (
      match List.find_opt (fun (_, l) -> Array.length l < 3 || Array.length l > size) norm with
      | Some (w, l) ->
          Error
            ( Printf.sprintf "wordsearch's word %s has %d letters; words need 3 to %d."
                (Lfm_base.Text.quote w) (Array.length l) size,
              "Use another word, or a larger grid." )
      | None ->
          let r = Rng.make seed and fill = filler lang in
          let norm_a = Array.of_list norm in
          let rec attempt k =
            if k = 400 then
              Error
                ( Printf.sprintf "The words do not fit a %d×%d grid with each found once." size size,
                  "Enlarge the grid, or use fewer words." )
            else
              let grid = Array.make_matrix size size 0 in
              let order =
                List.stable_sort
                  (fun a b ->
                    compare (Array.length (snd norm_a.(b))) (Array.length (snd norm_a.(a))))
                  (Array.to_list (Rng.perm r (Array.length norm_a)))
              in
              let rec put acc = function
                | [] -> Some acc
                | i :: rest -> (
                    match place grid (snd norm_a.(i)) dirs r with
                    | None -> None
                    | Some p -> put ((i, p) :: acc) rest)
              in
              match put [] order with
              | None -> attempt (k + 1)
              | Some found ->
                  Array.iter
                    (fun row ->
                      Array.iteri
                        (fun j c -> if c = 0 then row.(j) <- fill.(Rng.int r (Array.length fill)))
                        row)
                    grid;
                  if not (each_once grid (List.map snd norm)) then attempt (k + 1)
                  else
                    let found = List.sort (fun (a, _) (b, _) -> compare a b) found in
                    let hit = Hashtbl.create 64 in
                    List.iter
                      (fun (_, (_, _, _, _, cells)) ->
                        List.iter (fun c -> Hashtbl.replace hit c ()) cells)
                      found;
                    Ok
                      (V.Map
                         [
                           ( "rows",
                             V.List
                               (List.init size (fun y ->
                                    V.List
                                      (List.init size (fun x ->
                                           V.Map
                                             [
                                               ("letter", V.Str (utf8 grid.(y).(x)));
                                               ("hit", V.Bool (Hashtbl.mem hit (y, x)));
                                             ])))) );
                           ("words", strs words);
                           ( "found",
                             V.List
                               (List.map
                                  (fun (i, (y, x, dy, dx, cells)) ->
                                    V.Map
                                      [
                                        ("word", V.Str (fst norm_a.(i)));
                                        ("row", V.Int y);
                                        ("column", V.Int x);
                                        ( "cells",
                                          V.List (List.map (fun (a, b) -> ints [ a; b ]) cells) );
                                        ("backwards", V.Bool (dx < 0 || (dx = 0 && dy < 0)));
                                      ])
                                  found) );
                         ])
          in
          attempt 0)

(* ── Sudoku ── *)

let fits g y x v =
  let ok = ref true in
  for i = 0 to 8 do
    if g.(y).(i) = v || g.(i).(x) = v || g.((y / 3 * 3) + (i / 3)).((x / 3 * 3) + (i mod 3)) = v
    then ok := false
  done;
  !ok

let rec fill g r =
  match List.find_opt (fun c -> g.(c / 9).(c mod 9) = 0) (List.init 81 Fun.id) with
  | None -> true
  | Some c ->
      let y = c / 9 and x = c mod 9 in
      let rec go = function
        | [] -> false
        | v :: rest ->
            if fits g y x (v + 1) then (
              g.(y).(x) <- v + 1;
              if fill g r then true
              else (
                g.(y).(x) <- 0;
                go rest))
            else go rest
      in
      go (Array.to_list (Rng.perm r 9))

let popcount m =
  let rec go m n = if m = 0 then n else go (m land (m - 1)) (n + 1) in
  go m 0

(* A cell's row, column and box, and the candidates a bitmask holds. *)
let cell_row = Array.init 81 (fun c -> c / 9)
let cell_col = Array.init 81 (fun c -> c mod 9)
let cell_box = Array.init 81 (fun c -> (c / 27 * 3) + (c mod 9 / 3))
let candidates = Array.init 1024 popcount

(* The digits rows, columns and boxes hold, as bitmasks, and which of the 81 cells are filled. *)
type board = { filled : Bytes.t; row : int array; col : int array; box : int array }

let board g =
  let b =
    {
      filled = Bytes.make 81 '\000';
      row = Array.make 9 0;
      col = Array.make 9 0;
      box = Array.make 9 0;
    }
  in
  for c = 0 to 80 do
    let v = g.(c / 9).(c mod 9) in
    if v <> 0 then (
      let bit = 1 lsl v in
      Bytes.unsafe_set b.filled c '\001';
      b.row.(cell_row.(c)) <- b.row.(cell_row.(c)) lxor bit;
      b.col.(cell_col.(c)) <- b.col.(cell_col.(c)) lxor bit;
      b.box.(cell_box.(c)) <- b.box.(cell_box.(c)) lxor bit)
  done;
  b

let free b c =
  lnot (b.row.(cell_row.(c)) lor b.col.(cell_col.(c)) lor b.box.(cell_box.(c))) land 0x3FE

(* Puts digit [bit] in cell [c], or takes it out again. *)
let toggle b c bit =
  Bytes.unsafe_set b.filled c (if Bytes.unsafe_get b.filled c = '\000' then '\001' else '\000');
  b.row.(cell_row.(c)) <- b.row.(cell_row.(c)) lxor bit;
  b.col.(cell_col.(c)) <- b.col.(cell_col.(c)) lxor bit;
  b.box.(cell_box.(c)) <- b.box.(cell_box.(c)) lxor bit

(* Solutions of the board, counted up to [limit], always branching on the cell with the fewest
   candidates (one is as few as matters: a cell with none ends the branch a step later). *)
let count b limit =
  let found = ref 0 in
  let rec go () =
    let best = ref 10 and at = ref (-1) and cands = ref 0 and c = ref 0 in
    while !c < 81 && !best > 1 do
      (if Bytes.unsafe_get b.filled !c = '\000' then
         let m = free b !c in
         let n = Array.unsafe_get candidates m in
         if n < !best then (
           best := n;
           at := !c;
           cands := m));
      incr c
    done;
    if !at < 0 then incr found
    else
      let m = ref !cands in
      while !m <> 0 && !found < limit do
        let bit = !m land - !m in
        m := !m lxor bit;
        toggle b !at bit;
        go ();
        toggle b !at bit
      done
  in
  go ();
  !found

(* Whether the grid, of one solution with [keep] at [y], [x] before that cell was emptied, now has
   another: one with a different digit there (any other would have been a second solution before). *)
let another g y x keep =
  let b = board g and c = (y * 9) + x in
  let m = ref (free b c land lnot (1 lsl keep)) and found = ref false in
  while !m <> 0 && not !found do
    let bit = !m land - !m in
    m := !m lxor bit;
    toggle b c bit;
    found := count b 1 > 0;
    toggle b c bit
  done;
  !found

let sudoku ~difficulty ~seed =
  match List.assoc_opt difficulty [ ("easy", 38); ("medium", 32); ("hard", 27) ] with
  | None ->
      Error
        ( Printf.sprintf "sudoku's difficulty is %s, not easy, medium or hard."
            (Lfm_base.Text.quote difficulty),
          "Write difficulty=\"medium\"." )
  | Some target ->
      let r = Rng.make seed in
      let g = Array.make_matrix 9 9 0 in
      ignore (fill g r);
      let solution = Array.map Array.copy g in
      let clues = ref 81 in
      Array.iter
        (fun c ->
          if !clues > target then (
            let y = c / 9 and x = c mod 9 in
            let keep = g.(y).(x) in
            g.(y).(x) <- 0;
            if another g y x keep then g.(y).(x) <- keep else decr clues))
        (Rng.perm r 81);
      let rows a = V.List (Array.to_list (Array.map (fun row -> ints (Array.to_list row)) a)) in
      Ok (V.Map [ ("puzzle", rows g); ("solution", rows solution); ("clues", V.Int !clues) ])

(* ── Maze ── *)

let cell = 10

let maze ~width ~height ~seed =
  if width < 4 || height < 4 || width > 80 || height > 80 then
    Error
      ( Printf.sprintf "maze of %d×%d cells; each side takes 4 to 80." width height,
        "Use maze(20, 20)." )
  else
    let right = Array.make_matrix height width true
    and bottom = Array.make_matrix height width true in
    let seen = Array.make_matrix height width false in
    let r = Rng.make seed in
    (* A randomized depth-first walk carves a perfect maze. *)
    let rec walk = function
      | [] -> ()
      | (y, x) :: rest as stack -> (
          let next =
            List.filter
              (fun (ny, nx) ->
                ny >= 0 && ny < height && nx >= 0 && nx < width && not seen.(ny).(nx))
              [ (y, x + 1); (y + 1, x); (y, x - 1); (y - 1, x) ]
          in
          match next with
          | [] -> walk rest
          | _ ->
              let ny, nx = List.nth next (Rng.int r (List.length next)) in
              if nx > x then right.(y).(x) <- false
              else if nx < x then right.(ny).(nx) <- false
              else if ny > y then bottom.(y).(x) <- false
              else bottom.(ny).(nx) <- false;
              seen.(ny).(nx) <- true;
              walk ((ny, nx) :: stack))
    in
    seen.(0).(0) <- true;
    walk [ (0, 0) ];
    let open_ (ay, ax) (by, bx) =
      if bx = ax + 1 then not right.(ay).(ax)
      else if bx = ax - 1 then not right.(by).(bx)
      else if by = ay + 1 then not bottom.(ay).(ax)
      else not bottom.(by).(bx)
    in
    (* The one path, by breadth-first search from the entrance. *)
    let from = Hashtbl.create (width * height) in
    Hashtbl.replace from (0, 0) (-1, -1);
    let q = Queue.create () in
    Queue.add (0, 0) q;
    while not (Queue.is_empty q) do
      let ((y, x) as c) = Queue.pop q in
      List.iter
        (fun ((ny, nx) as n) ->
          if
            ny >= 0 && ny < height && nx >= 0 && nx < width
            && (not (Hashtbl.mem from n))
            && open_ c n
          then (
            Hashtbl.replace from n c;
            Queue.add n q))
        [ (y, x + 1); (y + 1, x); (y, x - 1); (y - 1, x) ]
    done;
    let rec path acc p = if fst p < 0 then acc else path (p :: acc) (Hashtbl.find from p) in
    let path = path [] (height - 1, width - 1) in
    let w = width * cell and h = height * cell in
    let walls = Buffer.create 4096 in
    Printf.bprintf walls "M%d 0H%d V%d M%d %d H0 V0" cell w h (w - cell) h;
    for y = 0 to height - 1 do
      for x = 0 to width - 1 do
        if right.(y).(x) && x < width - 1 then
          Printf.bprintf walls " M%d %d V%d" ((x + 1) * cell) (y * cell) ((y + 1) * cell);
        if bottom.(y).(x) && y < height - 1 then
          Printf.bprintf walls " M%d %d H%d" (x * cell) ((y + 1) * cell) ((x + 1) * cell)
      done
    done;
    let route =
      String.concat " "
        (List.mapi
           (fun i (y, x) ->
             Printf.sprintf "%s%d %d"
               (if i = 0 then "M" else "L")
               ((x * cell) + (cell / 2))
               ((y * cell) + (cell / 2)))
           path)
    in
    let a k v = (k, Some v) in
    let svg solved =
      Html.el
        ~attrs:
          [
            a "class" "maze";
            a "viewBox" (Printf.sprintf "-2 -2 %d %d" (w + 4) (h + 4));
            a "xmlns" "http://www.w3.org/2000/svg";
          ]
        "svg"
        (Html.el ~self_closing:true
           ~attrs:
             [
               a "fill" "none";
               a "stroke" "currentColor";
               a "stroke-width" "2";
               a "stroke-linecap" "square";
               a "d" (Buffer.contents walls);
             ]
           "path" []
        ::
        (if solved then
           [
             Html.el ~self_closing:true
               ~attrs:
                 [
                   a "class" "solution";
                   a "fill" "none";
                   a "stroke" "currentColor";
                   a "stroke-width" "2";
                   a "stroke-dasharray" "4 3";
                   a "d" route;
                 ]
               "path" [];
           ]
         else []))
    in
    Ok
      (V.Map
         [
           ("width", V.Int width);
           ("height", V.Int height);
           ("svg", V.Markup [ svg false ]);
           ("solved", V.Markup [ svg true ]);
         ])

let bingo_shape =
  Lfm_tmpl.Shape.(
    Map
      [
        ("cards", List (Map [ ("number", Int); ("rows", List (List Str)) ]));
        ("calls", List Str);
        ("first_win", Int);
      ])

let wordsearch_shape =
  Lfm_tmpl.Shape.(
    Map
      [
        ("rows", List (List (Map [ ("letter", Str); ("hit", Bool) ])));
        ("words", List Str);
        ( "found",
          List
            (Map
               [
                 ("word", Str);
                 ("row", Int);
                 ("column", Int);
                 ("cells", List (List Int));
                 ("backwards", Bool);
               ]) );
      ])

let sudoku_shape =
  Lfm_tmpl.Shape.(
    Map [ ("puzzle", List (List Int)); ("solution", List (List Int)); ("clues", Int) ])

let maze_shape =
  Lfm_tmpl.Shape.(Map [ ("width", Int); ("height", Int); ("svg", Markup); ("solved", Markup) ])

(* ── Tests: each guarantee over many seeds ── *)

let%fixture get k = function V.Map m -> List.assoc k m | _ -> V.None_
let%fixture lst = function V.List l -> l | _ -> []
let%fixture int = function V.Int i -> i | _ -> -1

let%fixture grid v =
  Array.of_list (List.map (fun r -> Array.of_list (List.map int (lst r))) (lst v))

let%test "the stated shapes are the shapes of what the generators return" =
  let shape = function Ok v -> Some (Lfm_tmpl.Shape.of_value v) | Error _ -> None in
  shape (bingo (List.init 30 string_of_int) ~count:3 ~size:5 ~free:true ~seed:1) = Some bingo_shape
  && shape (wordsearch ~lang:"en" [ "apple"; "pear" ] ~size:8 ~difficulty:"hard" ~seed:1)
     = Some wordsearch_shape
  && shape (sudoku ~difficulty:"easy" ~seed:1) = Some sudoku_shape
  && shape (maze ~width:5 ~height:5 ~seed:1) = Some maze_shape

let%test "a sudoku has exactly one solution, its clue count, and agrees with its solution" =
  List.for_all
    (fun (difficulty, target) ->
      List.for_all
        (fun seed ->
          match sudoku ~difficulty ~seed with
          | Error _ -> false
          | Ok s ->
              let p = grid (get "puzzle" s) and sol = grid (get "solution" s) in
              let given =
                Array.fold_left
                  (fun a r -> a + Array.fold_left (fun a v -> if v > 0 then a + 1 else a) 0 r)
                  0 p
              in
              let valid =
                List.for_all
                  (fun i ->
                    let row = List.sort compare (Array.to_list sol.(i)) in
                    let col = List.sort compare (List.init 9 (fun j -> sol.(j).(i))) in
                    let box =
                      List.sort compare
                        (List.init 9 (fun j ->
                             sol.((i / 3 * 3) + (j / 3)).((i mod 3 * 3) + (j mod 3))))
                    in
                    row = List.init 9 succ && col = row && box = row)
                  (List.init 9 Fun.id)
              in
              valid
              && count (board p) 2 = 1
              && given = int (get "clues" s)
              && given <= target + 3
              && Array.for_all2
                   (fun pr sr -> Array.for_all2 (fun a b -> a = 0 || a = b) pr sr)
                   p sol)
        (List.init 10 succ))
    [ ("easy", 38); ("medium", 32); ("hard", 27) ]

let%test
    "bingo cards are unique, balanced, and keep the free centre [budget 100ms: 300 cards, 505 \
     simulated games]" =
  List.for_all
    (fun seed ->
      match
        bingo (List.init 40 (fun i -> "item " ^ string_of_int i)) ~count:60 ~size:5 ~free:true ~seed
      with
      | Error _ -> false
      | Ok b ->
          let cards =
            List.map
              (fun c ->
                List.concat_map
                  (fun r -> List.map (function V.Str s -> s | _ -> "?") (lst r))
                  (lst (get "rows" c)))
              (lst (get "cards" b))
          in
          let keys = List.map (List.sort compare) cards in
          let uses = Hashtbl.create 40 in
          List.iter
            (List.iter (fun s ->
                 if s <> "" then
                   Hashtbl.replace uses s (1 + Option.value ~default:0 (Hashtbl.find_opt uses s))))
            cards;
          let counts = Hashtbl.fold (fun _ v a -> v :: a) uses [] in
          List.length (List.sort_uniq compare keys) = 60
          && List.for_all (fun c -> List.nth c 12 = "") cards
          && List.fold_left max 0 counts - List.fold_left min max_int counts <= 2
          && int (get "first_win" b) >= 4)
    (List.init 5 succ)

let%test "bingo with too few items or a bad size says what to give" =
  (match bingo [ "a"; "b"; "c" ] ~count:2 ~size:3 ~free:false ~seed:1 with
    | Error (_, fix) -> fix = "Give at least 11 items."
    | Ok _ -> false)
  && Result.is_error (bingo (List.init 99 string_of_int) ~count:2 ~size:9 ~free:false ~seed:1)

let%test "every word reads exactly once and the key marks its letters" =
  List.for_all
    (fun seed ->
      let words = [ "Äpfel"; "Straße"; "Birne"; "Kiwi"; "Mango"; "Pflaume"; "Feige"; "Dattel" ] in
      match wordsearch ~lang:"de" words ~size:12 ~difficulty:"hard" ~seed with
      | Error _ -> false
      | Ok ws ->
          let rows = List.map lst (lst (get "rows" ws)) in
          let g =
            Array.of_list
              (List.map
                 (fun r ->
                   Array.of_list
                     (List.map
                        (fun c ->
                          match get "letter" c with
                          | V.Str s -> (Lfm_base.Utf8.code_points s).(0)
                          | _ -> 0)
                        r))
                 rows)
          in
          let found = lst (get "found" ws) in
          let cells =
            List.sort_uniq compare
              (List.concat_map
                 (fun f -> List.map (fun c -> List.map int (lst c)) (lst (get "cells" f)))
                 found)
          in
          let hits =
            List.concat
              (List.mapi
                 (fun y r ->
                   List.concat
                     (List.mapi
                        (fun x c -> if get "hit" c = V.Bool true then [ [ y; x ] ] else [])
                        r))
                 rows)
          in
          each_once g (List.map (letters ~lang:"de") words)
          && List.length found = List.length words
          && cells = List.sort compare hits
          && get "word" (List.hd found) = V.Str "Äpfel")
    (List.init 20 succ)

let%test "German letters are spelled out; a word that cannot fit is a finding" =
  letters ~lang:"de" "Straße" = Lfm_base.Utf8.code_points "STRASSE"
  && letters ~lang:"en" "ice-cream 2" = Lfm_base.Utf8.code_points "ICECREAM"
  && Result.is_error
       (wordsearch ~lang:"en" [ "extraordinarily" ] ~size:8 ~difficulty:"easy" ~seed:1)

let%test "a maze is perfect: every cell reached, one passage fewer than cells" =
  List.for_all
    (fun seed ->
      match maze ~width:12 ~height:9 ~seed with
      | Error _ -> false
      | Ok m -> (
          match get "solved" m with
          | V.Markup [ svg ] ->
              let s = Html.to_string [ svg ] in
              (* Interior walls drawn: all possible minus the 107 passages a perfect maze opens. *)
              let walls = List.length (String.split_on_char 'M' s) - 1 in
              let possible = (11 * 9) + (12 * 8) in
              walls - 2 - 1 = possible - ((12 * 9) - 1)
              && Lfm_base.Text.contains s "class=\"solution\""
          | _ -> false))
    (List.init 10 succ)

let%test "same arguments, same puzzle; another seed, another" =
  sudoku ~difficulty:"hard" ~seed:5 = sudoku ~difficulty:"hard" ~seed:5
  && sudoku ~difficulty:"hard" ~seed:5 <> sudoku ~difficulty:"hard" ~seed:6
