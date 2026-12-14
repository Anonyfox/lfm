(* Go's text/template syntax: a lexer for the inside of actions, a recursive parser for pipelines,
   and the nesting of control structures. Trim markers ({{- and -}}) are applied to the text around
   them here, so later stages see the text Go prints. *)

type arg =
  | Dot
  | Field of arg option * string list
  | Var of string
  | Str of string
  | Num of string
  | Bool of bool
  | Nil
  | Ident of string
  | Paren of pipeline

and command = arg list
and pipeline = { decl : string list; assign : bool; cmds : command list }

type node =
  | Text of string
  | Action of pipeline * int
  | Comment of string
  | If of { branches : (pipeline * node list) list; else_ : node list option; line : int }
  | Range of { pipe : pipeline; body : node list; else_ : node list option; line : int }
  | With of { branches : (pipeline * node list) list; else_ : node list option; line : int }
  | Template of { name : string; arg : pipeline option; line : int }
  | Define of { name : string; body : node list; line : int }
  | Break of int
  | Continue of int

exception Bad of int * string

(* ── Splitting into text and actions ── *)

type piece = T of string | A of string * int  (** an action's inside, its line *)

let is_space c = c = ' ' || c = '\t' || c = '\n' || c = '\r'

let rtrim s =
  let n = ref (String.length s) in
  while !n > 0 && is_space s.[!n - 1] do
    decr n
  done;
  String.sub s 0 !n

let ltrim s =
  let i = ref 0 in
  while !i < String.length s && is_space s.[!i] do
    incr i
  done;
  String.sub s !i (String.length s - !i)

let pieces src =
  let n = String.length src in
  let out = ref [] and line = ref 1 and pos = ref 0 and trim_next = ref false in
  let count_lines a b =
    for k = a to b - 1 do
      if src.[k] = '\n' then incr line
    done
  in
  let push_text s =
    let s = if !trim_next then ltrim s else s in
    trim_next := false;
    out := T s :: !out
  in
  let rec find_close i in_str quote =
    (* The end of an action: "}}" outside string and raw string literals and comments. *)
    if i + 1 >= n then raise (Bad (!line, "an action is not closed with }}"))
    else if in_str then
      if quote = '"' && src.[i] = '\\' then find_close (i + 2) true quote
      else if src.[i] = quote then find_close (i + 1) false quote
      else find_close (i + 1) true quote
    else if src.[i] = '"' || src.[i] = '`' || src.[i] = '\'' then find_close (i + 1) true src.[i]
    else if src.[i] = '}' && src.[i + 1] = '}' then i
    else find_close (i + 1) false quote
  in
  while !pos < n do
    match String.index_from_opt src !pos '{' with
    | Some k when k + 1 < n && src.[k + 1] = '{' ->
        let text = String.sub src !pos (k - !pos) in
        let left_trim = k + 3 < n && src.[k + 2] = '-' && is_space src.[k + 3] in
        push_text (if left_trim then rtrim text else text);
        count_lines !pos k;
        let start = if left_trim then k + 3 else k + 2 in
        let action_line = !line in
        (* A comment may hold "}}"? Go ends it at "*/}}" (with trim forms). *)
        let close =
          let body = ltrim (String.sub src start (n - start)) in
          if String.length body >= 2 && String.sub body 0 2 = "/*" then
            match Lfm_base.Text.find (String.sub src start (n - start)) "*/" with
            | Some e ->
                let after = start + e + 2 in
                let rec close_at j = if j < n && is_space src.[j] then close_at (j + 1) else j in
                let j = close_at after in
                let j = if j < n && src.[j] = '-' then j + 1 else j in
                let j = close_at j in
                if j + 1 < n && src.[j] = '}' && src.[j + 1] = '}' then j
                else raise (Bad (action_line, "a comment must end with */}}"))
            | None -> raise (Bad (action_line, "a comment is not closed"))
          else find_close start false ' '
        in
        let inner = String.sub src start (close - start) in
        let right_trim =
          String.length inner >= 2
          && inner.[String.length inner - 1] = '-'
          && is_space inner.[String.length inner - 2]
        in
        let inner = if right_trim then String.sub inner 0 (String.length inner - 1) else inner in
        out := A (String.trim inner, action_line) :: !out;
        count_lines start (close + 2);
        trim_next := right_trim;
        pos := close + 2
    | Some k ->
        (* A lone "{": text. *)
        let stop = k + 1 in
        let text = String.sub src !pos (stop - !pos) in
        count_lines !pos stop;
        (* Join with what follows: kept as one text piece below. *)
        out := T text :: !out;
        trim_next := false;
        pos := stop
    | None ->
        push_text (String.sub src !pos (n - !pos));
        pos := n
  done;
  (* Adjacent text pieces as one. *)
  let joined =
    List.fold_left
      (fun acc p ->
        match (p, acc) with T a, T b :: rest -> T (b ^ a) :: rest | p, acc -> p :: acc)
      [] (List.rev !out)
  in
  List.rev joined

(* ── Lexing an action ── *)

type tok =
  | Tdot
  | Tfield of string * bool  (** [.name], and whether it continues the value before it *)
  | Tvar of string  (** [$name], [$] *)
  | Tstr of string
  | Tnum of string
  | Tident of string
  | Tlparen
  | Trparen
  | Tpipe
  | Tdecl  (** := *)
  | Tassign  (** = *)
  | Tcomma

let unquote line s =
  (* A Go interpreted string literal's value. *)
  let b = Buffer.create (String.length s) in
  let n = String.length s in
  let i = ref 0 in
  while !i < n do
    if s.[!i] = '\\' && !i + 1 < n then begin
      (match s.[!i + 1] with
      | 'n' -> Buffer.add_char b '\n'
      | 't' -> Buffer.add_char b '\t'
      | 'r' -> Buffer.add_char b '\r'
      | '\\' -> Buffer.add_char b '\\'
      | '"' -> Buffer.add_char b '"'
      | '\'' -> Buffer.add_char b '\''
      | 'u' when !i + 5 < n -> (
          match int_of_string_opt ("0x" ^ String.sub s (!i + 2) 4) with
          | Some cp ->
              Buffer.add_utf_8_uchar b (Uchar.of_int cp);
              i := !i + 4
          | None -> raise (Bad (line, "a \\u escape is not hexadecimal")))
      | c -> raise (Bad (line, Printf.sprintf "the escape \\%c is not one lfm migrate reads" c)));
      i := !i + 2
    end
    else begin
      Buffer.add_char b s.[!i];
      incr i
    end;
    ()
  done;
  Buffer.contents b

let is_ident_char c =
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_'

let lex line s =
  let n = String.length s in
  let toks = ref [] in
  let i = ref 0 in
  let word j =
    let k = ref j in
    while !k < n && is_ident_char s.[!k] do
      incr k
    done;
    !k
  in
  while !i < n do
    let c = s.[!i] in
    if is_space c then incr i
    else if c = '(' then (
      toks := Tlparen :: !toks;
      incr i)
    else if c = ')' then (
      toks := Trparen :: !toks;
      incr i)
    else if c = '|' then (
      toks := Tpipe :: !toks;
      incr i)
    else if c = ',' then (
      toks := Tcomma :: !toks;
      incr i)
    else if c = ':' && !i + 1 < n && s.[!i + 1] = '=' then (
      toks := Tdecl :: !toks;
      i := !i + 2)
    else if c = '=' then (
      toks := Tassign :: !toks;
      incr i)
    else if c = '"' then begin
      let j = ref (!i + 1) in
      while !j < n && s.[!j] <> '"' do
        if s.[!j] = '\\' then j := !j + 2 else incr j
      done;
      if !j >= n then raise (Bad (line, "a string is not closed"));
      toks := Tstr (unquote line (String.sub s (!i + 1) (!j - !i - 1))) :: !toks;
      i := !j + 1
    end
    else if c = '`' then
      begin match String.index_from_opt s (!i + 1) '`' with
      | Some j ->
          toks := Tstr (String.sub s (!i + 1) (j - !i - 1)) :: !toks;
          i := j + 1
      | None -> raise (Bad (line, "a raw string is not closed"))
      end
    else if c = '\'' then
      begin match String.index_from_opt s (!i + 1) '\'' with
      | Some j ->
          let v = unquote line (String.sub s (!i + 1) (j - !i - 1)) in
          let cp = Uchar.to_int (String.get_utf_8_uchar v 0 |> Uchar.utf_decode_uchar) in
          toks := Tnum (string_of_int cp) :: !toks;
          i := j + 1
      | None -> raise (Bad (line, "a character literal is not closed"))
      end
    else if c = '.' then
      begin if !i + 1 < n && is_ident_char s.[!i + 1] && not (s.[!i + 1] >= '0' && s.[!i + 1] <= '9')
      then begin
        let j = word (!i + 1) in
        (* Attached to what is before it ($x.a, (f).a, .a.b): a field of that value. *)
        let attached =
          !i > 0 && (is_ident_char s.[!i - 1] || s.[!i - 1] = ')' || s.[!i - 1] = '$')
        in
        toks := Tfield (String.sub s (!i + 1) (j - !i - 1), attached) :: !toks;
        i := j
      end
      else (
        toks := Tdot :: !toks;
        incr i)
      end
    else if c = '$' then begin
      let j = word (!i + 1) in
      toks := Tvar (String.sub s (!i + 1) (j - !i - 1)) :: !toks;
      i := j
    end
    else if
      (c >= '0' && c <= '9')
      || ((c = '-' || c = '+') && !i + 1 < n && s.[!i + 1] >= '0' && s.[!i + 1] <= '9')
    then begin
      let j = ref (!i + 1) in
      while !j < n && (is_ident_char s.[!j] || s.[!j] = '.') do
        incr j
      done;
      toks := Tnum (String.sub s !i (!j - !i)) :: !toks;
      i := !j
    end
    else if is_ident_char c then begin
      let j = word !i in
      toks := Tident (String.sub s !i (j - !i)) :: !toks;
      i := j
    end
    else raise (Bad (line, Printf.sprintf "the character %C is not Go template syntax" c))
  done;
  List.rev !toks

(* ── Parsing a pipeline ── *)

let parse_pipeline line toks =
  let rec pipeline toks =
    (* Declarations: $a, $b := or $a = *)
    let decl, assign, toks =
      let rec vars acc = function
        | Tvar v :: Tcomma :: rest -> vars (v :: acc) rest
        | Tvar v :: Tdecl :: rest -> (List.rev (v :: acc), false, rest)
        | Tvar v :: Tassign :: rest -> (List.rev (v :: acc), true, rest)
        | _ -> raise Not_found
      in
      match vars [] toks with r -> r | exception Not_found -> ([], false, toks)
    in
    let rec cmds acc toks =
      let cmd, rest = command [] toks in
      if cmd = [] then raise (Bad (line, "a pipeline is missing a command"));
      match rest with
      | Tpipe :: rest -> cmds (cmd :: acc) rest
      | rest -> (List.rev (cmd :: acc), rest)
    in
    let cs, rest = cmds [] toks in
    ({ decl; assign; cmds = cs }, rest)
  and command acc toks =
    match toks with
    | [] | Tpipe :: _ | Trparen :: _ -> (List.rev acc, toks)
    | _ ->
        let a, rest = operand toks in
        command (a :: acc) rest
  and fields base toks =
    let rec go fs = function
      | Tfield (f, true) :: rest -> go (f :: fs) rest
      | rest -> (List.rev fs, rest)
    in
    match go [] toks with [], rest -> (base, rest) | fs, rest -> (Field (Some base, fs), rest)
  and operand toks =
    match toks with
    | Tdot :: rest -> fields Dot rest
    | Tfield (f, _) :: rest ->
        let rec go fs = function
          | Tfield (g, true) :: rest -> go (g :: fs) rest
          | rest -> (List.rev fs, rest)
        in
        let fs, rest = go [ f ] rest in
        (Field (None, fs), rest)
    | Tvar v :: rest -> fields (Var v) rest
    | Tstr s :: rest -> (Str s, rest)
    | Tnum n :: rest -> (Num n, rest)
    | Tident "true" :: rest -> (Bool true, rest)
    | Tident "false" :: rest -> (Bool false, rest)
    | Tident "nil" :: rest -> (Nil, rest)
    | Tident f :: rest -> (Ident f, rest)
    | Tlparen :: rest -> (
        let p, rest = pipeline rest in
        match rest with
        | Trparen :: rest -> fields (Paren p) rest
        | _ -> raise (Bad (line, "a parenthesis is not closed")))
    | _ -> raise (Bad (line, "an operand is missing"))
  in
  match pipeline toks with
  | p, [] -> p
  | _, _ -> raise (Bad (line, "unexpected tokens after a pipeline"))

(* ── Structure ── *)

let keyword s =
  (* The leading word of an action, and the rest. *)
  let s = String.trim s in
  let n = String.length s in
  let i = ref 0 in
  while !i < n && is_ident_char s.[!i] do
    incr i
  done;
  (String.sub s 0 !i, String.trim (String.sub s !i (n - !i)))

let parse src =
  try
    let ps = ref (pieces src) in
    let next () =
      match !ps with
      | p :: rest ->
          ps := rest;
          Some p
      | [] -> None
    in
    (* Parse nodes until one of [stops] (an action keyword); answer the nodes and the stop seen. *)
    let rec nodes stops =
      let acc = ref [] in
      let rec go () =
        match next () with
        | None -> (List.rev !acc, None)
        | Some (T s) ->
            if s <> "" then acc := Text s :: !acc;
            go ()
        | Some (A (inner, line)) -> (
            if String.length inner >= 2 && String.sub inner 0 2 = "/*" then begin
              let body = String.sub inner 2 (String.length inner - 2) in
              let body =
                match Lfm_base.Text.find body "*/" with
                | Some k -> String.sub body 0 k
                | None -> body
              in
              acc := Comment (String.trim body) :: !acc;
              go ()
            end
            else
              let kw, rest = keyword inner in
              let pipe () = parse_pipeline line (lex line rest) in
              match kw with
              | ("end" | "else") when List.mem kw stops -> (List.rev !acc, Some (kw, rest, line))
              | "end" | "else" -> raise (Bad (line, Printf.sprintf "{{%s}} without an opening" kw))
              | "if" ->
                  acc := control `If (pipe ()) line :: !acc;
                  go ()
              | "with" ->
                  acc := control `With (pipe ()) line :: !acc;
                  go ()
              | "range" ->
                  let p = pipe () in
                  let body, stop = nodes [ "end"; "else" ] in
                  let else_ =
                    match stop with
                    | Some ("else", _, _) -> (
                        let e, stop = nodes [ "end" ] in
                        match stop with
                        | Some ("end", _, _) -> Some e
                        | _ -> raise (Bad (line, "range is not closed with {{end}}")))
                    | Some ("end", _, _) -> None
                    | _ -> raise (Bad (line, "range is not closed with {{end}}"))
                  in
                  acc := Range { pipe = p; body; else_; line } :: !acc;
                  go ()
              | "define" ->
                  let name =
                    match lex line rest with
                    | [ Tstr s ] -> s
                    | _ -> raise (Bad (line, "define takes one name in quotes"))
                  in
                  let body, stop = nodes [ "end" ] in
                  (match stop with
                  | Some ("end", _, _) -> ()
                  | _ -> raise (Bad (line, "define is not closed with {{end}}")));
                  acc := Define { name; body; line } :: !acc;
                  go ()
              | "block" ->
                  (* {{block "n" p}}…{{end}}: define it, and call it here. *)
                  let name, arg =
                    match lex line rest with
                    | Tstr s :: more ->
                        (s, if more = [] then None else Some (parse_pipeline line more))
                    | _ -> raise (Bad (line, "block takes a name in quotes"))
                  in
                  let body, stop = nodes [ "end" ] in
                  (match stop with
                  | Some ("end", _, _) -> ()
                  | _ -> raise (Bad (line, "block is not closed with {{end}}")));
                  acc := Template { name; arg; line } :: Define { name; body; line } :: !acc;
                  go ()
              | "template" ->
                  let name, arg =
                    match lex line rest with
                    | Tstr s :: more ->
                        (s, if more = [] then None else Some (parse_pipeline line more))
                    | _ -> raise (Bad (line, "template takes a name in quotes"))
                  in
                  acc := Template { name; arg; line } :: !acc;
                  go ()
              | "break" ->
                  acc := Break line :: !acc;
                  go ()
              | "continue" ->
                  acc := Continue line :: !acc;
                  go ()
              | _ ->
                  acc := Action (parse_pipeline line (lex line inner), line) :: !acc;
                  go ())
      in
      go ()
    (* if/with with else, else if, else with. *)
    and control kind first line =
      let rec branches acc p =
        let body, stop = nodes [ "end"; "else" ] in
        let acc = (p, body) :: acc in
        match stop with
        | Some ("end", _, _) -> (List.rev acc, None)
        | Some ("else", rest, l) -> (
            let kw, more = keyword rest in
            match kw with
            | ("if" | "with") when (kw = "if" && kind = `If) || (kw = "with" && kind = `With) ->
                branches acc (parse_pipeline l (lex l more))
            | "" ->
                let e, stop = nodes [ "end" ] in
                (match stop with
                | Some ("end", _, _) -> ()
                | _ -> raise (Bad (line, "an else is not closed with {{end}}")));
                (List.rev acc, Some e)
            | _ -> raise (Bad (l, "else " ^ kw ^ " cannot follow here")))
        | _ -> raise (Bad (line, "a block is not closed with {{end}}"))
      in
      let bs, else_ = branches [] first in
      match kind with
      | `If -> If { branches = bs; else_; line }
      | `With -> With { branches = bs; else_; line }
    in
    match nodes [] with
    | ns, None -> Ok ns
    | _, Some (_, _, l) -> Error (l, "an {{end}} or {{else}} has no opening")
  with Bad (l, m) -> Error (l, m)

let rec show_arg = function
  | Dot -> "."
  | Field (None, fs) -> "." ^ String.concat "." fs
  | Field (Some a, fs) -> show_arg a ^ "." ^ String.concat "." fs
  | Var v -> "$" ^ v
  | Str s -> Printf.sprintf "%S" s
  | Num n -> n
  | Bool b -> string_of_bool b
  | Nil -> "nil"
  | Ident f -> f
  | Paren p -> "(" ^ show_pipeline p ^ ")"

and show_pipeline p =
  (match p.decl with
    | [] -> ""
    | vs -> String.concat ", " (List.map (fun v -> "$" ^ v) vs) ^ if p.assign then " = " else " := ")
  ^ String.concat " | " (List.map (fun c -> String.concat " " (List.map show_arg c)) p.cmds)

(* ── Tests ── *)

let%test "text and actions, trim markers applied, comments kept" =
  match parse "<p>\n  {{- .title -}}\n  </p>{{/* note */}}" with
  | Ok
      [
        Text "<p>";
        Action ({ cmds = [ [ Field (None, [ "title" ]) ] ]; _ }, 2);
        Text "</p>";
        Comment "note";
      ] ->
      true
  | _ -> false

let%test "control structures nest, with else if and range else" =
  match
    parse
      {|{{if eq .a 1}}one{{else if .b}}b{{else}}none{{end}}{{range $i, $v := .xs}}{{$v.n}}{{else}}empty{{end}}{{with .p}}{{.q}}{{end}}|}
  with
  | Ok
      [
        If { branches = [ _; _ ]; else_ = Some [ Text "none" ]; _ };
        Range { pipe = { decl = [ "i"; "v" ]; _ }; else_ = Some [ Text "empty" ]; _ };
        With { branches = [ _ ]; else_ = None; _ };
      ] ->
      true
  | _ -> false

let%test "pipelines, parentheses, fields after values, templates and defines" =
  match
    parse
      {|{{(index .xs 1).note}}{{.a | printf "%s"}}{{template "partials/x.html.tmpl" (dict "root" $ "c" .)}}{{define "c"}}{{.c.t}}{{end}}|}
  with
  | Ok
      [
        Action ({ cmds = [ [ Field (Some (Paren _), [ "note" ]) ] ]; _ }, _);
        Action ({ cmds = [ [ Field (None, [ "a" ]) ]; [ Ident "printf"; Str "%s" ] ]; _ }, _);
        Template { name = "partials/x.html.tmpl"; arg = Some _; _ };
        Define { name = "c"; _ };
      ] ->
      true
  | _ -> false

let%test "errors name their line" =
  match parse "a\n{{if .x}}\nb" with Error (2, _) -> true | _ -> false

let%test "strings hold braces and escapes; a lone brace is text" =
  match parse {|{ {{"}}\"x"}} }|} with
  | Ok [ Text "{ "; Action ({ cmds = [ [ Str "}}\"x" ] ]; _ }, _); Text " }" ] -> true
  | _ -> false

let%test "a field after a space is a new argument; attached, it continues the value" =
  match parse {|{{index $.urls .key}}{{$x.a.b}}|} with
  | Ok
      [
        Action
          ( {
              cmds =
                [ [ Ident "index"; Field (Some (Var ""), [ "urls" ]); Field (None, [ "key" ]) ] ];
              _;
            },
            _ );
        Action ({ cmds = [ [ Field (Some (Var "x"), [ "a"; "b" ]) ] ]; _ }, _);
      ] ->
      true
  | _ -> false
