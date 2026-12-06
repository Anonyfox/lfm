(* Where the JS or CSS seen so far has left off: in code, or inside a string, a template literal, a
   regular expression or a comment. Fed one character at a time; nothing is allocated per character
   except an identifier's text once it ends.

   JS needs a tokenizer's one hard decision: whether a "/" starts a regular expression or divides.
   As tokenizers decide it: a regex where a value cannot end, that is after an operator, an opening
   bracket, a comma, a colon, a semicolon, the start, or one of the keywords that take an expression
   (return, typeof, …); division after a value (a name, a number, a closing bracket, a string). *)

type where = In_code | In_string | In_template | In_regex | In_comment

type mode =
  | Code
  | Code_escape  (** after a backslash in code: the next character is part of a name *)
  | Slash  (** a "/" in code, waiting for the next character to tell comment, regex or division *)
  | Quote of char
  | Quote_escape of char
  | Template
  | Template_escape
  | Template_dollar
  | Regex
  | Regex_escape
  | Regex_class
  | Regex_class_escape
  | Line_comment
  | Block_comment
  | Block_star

type t = {
  js : bool;
  mutable mode : mode;
  mutable last : char;  (** the last significant character in code; '\000' at the start *)
  mutable last_word : string;  (** the identifier that [last] ends, or "" *)
  word : Buffer.t;  (** the identifier being read *)
  mutable braces : int list;  (** for each open "${" in a template: the braces opened since *)
  mutable parens : bool list;
      (** for each open "(": whether it is a condition (after if, while, for, with), after whose ")"
          an expression starts, so a "/" there is a regex *)
}

let create ~js =
  {
    js;
    mode = Code;
    last = '\000';
    last_word = "";
    word = Buffer.create 16;
    braces = [];
    parens = [];
  }

let reset t =
  t.mode <- Code;
  t.last <- '\000';
  t.last_word <- "";
  Buffer.clear t.word;
  t.braces <- [];
  t.parens <- []

let ident c = match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '$' -> true | _ -> false
let space c = c = ' ' || c = '\t' || c = '\n' || c = '\r' || c = '\012'

let keyword_before_expression = function
  | "return" | "typeof" | "case" | "do" | "else" | "in" | "of" | "new" | "delete" | "void" | "throw"
  | "yield" | "await" | "instanceof" ->
      true
  | _ -> false

(* Whether a "/" here starts a regular expression. *)
let regex_here t =
  match t.last with
  | '\000' | '(' | ',' | '=' | ':' | '[' | '!' | '&' | '|' | '?' | '{' | '}' | ';' | '+' | '-' | '*'
  | '%' | '<' | '>' | '~' | '^' ->
      true
  | c when ident c -> keyword_before_expression t.last_word
  | _ -> false

(* A value just ended (a string, a regex, a template): a "/" after it divides. *)
let value_ended t =
  t.last <- 'a';
  t.last_word <- ""

let end_word t =
  if Buffer.length t.word > 0 then (
    t.last_word <- Buffer.contents t.word;
    Buffer.clear t.word)

let rec code t c =
  if ident c then (
    if Buffer.length t.word = 0 then t.last_word <- "";
    Buffer.add_char t.word c;
    t.last <- c)
  else (
    end_word t;
    match c with
    | '\\' ->
        (* An escape in code (CSS's \', JS's \u0041 in a name): the next character is not syntax. *)
        t.mode <- Code_escape
    | '(' ->
        t.parens <- List.mem t.last_word [ "if"; "while"; "for"; "with" ] :: t.parens;
        t.last <- c;
        t.last_word <- ""
    | ')' -> (
        match t.parens with
        | condition :: rest ->
            t.parens <- rest;
            (* After a condition's ")" a statement starts: a "/" there opens a regex. *)
            t.last <- (if condition then ';' else ')');
            t.last_word <- ""
        | [] ->
            t.last <- c;
            t.last_word <- "")
    | '"' | '\'' -> t.mode <- Quote c
    | '`' when t.js -> t.mode <- Template
    | '/' -> t.mode <- Slash
    | '{' when t.braces <> [] -> (
        t.last <- c;
        match t.braces with n :: r -> t.braces <- (n + 1) :: r | [] -> ())
    | '}' when t.braces <> [] -> (
        match t.braces with
        | 0 :: r ->
            (* The end of a "${…}": back in the template. *)
            t.braces <- r;
            t.mode <- Template
        | n :: r ->
            t.last <- c;
            t.braces <- (n - 1) :: r
        | [] -> ())
    | c when space c -> ()
    | c ->
        t.last <- c;
        t.last_word <- "")

and step t c =
  match t.mode with
  | Code -> code t c
  | Code_escape ->
      t.mode <- Code;
      t.last <- 'a'
  | Slash ->
      if t.js && c = '/' then t.mode <- Line_comment
      else if c = '*' then t.mode <- Block_comment
      else if t.js && regex_here t then (
        t.mode <- Regex;
        step t c)
      else (
        (* Division (or, in CSS, a lone slash): the slash is the last significant character. *)
        t.mode <- Code;
        t.last <- '/';
        t.last_word <- "";
        code t c)
  | Quote q ->
      if c = '\\' then t.mode <- Quote_escape q
      else if c = q || c = '\n' then (
        t.mode <- Code;
        value_ended t)
  | Quote_escape q -> t.mode <- Quote q
  | Template -> (
      match c with
      | '\\' -> t.mode <- Template_escape
      | '`' ->
          t.mode <- Code;
          value_ended t
      | '$' -> t.mode <- Template_dollar
      | _ -> ())
  | Template_escape -> t.mode <- Template
  | Template_dollar ->
      if c = '{' then (
        t.braces <- 0 :: t.braces;
        t.mode <- Code;
        t.last <- '{';
        t.last_word <- "")
      else (
        t.mode <- Template;
        step t c)
  | Regex -> (
      match c with
      | '\\' -> t.mode <- Regex_escape
      | '[' -> t.mode <- Regex_class
      | '/' ->
          t.mode <- Code;
          value_ended t
      | '\n' -> t.mode <- Code
      | _ -> ())
  | Regex_escape -> t.mode <- Regex
  | Regex_class -> (
      match c with '\\' -> t.mode <- Regex_class_escape | ']' -> t.mode <- Regex | _ -> ())
  | Regex_class_escape -> t.mode <- Regex_class
  | Line_comment -> if c = '\n' then t.mode <- Code
  | Block_comment -> if c = '*' then t.mode <- Block_star
  | Block_star -> if c = '/' then t.mode <- Code else if c <> '*' then t.mode <- Block_comment

let feed t s = String.iter (step t) s

(* Where a value printed now would land. A pending "/" lands in a regex where one could start. *)
let where t =
  match t.mode with
  | Code | Code_escape -> In_code
  | Slash -> if t.js && regex_here t then In_regex else In_code
  | Quote _ | Quote_escape _ -> In_string
  | Template | Template_escape | Template_dollar -> In_template
  | Regex | Regex_escape | Regex_class | Regex_class_escape -> In_regex
  | Line_comment | Block_comment | Block_star -> In_comment

let%test "JS: strings, templates with ${…}, regexes and comments, told apart" =
  let at s =
    let t = create ~js:true in
    feed t s;
    where t
  in
  at "const a = " = In_code
  && at "const a = '" = In_string
  && at "const a = 'x\\'" = In_string
  && at "const r = /x" = In_regex
  && at "const r = /[/" = In_regex
  && at "const r = /'/; s = '" = In_string
  && at "const r = /'/; s = 1; t = " = In_code
  && at "x = a / b; y = " = In_code
  && at "return /" = In_regex
  && at "if (a) b = c / d; e = " = In_code
  && at "t = `a ${" = In_code
  && at "t = `a ${ {x: 1} } b " = In_template
  && at "t = `a ${ f(`b ${ 1 }`) } c" = In_template
  && at "t = `a ${ 1 } b`; c = " = In_code
  && at "// '" = In_comment
  && at "/* ' */ x = " = In_code
  && at "x = 1 /" = In_code
  && at "if (a) /'/.test(s); x = " = In_code
  && at "f(a) / 2; x = " = In_code

let%test "CSS: strings and comments only; a slash is a slash" =
  let at s =
    let t = create ~js:false in
    feed t s;
    where t
  in
  at "a { b: " = In_code
  && at "a { content: '" = In_string
  && at "a { /* x" = In_comment
  && at "a { grid-area: 1 / " = In_code
  && at "a { b: url(//x) } c { d: " = In_code
  && at ".a\\'b{} .c{content:'" = In_string
