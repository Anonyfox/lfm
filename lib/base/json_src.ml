type pos = { line : int; column : int; offset : int }
type span = { start : pos; stop : pos }

type t = { value : value; span : span }

and value =
  | Null
  | Bool of bool
  | Int of int
  | Float of float
  | String of string
  | Array of t list
  | Object of (key * t) list

and key = { name : string; key_span : span }

let location ~file s : Diagnostic.location = { file; line = s.start.line; column = s.start.column }

exception Syntax of pos * string * string (* where, what is wrong, the fix *)

(* The cursor. Line and column are kept incrementally; a column counts UTF-8 lead bytes only. *)
type st = { src : string; len : int; mutable i : int; mutable line : int; mutable col : int }

let here st = { line = st.line; column = st.col; offset = st.i }
let fail st what fix = raise (Syntax (here st, what, fix))
let peek st = if st.i < st.len then Some (String.unsafe_get st.src st.i) else None

let advance st =
  let c = String.unsafe_get st.src st.i in
  st.i <- st.i + 1;
  if c = '\n' then (
    st.line <- st.line + 1;
    st.col <- 1)
  else if Char.code c land 0xC0 <> 0x80 then st.col <- st.col + 1

let rec skip_ws st =
  match peek st with
  | Some (' ' | '\t' | '\n' | '\r') ->
      advance st;
      skip_ws st
  | Some '/' ->
      fail st "JSON has no comments."
        "Remove the comment; put notes in a key the page reads, or in concept.md."
  | _ -> ()

let expect st c fix =
  match peek st with
  | Some c' when c' = c -> advance st
  | Some c' -> fail st (Printf.sprintf "Expected %C, found %C." c c') fix
  | None -> fail st (Printf.sprintf "Expected %C, found the end of the file." c) fix

let literal st word v =
  let n = String.length word in
  if st.i + n <= st.len && String.sub st.src st.i n = word then (
    for _ = 1 to n do
      advance st
    done;
    v)
  else
    fail st "Unknown word." "Use true, false, null, a number, a \"string\", an array or an object."

let hex st =
  match peek st with
  | Some ('0' .. '9' as c) ->
      advance st;
      Char.code c - 48
  | Some ('a' .. 'f' as c) ->
      advance st;
      Char.code c - 87
  | Some ('A' .. 'F' as c) ->
      advance st;
      Char.code c - 55
  | _ ->
      fail st "A \\u escape needs four hex digits."
        "Write it as \\u00e9, or put the character itself."

let u4 st =
  let a = hex st in
  let b = hex st in
  let c = hex st in
  let d = hex st in
  (a lsl 12) lor (b lsl 8) lor (c lsl 4) lor d

let string_body st =
  let b = Buffer.create 16 in
  let rec go () =
    match peek st with
    | None -> fail st "The string is not closed." "Add the closing \"."
    | Some '"' -> advance st
    | Some '\\' -> (
        advance st;
        match peek st with
        | Some (('"' | '\\' | '/') as c) ->
            advance st;
            Buffer.add_char b c;
            go ()
        | Some 'n' ->
            advance st;
            Buffer.add_char b '\n';
            go ()
        | Some 't' ->
            advance st;
            Buffer.add_char b '\t';
            go ()
        | Some 'r' ->
            advance st;
            Buffer.add_char b '\r';
            go ()
        | Some 'b' ->
            advance st;
            Buffer.add_char b '\b';
            go ()
        | Some 'f' ->
            advance st;
            Buffer.add_char b '\012';
            go ()
        | Some 'u' ->
            advance st;
            let u = u4 st in
            let cp =
              if u >= 0xD800 && u <= 0xDBFF then (
                if not (peek st = Some '\\') then
                  fail st "A high surrogate needs its low half." "Write the character itself.";
                advance st;
                expect st 'u' "Write the character itself.";
                let lo = u4 st in
                if lo < 0xDC00 || lo > 0xDFFF then
                  fail st "Invalid surrogate pair." "Write the character itself.";
                0x10000 + ((u - 0xD800) lsl 10) + (lo - 0xDC00))
              else if u >= 0xDC00 && u <= 0xDFFF then
                fail st "A lone low surrogate." "Write the character itself."
              else u
            in
            Buffer.add_utf_8_uchar b (Uchar.of_int cp);
            go ()
        | _ -> fail st "Unknown escape." "Use \\\" \\\\ \\/ \\n \\t \\r \\b \\f or \\uXXXX.")
    | Some c when Char.code c < 0x20 ->
        fail st "A control character inside a string." "Escape it: a line break is \\n, a tab \\t."
    | Some c when Char.code c < 0x80 ->
        advance st;
        Buffer.add_char b c;
        go ()
    | Some _ ->
        let d = String.get_utf_8_uchar st.src st.i in
        if not (Uchar.utf_decode_is_valid d) then fail st "Invalid UTF-8." "Save the file as UTF-8.";
        let n = Uchar.utf_decode_length d in
        Buffer.add_substring b st.src st.i n;
        for _ = 1 to n do
          advance st
        done;
        go ()
  in
  go ();
  Buffer.contents b

let number st =
  let start = st.i in
  let digits () =
    let s = st.i in
    while match peek st with Some '0' .. '9' -> true | _ -> false do
      advance st
    done;
    if st.i = s then fail st "A number needs digits here." "Write it like 12, -3, 0.5 or 1e6."
  in
  if peek st = Some '-' then advance st;
  (match peek st with
  | Some '0' ->
      advance st;
      if match peek st with Some '0' .. '9' -> true | _ -> false then
        fail st "Numbers have no leading zeros." "Remove the leading zero, or quote it as a string."
  | _ -> digits ());
  let is_float = ref false in
  if peek st = Some '.' then (
    is_float := true;
    advance st;
    digits ());
  (match peek st with
  | Some ('e' | 'E') ->
      is_float := true;
      advance st;
      (match peek st with Some ('+' | '-') -> advance st | _ -> ());
      digits ()
  | _ -> ());
  let raw = String.sub st.src start (st.i - start) in
  if !is_float then Float (float_of_string raw)
  else match int_of_string_opt raw with Some n -> Int n | None -> Float (float_of_string raw)

let rec value st dups =
  skip_ws st;
  let start = here st in
  let v =
    match peek st with
    | None -> fail st "Expected a value, found the end of the file." "Complete the value."
    | Some '{' ->
        advance st;
        obj st dups
    | Some '[' ->
        advance st;
        arr st dups
    | Some '"' ->
        advance st;
        String (string_body st)
    | Some 't' -> literal st "true" (Bool true)
    | Some 'f' -> literal st "false" (Bool false)
    | Some 'n' -> literal st "null" Null
    | Some ('-' | '0' .. '9') -> number st
    | Some '\'' -> fail st "JSON strings use double quotes." "Replace the single quotes with \"."
    | Some _ ->
        fail st "Expected a value."
          "Use true, false, null, a number, a \"string\", an array or an object."
  in
  { value = v; span = { start; stop = here st } }

and obj st dups =
  skip_ws st;
  if peek st = Some '}' then (
    advance st;
    Object [])
  else
    let seen = Hashtbl.create 8 in
    let rec members acc =
      skip_ws st;
      let ks = here st in
      (match peek st with
      | Some '"' -> advance st
      | Some '}' -> fail st "A trailing comma before }." "Remove the last comma."
      | _ -> fail st "Object keys are \"strings\"." "Quote the key with double quotes.");
      let name = string_body st in
      let key = { name; key_span = { start = ks; stop = here st } } in
      skip_ws st;
      expect st ':' "Put a : between the key and its value.";
      let v = value st dups in
      let acc =
        if Hashtbl.mem seen name then (
          dups := (key, Hashtbl.find seen name) :: !dups;
          acc)
        else (
          Hashtbl.add seen name key;
          (key, v) :: acc)
      in
      skip_ws st;
      match peek st with
      | Some ',' ->
          advance st;
          members acc
      | Some '}' ->
          advance st;
          Object (List.rev acc)
      | _ ->
          fail st "Expected , or } after the value."
            "Add the comma between members, or close the object."
    in
    members []

and arr st dups =
  skip_ws st;
  if peek st = Some ']' then (
    advance st;
    Array [])
  else
    let rec items acc =
      skip_ws st;
      if peek st = Some ']' then fail st "A trailing comma before ]." "Remove the last comma.";
      let v = value st dups in
      skip_ws st;
      match peek st with
      | Some ',' ->
          advance st;
          items (v :: acc)
      | Some ']' ->
          advance st;
          Array (List.rev (v :: acc))
      | _ ->
          fail st "Expected , or ] after the item."
            "Add the comma between items, or close the array."
    in
    items []

let parse ~file src =
  let st = { src; len = String.length src; i = 0; line = 1; col = 1 } in
  (* A UTF-8 byte order mark is tolerated, as editors write it. *)
  if st.len >= 3 && String.sub src 0 3 = "\xEF\xBB\xBF" then st.i <- 3;
  let dups = ref [] in
  match
    let v = value st dups in
    skip_ws st;
    if st.i < st.len then
      fail st "Text after the end of the JSON value." "Remove it; a config file holds one object.";
    v
  with
  | exception Syntax (p, what, fix) ->
      Error
        [
          ({
             rule = Rule_id.v "config.invalid";
             severity = Severity.Error;
             location = Some { file; line = p.line; column = p.column };
             message = what;
             fix;
           }
            : Diagnostic.t);
        ]
  | v when !dups = [] -> Ok v
  | _ ->
      Error
        (List.rev_map
           (fun (k, first) ->
             ({
                rule = Rule_id.v "config.duplicate-key";
                severity = Severity.Error;
                location = Some (location ~file k.key_span);
                message =
                  Printf.sprintf "%S is set twice in one object (first at line %d)." k.name
                    first.key_span.start.line;
                fix = "Keep one of them.";
              }
               : Diagnostic.t))
           !dups)

let rec to_json t : Json.t =
  match t.value with
  | Null -> `Null
  | Bool b -> `Bool b
  | Int i -> `Int i
  | Float f -> `Float f
  | String s -> `String s
  | Array l -> `List (List.map to_json l)
  | Object l -> `Assoc (List.map (fun (k, v) -> (k.name, to_json v)) l)

(* ── Tests ── *)

let ok s = match parse ~file:"t.json" s with Ok v -> Some v | Error _ -> None
let err s = match parse ~file:"t.json" s with Error (d :: _) -> Some d | _ -> None

let%test "parses every value kind" =
  match ok {| {"a": [1, -2.5, 1e3, true, false, null, "x\u00e9\ud83d\ude00"]} |} with
  | Some v -> Json.to_string (to_json v) = {|{"a":[1,-2.5,1000,true,false,null,"xé😀"]}|}
  | None -> false

let%test "positions count lines and characters" =
  match ok "{\n  \"é\": {\"k\": 2}\n}" with
  | Some { value = Object [ (k, { value = Object [ (k2, v) ]; _ }) ]; _ } ->
      k.key_span.start = { line = 2; column = 3; offset = 4 }
      && k2.key_span.start.column = 9
      && v.span.start = { line = 2; column = 14; offset = 16 }
  | _ -> false

let%test "a trailing comma is an error at its place" =
  match err "{\"a\": 1,\n}" with
  | Some d ->
      d.location = Some { file = "t.json"; line = 2; column = 1 }
      && d.fix = "Remove the last comma."
  | None -> false

let%test "comments are refused with a fix" =
  match err "{ // note\n}" with Some d -> d.message = "JSON has no comments." | None -> false

let%test "duplicate keys are all reported" =
  match parse ~file:"t.json" {|{"a":1,"b":2,"a":3,"b":4}|} with
  | Error [ d1; d2 ] ->
      Rule_id.to_string d1.rule = "config.duplicate-key" && d1.location <> d2.location
  | _ -> false

let%test "rejects what strict JSON rejects" =
  List.for_all
    (fun s -> err s <> None)
    [ ""; "{"; "[1,]"; "01"; "1."; "'a'"; "{a:1}"; "\"\x01\""; "[1] 2"; "\"\\ud800\""; "nul" ]

let%prop "never raises on any input [budget 200ms: 100 random inputs]" =
 fun (s : string) ->
  ignore (parse ~file:"f" s);
  true

let%prop "round-trips what the writer writes [budget 200ms: 100 random documents]" =
 fun (l : int list) ->
  let j : Json.t =
    `Assoc [ ("xs", `List (List.map (fun i -> `Int i) l)); ("s", `String "a\"b\n") ]
  in
  match parse ~file:"f" (Json.to_string j) with Ok v -> to_json v = j | Error _ -> false
