type t =
  [ `Null
  | `Bool of bool
  | `Int of int
  | `Float of float
  | `String of string
  | `List of t list
  | `Assoc of (string * t) list ]

let escape b s =
  Buffer.add_char b '"';
  String.iter
    (function
      | '"' -> Buffer.add_string b "\\\""
      | '\\' -> Buffer.add_string b "\\\\"
      | '\n' -> Buffer.add_string b "\\n"
      | '\r' -> Buffer.add_string b "\\r"
      | '\t' -> Buffer.add_string b "\\t"
      | c when Char.code c < 0x20 -> Printf.bprintf b "\\u%04x" (Char.code c)
      | c -> Buffer.add_char b c)
    s;
  Buffer.add_char b '"'

let rec to_buffer b : t -> unit = function
  | `Null -> Buffer.add_string b "null"
  | `Bool x -> Buffer.add_string b (string_of_bool x)
  | `Int i -> Buffer.add_string b (string_of_int i)
  (* JSON has no NaN or infinity. *)
  | `Float f when not (Float.is_finite f) -> Buffer.add_string b "null"
  | `Float f when Float.is_integer f && Float.abs f < 1e15 -> Printf.bprintf b "%.0f" f
  | `Float f -> Printf.bprintf b "%.17g" f
  | `String s -> escape b s
  | `List l ->
      Buffer.add_char b '[';
      List.iteri
        (fun i x ->
          if i > 0 then Buffer.add_char b ',';
          to_buffer b x)
        l;
      Buffer.add_char b ']'
  | `Assoc l ->
      Buffer.add_char b '{';
      List.iteri
        (fun i (k, v) ->
          if i > 0 then Buffer.add_char b ',';
          escape b k;
          Buffer.add_char b ':';
          to_buffer b v)
        l;
      Buffer.add_char b '}'

let to_string v =
  let b = Buffer.create 256 in
  to_buffer b v;
  Buffer.contents b

(* ── Reading: for trusted machine answers (the linked engines), fast and without positions. Config
   files, which people write, go through Json_src. ── *)

exception Bad of int * string

let of_string src =
  let n = String.length src in
  let i = ref 0 in
  let bad what = raise (Bad (!i, what)) in
  let rec ws () =
    if !i < n then
      match src.[!i] with
      | ' ' | '\n' | '\r' | '\t' ->
          incr i;
          ws ()
      | _ -> ()
  in
  let expect c = if !i < n && src.[!i] = c then incr i else bad (Printf.sprintf "expected %C" c) in
  let word w v =
    let m = String.length w in
    if !i + m <= n && String.sub src !i m = w then (
      i := !i + m;
      v)
    else bad "unknown literal"
  in
  let hex () =
    if !i + 4 > n then bad "short \\u escape";
    let v = int_of_string_opt ("0x" ^ String.sub src !i 4) in
    i := !i + 4;
    match v with Some v -> v | None -> bad "bad \\u escape"
  in
  let string () =
    expect '"';
    let b = Buffer.create 16 in
    let rec go start =
      if !i >= n then bad "unterminated string"
      else
        match src.[!i] with
        | '"' ->
            Buffer.add_substring b src start (!i - start);
            incr i
        | '\\' ->
            Buffer.add_substring b src start (!i - start);
            incr i;
            if !i >= n then bad "unterminated escape";
            let c = src.[!i] in
            incr i;
            (match c with
            | '"' | '\\' | '/' -> Buffer.add_char b c
            | 'n' -> Buffer.add_char b '\n'
            | 'r' -> Buffer.add_char b '\r'
            | 't' -> Buffer.add_char b '\t'
            | 'b' -> Buffer.add_char b '\b'
            | 'f' -> Buffer.add_char b '\012'
            | 'u' ->
                let u = hex () in
                let u =
                  if
                    u >= 0xD800 && u <= 0xDBFF
                    && !i + 6 <= n
                    && src.[!i] = '\\'
                    && src.[!i + 1] = 'u'
                  then (
                    i := !i + 2;
                    let lo = hex () in
                    0x10000 + ((u - 0xD800) lsl 10) + (lo - 0xDC00))
                  else u
                in
                Buffer.add_utf_8_uchar b (if Uchar.is_valid u then Uchar.of_int u else Uchar.rep)
            | _ -> bad "bad escape");
            go !i
        | _ ->
            incr i;
            go start
    in
    go !i;
    Buffer.contents b
  in
  (* JSON's grammar exactly: an optional minus, 0 or digits not starting with 0, an optional
     fraction, an optional exponent. *)
  let number () =
    let start = !i in
    let at c = !i < n && src.[!i] = c in
    let digit () = !i < n && match src.[!i] with '0' .. '9' -> true | _ -> false in
    let digits () =
      if not (digit ()) then bad "bad number";
      while digit () do
        incr i
      done
    in
    if at '-' then incr i;
    if at '0' then incr i else digits ();
    let frac = at '.' in
    if frac then (
      incr i;
      digits ());
    let exp = at 'e' || at 'E' in
    if exp then (
      incr i;
      if at '+' || at '-' then incr i;
      digits ());
    let t = String.sub src start (!i - start) in
    match if frac || exp then None else int_of_string_opt t with
    | Some v -> `Int v
    | None -> ( match float_of_string_opt t with Some f -> `Float f | None -> bad "bad number")
  in
  let rec value () : t =
    ws ();
    if !i >= n then bad "unexpected end";
    match src.[!i] with
    | '{' ->
        incr i;
        ws ();
        if !i < n && src.[!i] = '}' then (
          incr i;
          `Assoc [])
        else
          let rec fields acc =
            ws ();
            let k = string () in
            ws ();
            expect ':';
            let v = value () in
            ws ();
            if !i < n && src.[!i] = ',' then (
              incr i;
              fields ((k, v) :: acc))
            else (
              expect '}';
              `Assoc (List.rev ((k, v) :: acc)))
          in
          fields []
    | '[' ->
        incr i;
        ws ();
        if !i < n && src.[!i] = ']' then (
          incr i;
          `List [])
        else
          let rec items acc =
            let v = value () in
            ws ();
            if !i < n && src.[!i] = ',' then (
              incr i;
              items (v :: acc))
            else (
              expect ']';
              `List (List.rev (v :: acc)))
          in
          items []
    | '"' -> `String (string ())
    | 't' -> word "true" (`Bool true)
    | 'f' -> word "false" (`Bool false)
    | 'n' -> word "null" `Null
    | _ -> number ()
  in
  match
    let v = value () in
    ws ();
    if !i < n then bad "text after the value";
    v
  with
  | v -> Ok v
  | exception Bad (at, what) -> Error (Printf.sprintf "%s at byte %d" what at)

let%test "reads what it writes, escapes and surrogates included" =
  let v : t =
    `Assoc [ ("a", `List [ `Int 3; `Float 0.5; `Null; `Bool true ]); ("s", `String "x\"\n\001é") ]
  in
  of_string (to_string v) = Ok v
  && of_string {|"\ud83d\ude00"|} = Ok (`String "😀")
  && Result.is_error (of_string "{\"a\":}")
  && Result.is_error (of_string "[1] 2")
  && to_string (`Float Float.nan) = "null"

let%prop "round-trips any string [budget 100ms: 100 random strings]" =
 fun (s : string) -> of_string (to_string (`String s)) = Ok (`String s)

let%test "escapes control characters and quotes" =
  to_string (`Assoc [ ("a", `String "x\"\n\001") ]) = {|{"a":"x\"\n\u0001"}|}

let%test "writes numbers and lists" =
  to_string (`List [ `Int 3; `Float 2.; `Float 0.5; `Null; `Bool true ]) = "[3,2,0.5,null,true]"

let%test "numbers follow JSON's grammar exactly" =
  of_string "[0,-1,1.5,2e3,-0.5E-2]"
  = Ok (`List [ `Int 0; `Int (-1); `Float 1.5; `Float 2000.; `Float (-0.005) ])
  && List.for_all
       (fun s -> Result.is_error (of_string s))
       [ "+1"; "01"; "1."; ".5"; "1e"; "0x1F"; "1_000"; "-" ]
