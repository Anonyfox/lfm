(* Where the JS or CSS seen so far has left off: in code, or inside a string, a template literal, a
   regular expression or a comment. Fed one character at a time; what it allocates is per
   identifier (its text, once it ends) and per bracket (a "(" or "${" pushes onto a stack).

   JS needs a tokenizer's one hard decision: whether a "/" starts a regular expression or divides.
   As tokenizers decide it: a regex where a value cannot end, that is after an operator, an opening
   bracket, a comma, a colon, a semicolon, the start, or one of the keywords that take an expression
   (return, typeof, …); division after a value (a name, a number, a closing bracket, a string). *)

type lang = Lfm_html.Html.lang = Js | Css

let tag = Lfm_html.Html.raw_tag

type where = In_code | In_rule | In_unsure | In_string | In_template | In_regex | In_comment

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
  mutable prev : char;  (** the character before this one in code, spaces included *)
  mutable prev2 : char;  (** and the one before that *)
  mutable property : bool;  (** the identifier being read follows a ".": a name, never a keyword *)
  mutable bol : bool;  (** only whitespace since the line began *)
  mutable dashes_at_bol : bool;  (** the last "--" began a line: "-->" there is a comment *)
  outer : int;  (** CSS: the block depth at the start, 1 for a style attribute's declarations *)
  mutable depth : int;  (** CSS: the blocks open *)
  mutable in_value : bool;  (** CSS: after a declaration's ":", before its ";" or the block's end *)
  mutable unsure : bool;
      (** JS: a "/" on this line may have been a regex or a division (after "}" or a word that is a
          keyword in some places and a name in others), so where a value lands is not known *)
}

let create ?(declarations = false) ~lang () =
  let js = lang = Js in
  let outer = if declarations then 1 else 0 in
  {
    js;
    mode = Code;
    last = '\000';
    last_word = "";
    word = Buffer.create 16;
    braces = [];
    parens = [];
    prev = '\000';
    prev2 = '\000';
    property = false;
    bol = true;
    dashes_at_bol = false;
    outer;
    depth = outer;
    in_value = false;
    unsure = false;
  }

let reset t =
  t.mode <- Code;
  t.last <- '\000';
  t.last_word <- "";
  Buffer.clear t.word;
  t.braces <- [];
  t.parens <- [];
  t.prev <- '\000';
  t.prev2 <- '\000';
  t.property <- false;
  t.bol <- true;
  t.dashes_at_bol <- false;
  t.depth <- t.outer;
  t.in_value <- false;
  t.unsure <- false

let ident c = match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '$' -> true | _ -> false
let space c = c = ' ' || c = '\t' || c = '\n' || c = '\r' || c = '\012'

let keyword_before_expression = function
  | "return" | "typeof" | "case" | "do" | "else" | "in" | "new" | "delete" | "void" | "throw"
  | "instanceof" ->
      true
  | _ -> false

(* Where a "/" cannot be told apart without parsing: after "}" (a block's end, or an object
   literal's) and after of, yield, await and let (keywords in some places, names in others). *)
let undecidable t =
  t.last = '}' || (ident t.last && List.mem t.last_word [ "of"; "yield"; "await"; "let" ])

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

(* A property name (x.in, a?.return) is a name, whatever word it is: a "/" after it divides. *)
let end_word t =
  if Buffer.length t.word > 0 then (
    t.last_word <- (if t.property then "" else Buffer.contents t.word);
    Buffer.clear t.word)

(* The two characters before [c] in code and where the line stands, for "++", "--" and "-->". *)
let note t c =
  if c = '-' && t.prev <> '-' then t.dashes_at_bol <- t.bol;
  if c = '\n' then t.bol <- true else if not (space c) then t.bol <- false;
  t.prev2 <- t.prev;
  t.prev <- c

(* CSS: where a declaration's value starts and ends, the only place a printed value may go. A
   selector's ":" (a:hover) is outside any block; one inside a block starts a value. *)
let css_structure t c =
  match c with
  | '{' ->
      t.depth <- t.depth + 1;
      t.in_value <- false
  | '}' ->
      t.depth <- max 0 (t.depth - 1);
      t.in_value <- false
  | ';' -> t.in_value <- false
  | ':' when t.depth > 0 -> t.in_value <- true
  | _ -> ()

let rec code t c =
  let p1 = t.prev and p2 = t.prev2 in
  note t c;
  if not t.js then css_structure t c;
  if ident c then (
    if Buffer.length t.word = 0 then (
      t.last_word <- "";
      t.property <- t.last = '.');
    Buffer.add_char t.word c;
    t.last <- c)
  else (
    end_word t;
    match c with
    (* A postfix ++ or -- ends a value (a++ / 2 divides); a prefix one is followed by a name. *)
    | ('+' | '-') when t.js && p1 = c && p2 <> c -> value_ended t
    (* "-->" with only whitespace before it on its line is a comment to the line's end in a classic
       script (ECMAScript Annex B), as browsers read it. *)
    | '>' when t.js && p1 = '-' && p2 = '-' && t.dashes_at_bol -> t.mode <- Line_comment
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
  (* Outside code, only line starts matter to "-->"; the characters before it are code's own. *)
  if t.mode <> Code && t.mode <> Slash then (
    if c = '\n' then t.bol <- true;
    t.prev <- '\000';
    t.prev2 <- '\000');
  match t.mode with
  | Code -> code t c
  | Code_escape ->
      t.mode <- Code;
      t.last <- 'a'
  | Slash ->
      if t.js && c = '/' then t.mode <- Line_comment
      else if c = '*' then t.mode <- Block_comment
      else (
        (* Read one way (a regex after "}", as a statement would have it), but marked: no value
           goes anywhere on this line. *)
        if t.js && undecidable t then t.unsure <- true;
        if t.js && regex_here t then (
          t.mode <- Regex;
          step t c)
        else (
          (* Division (or, in CSS, a lone slash): the slash is the last significant character. *)
          t.mode <- Code;
          t.last <- '/';
          t.last_word <- "";
          code t c))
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

(* A line ends both readings of an undecidable "/": a regex cannot span lines. *)
let step t c =
  step t c;
  if c = '\n' && t.mode = Code then t.unsure <- false

let feed t s = String.iter (step t) s

(* A printed value sits here: a literal in code, so what follows reads as after any value (a "/"
   divides). Whatever was pending before it (a "/") was code. *)
let value t =
  if t.mode = Slash then t.mode <- Code;
  end_word t;
  value_ended t;
  t.prev <- 'a';
  t.prev2 <- 'a'

(* Where a value printed now would land. A pending "/" lands in a regex where one could start. *)
let where t =
  let code = if t.js || t.in_value then In_code else In_rule in
  if t.unsure then In_unsure
  else
    match t.mode with
    | Code | Code_escape -> code
    | Slash -> if t.js && regex_here t then In_regex else code
    | Quote _ | Quote_escape _ -> In_string
    | Template | Template_escape | Template_dollar -> In_template
    | Regex | Regex_escape | Regex_class | Regex_class_escape -> In_regex
    | Line_comment | Block_comment | Block_star -> In_comment

let%test "JS: strings, templates with ${…}, regexes and comments, told apart" =
  let at s =
    let t = create ~lang:Js () in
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
  (* a postfix ++ or -- ends a value: what follows divides *)
  && at "y = n++ / 2; s = \"/\"; t = " = In_code
  && at "y = n-- / 2; s = \"/\"; t = " = In_code
  && at "y = ++n; z = /" = In_regex
  (* a property is a name, whatever word it is *)
  && at "y = x.in / 2; s = \"/\"; t = " = In_code
  && at "y = a?.return / 2; s = \"/\"; t = " = In_code
  && at "y = x in /" = In_regex
  (* "-->" at a line's start is a comment to its end; elsewhere a-- > b *)
  && at "x = 1;\n  --> /* not a comment opener\ns = \"*/\"; t = \"" = In_string
  && at "x = 1;\n--> '\nt = " = In_code
  && at "if (a-->b) t = " = In_code
  (* a "/" after "}" or a word that may be a name: nothing on that line, read either way *)
  && at "var x = {} /\"/i, y = " = In_unsure
  && at "var of = 2; z = of /\"/i, y = " = In_unsure
  && at "if (a) {} /re/.test(s);\nt = " = In_code
  (* after a printed value, a "/" divides *)
  && (let t = create ~lang:Js () in
      feed t "const x = ";
      value t;
      feed t " / 2, s = \"/";
      where t = In_string)
  &&
  let t = create ~lang:Js () in
  feed t "const avg = ";
  value t;
  feed t " / ";
  where t = In_code

let%test "CSS: strings and comments only; a slash is a slash" =
  let at s =
    let t = create ~lang:Css () in
    feed t s;
    where t
  in
  at "a { b: " = In_code
  && at "a { content: '" = In_string
  && at "a { /* x" = In_comment
  && at "a { grid-area: 1 / " = In_code
  && at "a { b: url(//x) } c { d: " = In_code
  && at ".a\\'b{} .c{content:'" = In_string
  (* values go only into a declaration's value *)
  && at "" = In_rule
  && at "a:hover { " = In_rule
  && at "a { b: 1; " = In_rule
  && at "a { b: 1 } " = In_rule
  && at "@media (min-width: 1px) { a { b: " = In_code
  &&
  let t = create ~declarations:true ~lang:Css () in
  feed t "color: red; ";
  let between = where t in
  feed t "background: ";
  between = In_rule && where t = In_code
