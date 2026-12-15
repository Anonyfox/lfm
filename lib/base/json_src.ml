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

let location ~file s = Diagnostic.file ~line:s.start.line ~column:s.start.column file

exception Syntax of pos * string * string (* where, what is wrong, the fix *)

(* The cursor. Line and column are kept incrementally; a column counts UTF-8 lead bytes only. *)
type st = {
  src : string;
  len : int;
  mutable i : int;
  mutable line : int;
  mutable col : int;
  mutable depth : int;  (** objects and arrays open here *)
}

(* Deeper than any config needs, far shallower than the stack: deeper is a finding, not a crash. *)
let max_depth = 256
let here st = { line = st.line; column = st.col; offset = st.i }
let fail st what fix = raise (Syntax (here st, what, fix))
let peek st = if st.i < st.len then Some (String.unsafe_get st.src st.i) else None

let advance st =
  let c = String.unsafe_get st.src st.i in
  st.i <- st.i + 1;
  if c = '\n' then (
    st.line <- st.line + 1;
    st.col <- 1)
  else if Utf8.begins c then st.col <- st.col + 1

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
  if Text.at st.src st.i word then (
    for _ = 1 to n do
      advance st
    done;
    v)
  else
    fail st "Unknown word." "Use true, false, null, a number, a \"string\", an array or an object."

let hex st =
  let digit = match peek st with Some c -> Json_lex.hex c | None -> -1 in
  if digit >= 0 then (
    advance st;
    digit)
  else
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
        | Some 'u' ->
            advance st;
            let u = u4 st in
            let cp =
              if Json_lex.high u then (
                if not (peek st = Some '\\') then
                  fail st "A high surrogate needs its low half." "Write the character itself.";
                advance st;
                expect st 'u' "Write the character itself.";
                let lo = u4 st in
                if not (Json_lex.low lo) then
                  fail st "Invalid surrogate pair." "Write the character itself.";
                Json_lex.pair u lo)
              else if Json_lex.low u then
                fail st "A lone low surrogate." "Write the character itself."
              else u
            in
            Buffer.add_utf_8_uchar b (Uchar.of_int cp);
            go ()
        | c -> (
            match Option.bind c Json_lex.escape with
            | Some ch ->
                advance st;
                Buffer.add_char b ch;
                go ()
            | None -> fail st "Unknown escape." "Use \\\" \\\\ \\/ \\n \\t \\r \\b \\f or \\uXXXX.")
        )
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
  let float () =
    let f = float_of_string raw in
    (* 1e400 is no number lfm can print or compare: refused, never infinity. *)
    if Float.is_finite f then Float f
    else fail st "This number is too large." "Write a number between -1e308 and 1e308."
  in
  if !is_float then float ()
  else match int_of_string_opt raw with Some n -> Int n | None -> float ()

let rec value st dups =
  skip_ws st;
  let start = here st in
  let v =
    match peek st with
    | None -> fail st "Expected a value, found the end of the file." "Complete the value."
    | Some ('{' | '[') when st.depth >= max_depth ->
        fail st
          (Printf.sprintf "Values are nested more than %d deep." max_depth)
          "Flatten the structure."
    | Some '{' ->
        advance st;
        st.depth <- st.depth + 1;
        let v = obj st dups in
        st.depth <- st.depth - 1;
        v
    | Some '[' ->
        advance st;
        st.depth <- st.depth + 1;
        let v = arr st dups in
        st.depth <- st.depth - 1;
        v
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
        match Hashtbl.find_opt seen name with
        | Some first ->
            dups := (key, first) :: !dups;
            acc
        | None ->
            Hashtbl.add seen name key;
            (key, v) :: acc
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
  let st = { src; len = String.length src; i = 0; line = 1; col = 1; depth = 0 } in
  (* A UTF-8 byte order mark is tolerated, as editors write it. *)
  if String.starts_with ~prefix:"\xEF\xBB\xBF" src then st.i <- 3;
  let dups = ref [] in
  match
    let v = value st dups in
    skip_ws st;
    if st.i < st.len then
      fail st "Text after the end of the JSON value." "Remove it; a config file holds one object.";
    v
  with
  | exception Syntax (p, what, fix) ->
      Error [ Rule.at Base_rules.config_invalid file ~line:p.line ~column:p.column what ~fix ]
  | v when !dups = [] -> Ok v
  | _ ->
      Error
        (List.rev_map
           (fun (k, first) ->
             Rule.report Base_rules.config_duplicate_key ~at:(location ~file k.key_span)
               (Printf.sprintf "%s is set twice in one object (first at line %d)."
                  (Text.quote k.name) first.key_span.start.line)
               ~fix:"Keep one of them.")
           !dups)

let%fixture rec to_json t : Json.t =
  match t.value with
  | Null -> `Null
  | Bool b -> `Bool b
  | Int i -> `Int i
  | Float f -> `Float f
  | String s -> `String s
  | Array l -> `List (List.map to_json l)
  | Object l -> `Assoc (List.map (fun (k, v) -> (k.name, to_json v)) l)

(* ── Tests ── *)

let%fixture ok s = match parse ~file:"t.json" s with Ok v -> Some v | Error _ -> None
let%fixture err s = match parse ~file:"t.json" s with Error (d :: _) -> Some d | _ -> None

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
      d.location = Some (Diagnostic.file ~line:2 "t.json") && d.fix = "Remove the last comma."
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

let%test "deep nesting is a finding, not a stack overflow" =
  Result.is_error (parse ~file:"x.json" (String.make 1_000_000 '['))
  && Result.is_ok (parse ~file:"x.json" (String.make 100 '[' ^ String.make 100 ']'))

let%test "a number beyond the float range is an error, never infinity" =
  (match err "{\"n\": 1e400}" with
    | Some d -> d.message = "This number is too large."
    | None -> false)
  && (match err "[-1e999]" with Some _ -> true | None -> false)
  && ok "[1e308, 123456789012345678901234567890]" <> None

(* ── The canonical form (lfm fmt) ── *)

(* Two spaces a level; an object holds one key a line; an array of plain values stays on one line
   where that fits in 100 columns, else one value a line. Keys keep their order and numbers their
   spelling. *)
let canonical ~file src =
  match parse ~file src with
  | Error ds -> Error ds
  | Ok doc ->
      let b = Buffer.create (String.length src + 64) in
      let str s =
        let t = Buffer.create (String.length s + 2) in
        Json.escape t s;
        Buffer.contents t
      in
      let rec flat (v : t) =
        match v.value with
        | Null -> Some "null"
        | Bool x -> Some (if x then "true" else "false")
        | Int _ | Float _ ->
            Some (String.sub src v.span.start.offset (v.span.stop.offset - v.span.start.offset))
        | String s -> Some (str s)
        | Array [] -> Some "[]"
        | Object [] -> Some "{}"
        | Array l ->
            let parts =
              List.map (fun x -> match x.value with Array _ | Object _ -> None | _ -> flat x) l
            in
            if List.mem None parts then None
            else Some ("[" ^ String.concat ", " (List.filter_map Fun.id parts) ^ "]")
        | Object _ -> None
      in
      let rec write indent ~used (v : t) =
        let pad n = String.make n ' ' in
        match flat v with
        | Some s
          when used + String.length s <= 100 || match v.value with Array _ -> false | _ -> true ->
            Buffer.add_string b s
        | _ -> (
            match v.value with
            | Array l ->
                Buffer.add_string b "[\n";
                let last = List.length l - 1 in
                List.iteri
                  (fun i x ->
                    Buffer.add_string b (pad (indent + 2));
                    write (indent + 2) ~used:(indent + 2) x;
                    Buffer.add_string b (if i < last then ",\n" else "\n"))
                  l;
                Buffer.add_string b (pad indent ^ "]")
            | Object l ->
                Buffer.add_string b "{\n";
                let last = List.length l - 1 in
                List.iteri
                  (fun i (k, x) ->
                    let head = pad (indent + 2) ^ str k.name ^ ": " in
                    Buffer.add_string b head;
                    write (indent + 2) ~used:(String.length head) x;
                    Buffer.add_string b (if i < last then ",\n" else "\n"))
                  l;
                Buffer.add_string b (pad indent ^ "}")
            | _ -> ())
      in
      write 0 ~used:0 doc;
      Buffer.add_char b '\n';
      let out = Buffer.contents b in
      (* Proven: the written document holds exactly the values, keys and number spellings. *)
      let rec plain text (v : t) =
        match v.value with
        | Array l -> `A (List.map (plain text) l)
        | Object l -> `O (List.map (fun (k, x) -> (k.name, plain text x)) l)
        | Int _ | Float _ ->
            `N (String.sub text v.span.start.offset (v.span.stop.offset - v.span.start.offset))
        | Null -> `Null
        | Bool x -> `B x
        | String s -> `S s
      in
      (match parse ~file out with
      | Ok back when plain out back = plain src doc -> ()
      | _ -> invalid_arg "Json_src.canonical: the canonical form differs from the document");
      Ok out

let%test "canonical JSON: two-space objects, short plain arrays inline, numbers as written" =
  canonical ~file:"f" {|{"a":1.50,"b":[1,2,"x"],"c":{"d":[],"e":{}},"f":[{"g":true}],"u":"ü\n"}|}
  = Ok
      "{\n\
      \  \"a\": 1.50,\n\
      \  \"b\": [1, 2, \"x\"],\n\
      \  \"c\": {\n\
      \    \"d\": [],\n\
      \    \"e\": {}\n\
      \  },\n\
      \  \"f\": [\n\
      \    {\n\
      \      \"g\": true\n\
      \    }\n\
      \  ],\n\
      \  \"u\": \"ü\\n\"\n\
       }\n"
  && Result.is_error (canonical ~file:"f" {|{"a":1,"a":2}|})
  &&
  let long = "[" ^ String.concat "," (List.init 40 (fun i -> string_of_int (1000 + i))) ^ "]" in
  match canonical ~file:"f" ("{\"l\":" ^ long ^ "}") with
  | Ok s -> Text.contains s "\"l\": [\n    1000,\n"
  | Error _ -> false

let%prop "canonical never raises, and is a fixed point [budget 200ms: 100 random inputs]" =
 fun (s : string) ->
  match canonical ~file:"f" s with Ok c -> canonical ~file:"f" c = Ok c | Error _ -> true

let%fixture doc_gen () =
  let open Fennec_hunt_prop.Gen in
  fix
    (fun self depth ->
      let scalar =
        oneof
          [
            return `Null;
            map (fun b -> `Bool b) bool;
            map (fun i -> `Int i) (int_range (-1000) 100000);
            map (fun f -> `Float (float_of_int f /. 16.)) (int_range (-999) 999);
            map
              (fun s -> `String s)
              (oneof_list [ ""; "a"; "a \"q\" \\ b"; "line\nbreak"; "ü€😀"; "\x01" ]);
          ]
      in
      if depth = 0 then scalar
      else
        let sub = self (depth - 1) in
        oneof
          [
            scalar;
            map (fun l -> `List l) (list_size (int_range 0 8) sub);
            map
              (fun l -> `Assoc (List.mapi (fun i v -> (Printf.sprintf "k%d" i, v)) l))
              (list_size (int_range 0 6) sub);
          ])
    4

let%prop "any document formats, to a fixed point [budget 300ms: 300 random documents]" =
  Fennec_hunt_prop.forall ~count:300 (doc_gen ()) (fun (j : Json.t) ->
      match canonical ~file:"f" (Json.to_string j) with
      | Ok c -> canonical ~file:"f" c = Ok c
      | Error _ -> false)

let%test "the readers agree on escapes and retain their distinct errors and positions" =
  let escaped = {|["plain","after a prefix\n\t\r\b\f\/\\\"","a\u00e9\ud83d\ude00"]|} in
  let malformed = {|"\u00_1"|} in
  let lone = {|"\ud800"|} in
  Option.map to_json (ok escaped) = Result.to_option (Json.of_string escaped)
  && Json.of_string malformed = Error "bad \\u escape at byte 3"
  && (match err malformed with
    | Some { location = Some { at = Some { line = 1; column = 6 }; _ }; message; _ } ->
        message = "A \\u escape needs four hex digits."
    | _ -> false)
  && Json.of_string lone = Ok (`String "�")
  && Option.is_some (err lone)
