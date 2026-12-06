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

let%test "escapes control characters and quotes" =
  to_string (`Assoc [ ("a", `String "x\"\n\001") ]) = {|{"a":"x\"\n\u0001"}|}

let%test "writes numbers and lists" =
  to_string (`List [ `Int 3; `Float 2.; `Float 0.5; `Null; `Bool true ]) = "[3,2,0.5,null,true]"
