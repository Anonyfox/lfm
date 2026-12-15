open Ast

(* ── Positions inside a tag ── *)

(* The operators and punctuation of an expression: a closed set, so a mistyped one is a compile
   error, not a token that never matches. *)
module Op = struct
  type t =
    | Eq
    | Ne
    | Le
    | Ge
    | Lt
    | Gt
    | Lparen
    | Rparen
    | Lbracket
    | Rbracket
    | Lbrace
    | Rbrace
    | Comma
    | Colon
    | Dot
    | Pipe
    | Tilde
    | Plus
    | Minus
    | Star
    | Percent
    | Assign

  let to_string = function
    | Eq -> "=="
    | Ne -> "!="
    | Le -> "<="
    | Ge -> ">="
    | Lt -> "<"
    | Gt -> ">"
    | Lparen -> "("
    | Rparen -> ")"
    | Lbracket -> "["
    | Rbracket -> "]"
    | Lbrace -> "{"
    | Rbrace -> "}"
    | Comma -> ","
    | Colon -> ":"
    | Dot -> "."
    | Pipe -> "|"
    | Tilde -> "~"
    | Plus -> "+"
    | Minus -> "-"
    | Star -> "*"
    | Percent -> "%"
    | Assign -> "="

  let of_string = function
    | "==" -> Some Eq
    | "!=" -> Some Ne
    | "<=" -> Some Le
    | ">=" -> Some Ge
    | "<" -> Some Lt
    | ">" -> Some Gt
    | "(" -> Some Lparen
    | ")" -> Some Rparen
    | "[" -> Some Lbracket
    | "]" -> Some Rbracket
    | "{" -> Some Lbrace
    | "}" -> Some Rbrace
    | "," -> Some Comma
    | ":" -> Some Colon
    | "." -> Some Dot
    | "|" -> Some Pipe
    | "~" -> Some Tilde
    | "+" -> Some Plus
    | "-" -> Some Minus
    | "*" -> Some Star
    | "%" -> Some Percent
    | "=" -> Some Assign
    | _ -> None
end

(* ── Expression tokens ── *)

type tok = Name of string | Str_t of string | Int_t of int | Float_t of float | Op of Op.t | Eof

let lex_expr (base : loc) s =
  let n = String.length s in
  let toks = ref [] in
  let loc_at = Ast.locator base s in
  let rec go i =
    if i >= n then ()
    else
      match s.[i] with
      | c when Lfm_base.Text.is_space c -> go (i + 1)
      | 'a' .. 'z' | 'A' .. 'Z' | '_' ->
          let j = ref i in
          while
            !j < n
            && match s.[!j] with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false
          do
            incr j
          done;
          toks := (Name (String.sub s i (!j - i)), loc_at i) :: !toks;
          go !j
      | '0' .. '9' ->
          let j = ref i and fl = ref false in
          while
            !j < n
            &&
            match s.[!j] with
            | '0' .. '9' -> true
            | '.' when !j + 1 < n && s.[!j + 1] >= '0' && s.[!j + 1] <= '9' && not !fl ->
                fl := true;
                true
            | _ -> false
          do
            incr j
          done;
          let raw = String.sub s i (!j - i) in
          toks :=
            ( (if !fl then Float_t (float_of_string raw)
               else
                 match int_of_string_opt raw with
                 | Some v -> Int_t v
                 | None ->
                     raise
                       (Problem (loc_at i, "This integer is too large.", "Use a smaller number."))),
              loc_at i )
            :: !toks;
          go !j
      | ('"' | '\'') as q ->
          let b = Buffer.create 16 in
          let rec str j =
            if j >= n then
              raise
                (Problem
                   (loc_at i, "The string is not closed.", Printf.sprintf "Close it with %c." q))
            else if s.[j] = q then j + 1
            else if s.[j] = '\\' && j + 1 < n then
              (* Python's escapes, as Jinja reads them; anything else is a mistake, not a letter. *)
              let hex len =
                if j + 2 + len > n then None
                else
                  let digits = String.sub s (j + 2) len in
                  if
                    String.for_all
                      (function '0' .. '9' | 'a' .. 'f' | 'A' .. 'F' -> true | _ -> false)
                      digits
                  then Some (int_of_string ("0x" ^ digits), j + 2 + len)
                  else None
              in
              let code_point = function
                | Some (v, next) when Uchar.is_valid v ->
                    Buffer.add_utf_8_uchar b (Uchar.of_int v);
                    next
                | _ ->
                    raise
                      (Problem
                         ( loc_at j,
                           "This escape does not name a character.",
                           "Write \\xHH, \\uHHHH with hex digits, or the character itself." ))
              in
              let one c =
                Buffer.add_char b c;
                j + 2
              in
              str
                (match s.[j + 1] with
                | 'n' -> one '\n'
                | 't' -> one '\t'
                | 'r' -> one '\r'
                | ('\\' | '"' | '\'') as c -> one c
                | 'x' -> code_point (hex 2)
                | 'u' -> code_point (hex 4)
                | 'U' ->
                    raise
                      (Problem
                         ( loc_at j,
                           "Templates do not support \\U escapes.",
                           "Write the Unicode character itself." ))
                | c ->
                    raise
                      (Problem
                         ( loc_at j,
                           Printf.sprintf "\\%c is not an escape templates know." c,
                           "Use \\n, \\t, \\r, \\\\, \\\", \\', \\xHH, \\uHHHH; write a backslash \
                            as \\\\." )))
            else (
              Buffer.add_char b s.[j];
              str (j + 1))
          in
          let j = str (i + 1) in
          toks := (Str_t (Buffer.contents b), loc_at i) :: !toks;
          go j
      | c when Char.code c >= 0x80 ->
          (* Name the character, not its first byte: typographic quotes from a chat window are the
             usual case. *)
          let d = String.get_utf_8_uchar s i in
          let u = Uchar.to_int (Uchar.utf_decode_uchar d) in
          let shown = String.sub s i (Uchar.utf_decode_length d) in
          raise
            (Problem
               ( loc_at i,
                 Printf.sprintf "%s (U+%04X) is not part of a template expression." shown u,
                 match u with
                 | u when Lfm_base.Utf8.quote_mark u || Lfm_base.Utf8.single_quote u ->
                     "Use straight quotes, \" or ', around strings."
                 | _ -> "Names are ASCII letters, digits and _; put other text in a string." ))
      | _ ->
          let two = if i + 1 < n then String.sub s i 2 else "" in
          let op, len =
            match two with
            | "==" | "!=" | "<=" | ">=" | "//" | "**" -> (two, 2)
            | _ -> (String.make 1 s.[i], 1)
          in
          (match Op.of_string op with
          | Some o -> toks := (Op o, loc_at i) :: !toks
          | None -> (
              match op with
              | "/" | "//" ->
                  raise
                    (Problem
                       ( loc_at i,
                         "Division is not in the subset.",
                         "Pages do not divide; put the computed value in config." ))
              | "**" ->
                  raise
                    (Problem
                       ( loc_at i,
                         "Powers are not in the subset.",
                         "Put the computed value in config." ))
              | _ ->
                  raise
                    (Problem
                       ( loc_at i,
                         Printf.sprintf "%s is not part of a template expression."
                           (Lfm_base.Text.quote op),
                         "Remove it." ))));
          go (i + len)
  in
  go 0;
  Array.of_list (List.rev ((Eof, loc_at n) :: !toks))
