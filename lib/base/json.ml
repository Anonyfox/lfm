type t =
  [ `Null
  | `Bool of bool
  | `Int of int
  | `Float of float
  | `String of string
  | `List of t list
  | `Assoc of (string * t) list ]

(* The shortest decimal that reads back as the same float: 0.1, not 0.10000000000000001. *)
let shortest_float f =
  let rec go p =
    let s = Printf.sprintf "%.*g" p f in
    if p >= 17 || float_of_string s = f then s else go (p + 1)
  in
  go 1

(* JSON text is UTF-8: a byte sequence that is not (a folder name in another encoding) becomes
   U+FFFD, so every reader of the output can parse it. *)
let escape_string compact b s =
  Buffer.add_char b '"';
  let n = String.length s in
  let rec go i =
    if i < n then
      match s.[i] with
      | '"' ->
          Buffer.add_string b "\\\"";
          go (i + 1)
      | '\\' ->
          Buffer.add_string b "\\\\";
          go (i + 1)
      | '\n' ->
          Buffer.add_string b "\\n";
          go (i + 1)
      | '\r' ->
          Buffer.add_string b "\\r";
          go (i + 1)
      | '\t' ->
          Buffer.add_string b "\\t";
          go (i + 1)
      | ('\b' | '\012') as c when compact ->
          Buffer.add_string b (if c = '\b' then "\\b" else "\\f");
          go (i + 1)
      | c when Char.code c < 0x20 ->
          Printf.bprintf b "\\u%04x" (Char.code c);
          go (i + 1)
      | c when Char.code c < 0x80 ->
          Buffer.add_char b c;
          go (i + 1)
      | _ ->
          let d = String.get_utf_8_uchar s i in
          let len = Uchar.utf_decode_length d in
          if Uchar.utf_decode_is_valid d then Buffer.add_substring b s i len
          else Buffer.add_string b "\xEF\xBF\xBD";
          go (i + len)
  in
  go 0;
  Buffer.add_char b '"'

let escape = escape_string false

let rec to_buffer ~compact ~number b : t -> unit = function
  | `Null -> Buffer.add_string b "null"
  | `Bool x -> Buffer.add_string b (string_of_bool x)
  | `Int i -> Buffer.add_string b (string_of_int i)
  (* JSON has no NaN or infinity. *)
  | `Float f when not (Float.is_finite f) -> Buffer.add_string b "null"
  | `Float f -> number b f
  | `String s -> escape_string compact b s
  | `List l ->
      Buffer.add_char b '[';
      List.iteri
        (fun i x ->
          if i > 0 then Buffer.add_char b ',';
          to_buffer ~compact ~number b x)
        l;
      Buffer.add_char b ']'
  | `Assoc l ->
      Buffer.add_char b '{';
      List.iteri
        (fun i (k, v) ->
          if i > 0 then Buffer.add_char b ',';
          escape_string compact b k;
          Buffer.add_char b ':';
          to_buffer ~compact ~number b v)
        l;
      Buffer.add_char b '}'

let encode ~compact ~number v =
  let b = Buffer.create 256 in
  to_buffer ~compact ~number b v;
  Buffer.contents b

let to_string =
  encode ~compact:false ~number:(fun b f ->
      if Float.is_integer f && Float.abs f < 1e15 then Printf.bprintf b "%.0f" f
      else Buffer.add_string b (shortest_float f))

let typed ~float = encode ~compact:true ~number:(fun b f -> Buffer.add_string b (float f))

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
  (* Exactly four hex digits: int_of_string would also take "_". *)
  let hex () =
    if !i + 4 > n then bad "short \\u escape";
    let digit j =
      let d = Json_lex.hex src.[!i + j] in
      if d < 0 then bad "bad \\u escape";
      d
    in
    let u = (digit 0 lsl 12) lor (digit 1 lsl 8) lor (digit 2 lsl 4) lor digit 3 in
    i := !i + 4;
    u
  in
  let string () =
    expect '"';
    let start = !i in
    (* Most machine strings contain no escapes. Copy them once, directly
       from the reply. Only allocate a buffer at the first backslash. *)
    while !i < n && src.[!i] <> '"' && src.[!i] <> '\\' do
      incr i
    done;
    if !i >= n then bad "unterminated string";
    if src.[!i] = '"' then (
      incr i;
      String.sub src start (!i - start - 1))
    else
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
              | 'u' ->
                  let u = hex () in
                  (* A high surrogate pairs only with a low one; another escape after it is its own
                   character, read on the next turn. *)
                  let u =
                    if Json_lex.high u && !i + 6 <= n && src.[!i] = '\\' && src.[!i + 1] = 'u' then (
                      let save = !i in
                      i := !i + 2;
                      let lo = hex () in
                      if Json_lex.low lo then Json_lex.pair u lo
                      else (
                        i := save;
                        u))
                    else u
                  in
                  Buffer.add_utf_8_uchar b (if Uchar.is_valid u then Uchar.of_int u else Uchar.rep)
              | _ -> (
                  match Json_lex.escape c with
                  | Some ch -> Buffer.add_char b ch
                  | None -> bad "bad escape"));
              go !i
          | _ ->
              incr i;
              go start
      in
      go start;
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

let%prop "any string writes as valid JSON; valid UTF-8 round-trips [budget 100ms: 100 strings]" =
 fun (s : string) ->
  match of_string (to_string (`String s)) with
  | Ok (`String t) -> if String.is_valid_utf_8 s then t = s else String.is_valid_utf_8 t
  | _ -> false

let%test "floats are written shortest; invalid UTF-8 becomes U+FFFD" =
  to_string (`List [ `Float 0.1; `Float 1e-7; `Float (-2.5) ]) = "[0.1,1e-07,-2.5]"
  && to_string (`String "a\xffb") = "\"a\xef\xbf\xbdb\""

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

let%test "\\u escapes: four hex digits; an unpaired surrogate keeps the next character" =
  Result.is_error (of_string {|"\u00_1"|})
  && of_string {|"\ud83d\u0041"|} = Ok (`String "\xef\xbf\xbdA")
