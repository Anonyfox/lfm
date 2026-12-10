module V = Value
open Lfm_base

type t = {
  name : string;
  params : (string * V.t option) list;
  shape : Shape.t list -> Shape.t;
  run : V.t list -> (V.t, string * string) result;
}

type 'a arg = Given of 'a | Default of V.t

let usage f =
  Printf.sprintf "%s(%s)" f.name
    (String.concat ", "
       (List.map (fun (p, d) -> match d with None -> p | Some _ -> p ^ "=…") f.params))

let bind f positional named =
  let n = List.length f.params in
  if List.length positional > n then
    Error
      ( Printf.sprintf "%s takes at most %d arguments, not %d." f.name n (List.length positional),
        "Call it as " ^ usage f ^ "." )
  else
    let names = List.map fst f.params in
    let rec dup = function
      | [] -> None
      | (k, _) :: rest -> if List.mem_assoc k rest then Some k else dup rest
    in
    match (List.find_opt (fun (k, _) -> not (List.mem k names)) named, dup named) with
    | Some (k, _), _ ->
        Error
          ( Printf.sprintf "%s has no argument %s." f.name k,
            match Fuzzy.closest k names with
            | Some c -> Printf.sprintf "Did you mean %s=…?" c
            | None -> "Call it as " ^ usage f ^ "." )
    | None, Some k -> Error (Printf.sprintf "%s is given twice." k, "Give each argument once.")
    | None, None ->
        let rec go i acc = function
          | [] -> Ok (List.rev acc)
          | (p, default) :: rest -> (
              let from_pos = List.nth_opt positional i in
              match (from_pos, List.assoc_opt p named, default) with
              | Some _, Some _, _ ->
                  Error
                    ( Printf.sprintf "%s is given by position and by name." p,
                      "Give each argument once." )
              | Some a, None, _ | None, Some a, _ -> go (i + 1) (Given a :: acc) rest
              | None, None, Some d -> go (i + 1) (Default d :: acc) rest
              | None, None, None ->
                  Error (Printf.sprintf "%s needs %s." f.name p, "Call it as " ^ usage f ^ "."))
        in
        go 0 [] f.params

let int_arg fn p = function
  | V.Int i -> Ok i
  | v ->
      Error
        ( Printf.sprintf "%s's %s is %s, not a whole number." fn p (V.kind v),
          "Pass a number like 3." )

let str_arg fn p = function
  | V.Str s -> Ok s
  | v -> Error (Printf.sprintf "%s's %s is %s, not a string." fn p (V.kind v), "Quote the value.")

let bool_arg fn p = function
  | V.Bool b -> Ok b
  | v ->
      Error
        (Printf.sprintf "%s's %s is %s, not true or false." fn p (V.kind v), "Write true or false.")

let strings_arg fn p = function
  | V.List l ->
      List.fold_right
        (fun v acc ->
          Result.bind acc (fun acc ->
              match v with
              | V.Str s -> Ok (s :: acc)
              | V.Int i -> Ok (string_of_int i :: acc)
              | v ->
                  Error
                    ( Printf.sprintf "%s's %s holds %s; it takes strings." fn p (V.kind v),
                      "Give a list of strings." )))
        l (Ok [])
  | v ->
      Error (Printf.sprintf "%s's %s is %s, not a list." fn p (V.kind v), "Give a list of strings.")

let most = 10_000
let ( let* ) = Result.bind

let range =
  {
    name = "range";
    params = [ ("start", None); ("stop", Some V.None_); ("step", Some (V.Int 1)) ];
    shape = (fun _ -> Shape.List Shape.Int);
    run =
      (fun args ->
        match args with
        | [ a; b; s ] ->
            let* a = int_arg "range" "start" a in
            let* start, stop =
              match b with
              | V.None_ -> Ok (0, a)
              | b -> Result.map (fun b -> (a, b)) (int_arg "range" "stop" b)
            in
            let* step = int_arg "range" "step" s in
            if step = 0 then
              Error
                ( "range's step is 0, so it would never end.",
                  "Use a step of 1 or more, or -1 or less." )
            else
              let count =
                if step > 0 then (stop - start + step - 1) / step
                else (start - stop - step - 1) / -step
              in
              let count = max 0 count in
              if count > most then
                Error
                  ( Printf.sprintf
                      "range gives %d numbers here; a printable loops at most %d times." count most,
                    "Loop over data, or split the pages into smaller runs." )
              else Ok (V.List (List.init count (fun i -> V.Int (start + (i * step)))))
        | _ -> invalid_arg "range: bound arguments");
  }

let names = [ "range"; "calendar"; "bingo"; "wordsearch"; "sudoku"; "maze" ]

let%fixture call f pos named =
  match bind f pos named with
  | Error e -> Error e
  | Ok args -> f.run (List.map (function Given v -> v | Default d -> d) args)

let%test "range is Jinja's: stop, start and stop, a step, empty when it runs past" =
  call range [ V.Int 3 ] [] = Ok (V.List [ V.Int 0; V.Int 1; V.Int 2 ])
  && call range [ V.Int 1; V.Int 4 ] [] = Ok (V.List [ V.Int 1; V.Int 2; V.Int 3 ])
  && call range [ V.Int 10; V.Int 0; V.Int (-4) ] [] = Ok (V.List [ V.Int 10; V.Int 6; V.Int 2 ])
  && call range [ V.Int 5; V.Int 2 ] [] = Ok (V.List [])

let%test "range refuses more than 10,000 numbers, a zero step and a string" =
  Result.is_error (call range [ V.Int 10_001 ] [])
  && Result.is_ok (call range [ V.Int 10_000 ] [])
  && Result.is_error (call range [ V.Int 0; V.Int 3; V.Int 0 ] [])
  && Result.is_error (call range [ V.Str "3" ] [])

let%test "arguments bind by position then name; mistakes name the fix" =
  call range [ V.Int 1 ] [ ("stop", V.Int 3) ] = Ok (V.List [ V.Int 1; V.Int 2 ])
  && bind range [ 1; 2 ] [ ("stop", 3) ] |> Result.is_error
  && (match bind range [] [ ("stpo", 3) ] with
    | Error (_, fix) -> fix = "Did you mean stop=…?"
    | Ok _ -> false)
  && (match bind range [] [] with Error (what, _) -> what = "range needs start." | Ok _ -> false)
  && bind range [ 1; 2; 3; 4 ] [] |> Result.is_error
