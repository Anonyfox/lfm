module V = Lfm_tmpl.Value
module F = Lfm_tmpl.Func

let ( let* ) = Result.bind

let make ~lang =
  (* Editions render in parallel: the memo is shared under a lock, a result made outside it. Two
     editions making the same puzzle at once make the same puzzle. *)
  let memo = Hashtbl.create 8 and lock = Mutex.create () in
  let fn name params shape run =
    {
      F.name;
      params;
      shape = (fun _ -> shape);
      run =
        (fun args ->
          let key = (name, args) in
          match Mutex.protect lock (fun () -> Hashtbl.find_opt memo key) with
          | Some v -> Ok v
          | None ->
              let r = run args in
              Result.iter (fun v -> Mutex.protect lock (fun () -> Hashtbl.replace memo key v)) r;
              r);
    }
  in
  let seed = ("seed", Some (V.Int 1)) in
  [
    F.range;
    fn "calendar"
      [ ("first", None); ("months", Some (V.Int 12)); ("start", Some (V.Str "monday")) ]
      Calendar.shape
      (function
        | [ first; months; start ] ->
            let* first = F.str_arg "calendar" "first" first in
            let* months = F.int_arg "calendar" "months" months in
            let* start = F.str_arg "calendar" "start" start in
            Calendar.make ~lang first ~months ~start
        | _ -> invalid_arg "calendar");
    fn "bingo"
      [
        ("items", None);
        ("count", None);
        ("size", Some (V.Int 5));
        ("free", Some (V.Bool true));
        seed;
      ]
      Puzzles.bingo_shape
      (function
        | [ items; count; size; free; seed ] ->
            let* items = F.strings_arg "bingo" "items" items in
            let* count = F.int_arg "bingo" "count" count in
            let* size = F.int_arg "bingo" "size" size in
            let* free = F.bool_arg "bingo" "free" free in
            let* seed = F.int_arg "bingo" "seed" seed in
            Puzzles.bingo items ~count ~size ~free ~seed
        | _ -> invalid_arg "bingo");
    fn "wordsearch"
      [ ("words", None); ("size", Some (V.Int 15)); ("difficulty", Some (V.Str "medium")); seed ]
      Puzzles.wordsearch_shape
      (function
        | [ words; size; difficulty; seed ] ->
            let* words = F.strings_arg "wordsearch" "words" words in
            let* size = F.int_arg "wordsearch" "size" size in
            let* difficulty = F.str_arg "wordsearch" "difficulty" difficulty in
            let* seed = F.int_arg "wordsearch" "seed" seed in
            Puzzles.wordsearch ~lang words ~size ~difficulty ~seed
        | _ -> invalid_arg "wordsearch");
    fn "sudoku"
      [ ("difficulty", Some (V.Str "medium")); seed ]
      Puzzles.sudoku_shape
      (function
        | [ difficulty; seed ] ->
            let* difficulty = F.str_arg "sudoku" "difficulty" difficulty in
            let* seed = F.int_arg "sudoku" "seed" seed in
            Puzzles.sudoku ~difficulty ~seed
        | _ -> invalid_arg "sudoku");
    fn "maze"
      [ ("width", None); ("height", None); seed ]
      Puzzles.maze_shape
      (function
        | [ width; height; seed ] ->
            let* width = F.int_arg "maze" "width" width in
            let* height = F.int_arg "maze" "height" height in
            let* seed = F.int_arg "maze" "seed" seed in
            Puzzles.maze ~width ~height ~seed
        | _ -> invalid_arg "maze");
  ]

let%test "the table holds exactly the dialect's function names" =
  List.map (fun (f : F.t) -> f.name) (make ~lang:"en") = F.names

let%fixture render ?(lang = "en") src =
  let fns = make ~lang in
  match Result.bind (Lfm_tmpl.Parser.parse ~file:"printable.html" src) Lfm_tmpl.Structure.build with
  | Error d -> Error d.message
  | Ok ns -> (
      match
        Lfm_tmpl.Check.page ~functions:fns ~file:"printable.html" ~page:(V.Map [])
          ~site:(Lfm_tmpl.Check.shape_of (V.Map []))
          ~components:[] ns
      with
      | d :: _ -> Error d.message
      | [] ->
          let env = Lfm_tmpl.Render.make_env ~functions:fns ~globals:[] ~site:(V.Map []) () in
          Result.map_error
            (fun (d : Lfm_base.Diagnostic.t) -> d.message)
            (Result.map Html.to_string (Lfm_tmpl.Render.render env ~file:"printable.html" ns)))

let%test "a template calls the generators as Jinja functions; the maze prints as SVG" =
  (match render "{% set m = maze(4, 4) %}{{ m.svg }}" with
    | Ok s -> String.starts_with ~prefix:"<svg class=\"maze\"" s
    | Error _ -> false)
  && render "{{ sudoku(\"easy\", seed=2).clues }}" = Ok "38"
  && render ~lang:"de" "{{ calendar(\"2027-03\", months=1).months[0].name }}" = Ok "März"
  && render "{{ bingo(range(30), count=2).cards | length }}" = Ok "2"

let%test "the checker knows each generator's result: a misspelled field is found before rendering" =
  render "{{ sudoku().puzle }}" |> Result.is_error
  && render
       "{% for row in wordsearch([\"apple\", \"pear\"], size=8).rows %}{% for c in row %}{{ \
        c.letter }}{% endfor %}{% endfor %}"
     |> Result.is_ok

let%test "a generator's refusal is a finding with the fix" =
  render "{{ sudoku(\"tricky\").clues }}"
  = Error "sudoku's difficulty is \"tricky\", not easy, medium or hard."
