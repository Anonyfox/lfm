(* Resolved values, as Stylo serialises them. *)
let px s =
  let s = String.trim s in
  if s = "0" then Some 0.
  else if String.ends_with ~suffix:"px" s then
    float_of_string_opt (String.sub s 0 (String.length s - 2))
  else None

let first_word s =
  let s = String.trim s in
  match String.index_opt s ' ' with Some k -> String.sub s 0 k | None -> s

let px0 s = Option.value ~default:0. (px (first_word s))

let percent s =
  let s = String.trim s in
  if String.ends_with ~suffix:"%" s then float_of_string_opt (String.sub s 0 (String.length s - 1))
  else None

let split s =
  let parts = ref [] and depth = ref 0 and start = ref 0 in
  String.iteri
    (fun i c ->
      match c with
      | '(' -> incr depth
      | ')' -> decr depth
      | ',' when !depth = 0 ->
          parts := String.sub s !start (i - !start) :: !parts;
          start := i + 1
      | _ -> ())
    s;
  parts := String.sub s !start (String.length s - !start) :: !parts;
  List.filter (( <> ) "") (List.rev_map String.trim !parts)

type shadow = { lengths : float list; colors : Color.t list; inset : bool }

(* The words of a value outside any function: [rgba(0, 0, 0, 0.1) 0px 4px] has [0px] and [4px]. *)
let words s =
  let b = Buffer.create (String.length s) and depth = ref 0 in
  String.iter
    (fun c ->
      match c with
      | '(' ->
          incr depth;
          Buffer.add_char b ' '
      | ')' -> decr depth
      | c -> if !depth = 0 then Buffer.add_char b c)
    s;
  List.filter (( <> ) "") (String.split_on_char ' ' (Buffer.contents b))

let shadows s =
  if String.trim s = "none" || String.trim s = "" then []
  else
    List.map
      (fun layer ->
        let w = words layer in
        { lengths = List.filter_map px w; colors = Color.parse layer; inset = List.mem "inset" w })
      (split s)

let blur s =
  match Lfm_base.Text.find s "blur(" with
  | None -> None
  | Some k -> (
      match String.index_from_opt s k ')' with
      | Some e -> px (String.sub s (k + 5) (e - k - 5))
      | None -> None)

let none s = match String.trim s with "" | "none" | "normal" | "auto" | "0px" -> true | _ -> false
let clear s = match Color.parse s with c :: _ -> c.alpha <= 0. | [] -> true

let percent_decode s =
  let b = Buffer.create (String.length s) in
  let hex c =
    match c with
    | '0' .. '9' -> Some (Char.code c - 48)
    | 'a' .. 'f' -> Some (Char.code c - 87)
    | 'A' .. 'F' -> Some (Char.code c - 55)
    | _ -> None
  in
  let n = String.length s in
  let rec go i =
    if i < n then
      if s.[i] = '%' && i + 2 < n then (
        match (hex s.[i + 1], hex s.[i + 2]) with
        | Some x, Some y ->
            Buffer.add_char b (Char.chr ((x * 16) + y));
            go (i + 3)
        | _ ->
            Buffer.add_char b '%';
            go (i + 1))
      else (
        Buffer.add_char b s.[i];
        go (i + 1))
  in
  go 0;
  Buffer.contents b

(* What a data: URL holds. *)
let data_payload u =
  match String.index_opt u ',' with
  | None -> None
  | Some k ->
      let meta = String.lowercase_ascii (String.sub u 5 (k - 5)) in
      let body = String.sub u (k + 1) (String.length u - k - 1) in
      if String.ends_with ~suffix:";base64" meta then Lfm_base.Base64.decode (percent_decode body)
      else Some (percent_decode body)

let%test "values as Stylo writes them" =
  px "12px" = Some 12.
  && px "0" = Some 0.
  && px "auto" = None
  && px0 "24px 24px" = 24.
  && percent "50%" = Some 50.
  && split "rgba(0, 0, 0, 0.1) 0px 4px 6px -1px, rgba(0, 0, 0, 0.1) 0px 2px 4px -2px"
     = [ "rgba(0, 0, 0, 0.1) 0px 4px 6px -1px"; "rgba(0, 0, 0, 0.1) 0px 2px 4px -2px" ]
  && (match shadows "rgb(168, 85, 247) 0px 0px 30px" with
    | [ { lengths = [ 0.; 0.; 30. ]; colors = [ _ ]; inset = false } ] -> true
    | _ -> false)
  && shadows "none" = []
  && blur "blur(48px)" = Some 48.
  && blur "none" = None
  && clear "rgba(0, 0, 0, 0)"
  && (not (clear "rgb(1, 2, 3)"))
  && clear "none"
