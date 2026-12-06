module A = Ast

type part = Lit of string | Hole of A.expr

type attr =
  | Attr of { name : string; value : part list option; loc : A.loc }
  | Attr_if of { branches : (A.expr * attr list) list; else_ : attr list option; loc : A.loc }

type node =
  | Text of string * A.loc
  | Print of A.expr
  | Element of {
      name : string;
      attrs : attr list;
      children : node list;
      self_closing : bool;
      loc : A.loc;
    }
  | Raw_element of { lang : Lit.lang; attrs : attr list; body : part list; loc : A.loc }
  | Comment of string
  | Doctype of string
  | If of { branches : (A.expr * node list) list; else_ : node list option; loc : A.loc }
  | For of {
      targets : string list;
      iter : A.expr;
      body : node list;
      empty : node list option;
      uses_loop : bool;  (** The body reads [loop]: only then is it built per item. *)
      loc : A.loc;
    }
  | Set of { name : string; value : A.expr; loc : A.loc }
  | Call_block of { name : string; kwargs : (string * A.expr) list; body : node list; loc : A.loc }

(* What one node holds directly: its expressions (attributes and raw bodies included) and its child
   node lists. Every walk over the tree is built on these two matches. *)
let rec attr_exprs = function
  | Attr { value; _ } ->
      Option.fold ~none:[]
        ~some:(List.filter_map (function Hole e -> Some e | Lit _ -> None))
        value
  | Attr_if { branches; else_; _ } ->
      List.concat_map (fun (c, l) -> c :: List.concat_map attr_exprs l) branches
      @ Option.fold ~none:[] ~some:(List.concat_map attr_exprs) else_

let node_exprs = function
  | Text _ | Comment _ | Doctype _ -> []
  | Print e -> [ e ]
  | Element { attrs; _ } -> List.concat_map attr_exprs attrs
  | Raw_element { attrs; body; _ } ->
      List.concat_map attr_exprs attrs
      @ List.filter_map (function Hole e -> Some e | Lit _ -> None) body
  | If { branches; _ } -> List.map fst branches
  | For { iter; _ } -> [ iter ]
  | Set { value; _ } -> [ value ]
  | Call_block { kwargs; _ } -> List.map snd kwargs

let node_kids = function
  | Text _ | Comment _ | Doctype _ | Print _ | Raw_element _ | Set _ -> []
  | Element { children; _ } -> [ children ]
  | If { branches; else_; _ } -> List.map snd branches @ Option.to_list else_
  | For { body; empty; _ } -> body :: Option.to_list empty
  | Call_block { body; _ } -> [ body ]

(* Whether [f] holds for any expression in the nodes, attributes and raw bodies included. *)
let rec exists_expr f nodes =
  List.exists
    (fun n -> List.exists (A.exists f) (node_exprs n) || List.exists (exists_expr f) (node_kids n))
    nodes

(* [node] on every node and [expr] on every expression in it, in document order. *)
let rec iter ?(node = ignore) ~expr nodes =
  List.iter
    (fun n ->
      node n;
      List.iter (A.iter expr) (node_exprs n);
      List.iter (iter ~node ~expr) (node_kids n))
    nodes

let url_attr = function
  | "href" | "src" | "action" | "formaction" | "poster" | "srcset" | "cite" | "data" | "ping"
  | "xlink:href" ->
      true
  | _ -> false

let lower = String.lowercase_ascii

(* An expression may not sit inside a JS or CSS string or comment: refused with the right fix. *)
let refuse_in_literal ~(lang : Lit.lang) (e : A.expr) (where : Lit.where) =
  let js = lang = Lit.Js in
  let lang = if js then "JS" else "CSS" in
  (* A script value is printed as a JS literal already: | tojson would make a string of the JSON. *)
  (match e.e with
  | A.Filter { name = Tojson; _ } when js ->
      raise (A.Problem (e.loc, "Values in a script are JSON literals already.", "Drop | tojson."))
  | _ -> ());
  match where with
  | In_code -> ()
  | In_unsure ->
      raise
        (A.Problem
           ( e.loc,
             "An expression on a line where a \"/\" may start a regular expression or divide, so \
              where the value lands cannot be known.",
             "Put the value on a line of its own: const v = {{ … }};" ))
  | In_rule ->
      raise
        (A.Problem
           ( e.loc,
             "An expression outside a CSS declaration's value, where it could add rules or imports.",
             "Print values after a property only: color: {{ … }}; or --x: {{ … }};" ))
  | In_comment ->
      raise
        (A.Problem
           (e.loc, "An expression inside a " ^ lang ^ " comment.", "Move it out of the comment."))
  | (In_string | In_template) when js ->
      raise
        (A.Problem
           ( e.loc,
             "An expression inside a JS string literal.",
             "Drop the quotes: the value is printed as a JS literal already." ))
  | In_regex ->
      raise
        (A.Problem
           ( e.loc,
             "An expression inside a JS regular expression.",
             "Build the pattern in JS from the value: new RegExp(value)." ))
  | In_string | In_template ->
      raise
        (A.Problem
           ( e.loc,
             "An expression inside a CSS string.",
             "Use a custom property: --x: {{ … }}; and var(--x)." ))

(* A start tag under construction. *)
type phase =
  | Tag_name
  | Before_attr
  | Attr_name
  | After_attr_name
  | Before_value
  | Value of char
  | Unquoted

type tag = {
  tname : Buffer.t;
  tloc : A.loc;
  mutable phase : phase;
  mutable attrs : attr list; (* reversed *)
  names : (string, unit) Hashtbl.t; (* every attribute name in [attrs], lowercased *)
  aname : Buffer.t;
  mutable aloc : A.loc;
  mutable parts : part list; (* reversed *)
  abuf : Buffer.t;
  css : Lit.t; (* inside style="…" *)
  mutable css_ref : bool; (* style="…" holds a "&": the browser decodes it before CSS reads it *)
  mutable slash : bool;
}

type frame = { name : string; fattrs : attr list; floc : A.loc; mutable kids : node list }

type mode =
  | Data
  | In_tag of tag
  | End_tag of Buffer.t * A.loc
  | In_comment of Buffer.t
  | In_decl of Buffer.t
  | In_raw of {
      rlang : Lit.lang;
      rattrs : attr list;
      rloc : A.loc;
      buf : Buffer.t;
      mutable rparts : part list;
      lit : Lit.t;
      mutable closing : int option;  (** the end tag began: the raw text ends here; to its '>' *)
    }

(* [root] collects the top-level nodes; [open_] holds the open elements, innermost first. *)
type b = {
  mutable mode : mode;
  root : frame;
  mutable open_ : frame list;
  text : Buffer.t;
  mutable text_loc : A.loc;
  mutable line : int; (* the position of the character being fed *)
  mutable col : int;
  in_foreign : bool; (* a block's body inside <svg> or <math>: its elements are foreign too *)
  in_foreign_code : bool; (* a block's body inside an SVG or MathML script or style *)
}

let here b : A.loc = { line = b.line; column = b.col }

let fresh_tag loc =
  {
    tname = Buffer.create 8;
    tloc = loc;
    phase = Tag_name;
    attrs = [];
    names = Hashtbl.create 8;
    aname = Buffer.create 8;
    aloc = loc;
    parts = [];
    abuf = Buffer.create 16;
    css = Lit.create ~declarations:true ~lang:Css ();
    css_ref = false;
    slash = false;
  }

let top b = match b.open_ with f :: _ -> f | [] -> b.root

let emit b n =
  let f = top b in
  f.kids <- n :: f.kids

let flush_text b =
  if Buffer.length b.text > 0 then (
    emit b (Text (Buffer.contents b.text, b.text_loc));
    Buffer.clear b.text)

let flush_lit t =
  if Buffer.length t.abuf > 0 then (
    t.parts <- Lit (Buffer.contents t.abuf) :: t.parts;
    Buffer.clear t.abuf)

(* Every attribute name set so far, those inside {% if %} branches included. *)
let rec attr_names = function
  | Attr a -> [ lower a.name ]
  | Attr_if { branches; else_; _ } ->
      List.concat_map (fun (_, l) -> List.concat_map attr_names l) branches
      @ Option.fold ~none:[] ~some:(List.concat_map attr_names) else_

(* A name joins the tag once: a plain attribute and an {% if %} that may set it, or two such ifs,
   would both end up on the element. *)
let claim t loc name =
  let l = lower name in
  if Hashtbl.mem t.names l then
    raise
      (A.Problem
         ( loc,
           Printf.sprintf "The attribute %s is set twice on this tag." name,
           "Keep one of them; branches of one {% if %} may each set it." ));
  Hashtbl.replace t.names l ()

let finish_attr t ~valued =
  if Buffer.length t.aname > 0 then (
    let name = Buffer.contents t.aname in
    claim t t.aloc name;
    flush_lit t;
    t.attrs <-
      Attr { name; value = (if valued then Some (List.rev t.parts) else None); loc = t.aloc }
      :: t.attrs;
    Buffer.clear t.aname;
    t.parts <- [];
    Lit.reset t.css;
    t.css_ref <- false)

(* Whether the current element is SVG or MathML. Browsers parse HTML again inside an integration
   point (foreignObject, desc and title in SVG; the text elements and annotation-xml in MathML), so
   the innermost of those, or of svg and math, decides. *)
let html_annotation attrs =
  List.exists
    (function
      | Attr { name; value = Some [ Lit v ]; _ } ->
          lower name = "encoding"
          && List.mem
               (String.lowercase_ascii (String.trim v))
               [ "text/html"; "application/xhtml+xml" ]
      | _ -> false)
    attrs

let foreign b =
  let rec go = function
    | [] -> b.in_foreign
    | f :: rest -> (
        match f.name with
        | ("foreignObject" | "desc" | "title" | "mi" | "mo" | "mn" | "ms" | "mtext") when go rest ->
            false
        (* annotation-xml holds HTML only when its encoding says so. *)
        | "annotation-xml" when go rest && html_annotation f.fattrs -> false
        | "svg" | "math" -> true
        | _ -> go rest)
  in
  go b.open_

(* HTML start tags that end SVG or MathML content where they appear (the HTML parser's breakout
   list): the browser closes the <svg> and reads on as HTML, so the tree lfm sees would not be the
   page's. Refused there. *)
let breakout name attrs =
  List.mem name
    [
      "b";
      "big";
      "blockquote";
      "body";
      "br";
      "center";
      "code";
      "dd";
      "div";
      "dl";
      "dt";
      "em";
      "embed";
      "h1";
      "h2";
      "h3";
      "h4";
      "h5";
      "h6";
      "head";
      "hr";
      "i";
      "img";
      "li";
      "listing";
      "menu";
      "meta";
      "nobr";
      "ol";
      "p";
      "pre";
      "ruby";
      "s";
      "small";
      "span";
      "strong";
      "strike";
      "sub";
      "sup";
      "table";
      "tt";
      "u";
      "ul";
      "var";
    ]
  || name = "font"
     && List.exists
          (function
            | Attr { name; _ } -> List.mem (lower name) [ "color"; "face"; "size" ]
            | Attr_if _ -> true)
          attrs

(* Inside an SVG or MathML script or style, in this builder or the one around a block: its text runs
   after the parser decoded it, so an escaped value would be code again, and none goes there. *)
let foreign_code b =
  foreign b
  && (b.in_foreign_code || List.exists (fun f -> Html.raw_text (lower f.name) <> None) b.open_)

let foreign_code_err loc =
  raise
    (A.Problem
       ( loc,
         "An expression or component inside an SVG or MathML script or style, whose text the \
          browser decodes before running it.",
         "Move the script or style out of the <svg>, into the page's own HTML." ))

(* Every attribute a tag may end up with, through every branch. *)
let rec all_attrs attrs =
  List.concat_map
    (function
      | Attr { name; value; _ } -> [ (lower name, value) ]
      | Attr_if { branches; else_; _ } ->
          List.concat_map (fun (_, l) -> all_attrs l) branches
          @ Option.fold ~none:[] ~some:all_attrs else_)
    attrs

let holes = List.filter_map (function Hole (e : A.expr) -> Some e | Lit _ -> None)

(* SVG animation can set href to its values: <animate attributeName="href" values="…"> is a link that
   no URL check sees, so no expression may supply those values, or the attribute it animates. *)
let animation_check lname attrs =
  if List.mem lname [ "animate"; "set"; "animatemotion"; "animatetransform" ] then
    let all = all_attrs attrs in
    let hole_in names =
      List.find_map
        (function
          | name, Some parts when List.mem name names -> List.nth_opt (holes parts) 0 | _ -> None)
        all
    in
    let animates_href =
      List.exists
        (function
          | "attributename", Some parts ->
              List.exists
                (function
                  | Lit s -> List.mem (lower (String.trim s)) [ "href"; "xlink:href" ]
                  | Hole _ -> false)
                parts
          | _ -> false)
        all
    in
    match hole_in [ "attributename" ] with
    | Some e ->
        raise
          (A.Problem
             ( e.loc,
               "An expression chooses what this animation sets.",
               "Write attributeName literally." ))
    | None when animates_href -> (
        match hole_in [ "values"; "to"; "from"; "by" ] with
        | Some e ->
            raise
              (A.Problem
                 ( e.loc,
                   "An expression supplies the link an animation sets, past every URL check.",
                   "Write the values literally, or animate something other than href." ))
        | None -> ())
    | None -> ()

(* <meta http-equiv="refresh" content="0;url=…"> navigates like a link, but no URL check sees it: an
   expression there could send the page anywhere. *)
let refresh_check lname attrs =
  if lname = "meta" then
    let all = all_attrs attrs in
    if List.mem_assoc "http-equiv" all then
      List.iter
        (function
          | "content", Some parts -> (
              match holes parts with
              | e :: _ ->
                  raise
                    (A.Problem
                       ( e.loc,
                         "An expression in the content of <meta http-equiv> can redirect the page \
                          past every URL check.",
                         "Write the value literally, or link with <a href> instead." ))
              | [] -> ())
          | _ -> ())
        all

(* HTML names are case-insensitive: stored lowercase, so every later reader compares plainly. SVG
   and MathML keep theirs (viewBox, linearGradient). *)
let rec lower_attrs attrs =
  List.map
    (function
      | Attr a -> Attr { a with name = lower a.name }
      | Attr_if a ->
          Attr_if
            {
              a with
              branches = List.map (fun (c, l) -> (c, lower_attrs l)) a.branches;
              else_ = Option.map lower_attrs a.else_;
            })
    attrs

(* A start tag is complete. *)
let open_element b t =
  let written = Buffer.contents t.tname in
  let lname = lower written in
  if foreign b && breakout lname t.attrs then
    raise
      (A.Problem
         ( t.tloc,
           Printf.sprintf
             "<%s> inside SVG or MathML ends it in browsers, which then read on as HTML." lname,
           "Close the <svg> or <math> first, or put HTML inside <foreignObject>." ));
  let html = not (foreign b || lname = "svg" || lname = "math") in
  let name = if html then lname else written in
  let attrs = if html then lower_attrs (List.rev t.attrs) else List.rev t.attrs in
  refresh_check lname attrs;
  animation_check lname attrs;
  if t.slash && (not (Html.void lname)) && (not (foreign b)) && lname <> "svg" && lname <> "math"
  then
    raise
      (A.Problem
         ( t.tloc,
           Printf.sprintf "<%s/> is not a closed element in HTML." name,
           Printf.sprintf "Write <%s></%s>." name name ));
  (* Raw text is HTML's: inside SVG or MathML a script or style is an ordinary element, its text
     parsed as markup (references decoded, "<" opening a tag), as browsers parse it. *)
  match Html.raw_text lname with
  | Some lang when not (foreign b) ->
      b.mode <-
        In_raw
          {
            rlang = lang;
            rattrs = attrs;
            rloc = t.tloc;
            buf = Buffer.create 256;
            rparts = [];
            lit = Lit.create ~lang ();
            closing = None;
          }
  | _ when Html.void lname || t.slash ->
      emit b
        (Element
           {
             name;
             attrs;
             children = [];
             self_closing = t.slash && not (Html.void lname);
             loc = t.tloc;
           });
      b.mode <- Data
  | _ ->
      b.open_ <- { name; fattrs = attrs; floc = t.tloc; kids = [] } :: b.open_;
      b.mode <- Data

let close_element b name loc =
  let lname = lower name in
  match b.open_ with
  | f :: rest when lower f.name = lname ->
      b.open_ <- rest;
      let parent = top b in
      parent.kids <-
        Element
          {
            name = f.name;
            attrs = f.fattrs;
            children = List.rev f.kids;
            self_closing = false;
            loc = f.floc;
          }
        :: parent.kids
  | _ when Html.void lname ->
      raise
        (A.Problem
           ( loc,
             Printf.sprintf "<%s> is a void element; it has no end tag." name,
             Printf.sprintf "Remove </%s>." name ))
  | f :: _ when List.exists (fun g -> lower g.name = lname) b.open_ ->
      raise
        (A.Problem
           ( loc,
             Printf.sprintf "</%s> closes an element while <%s> (line %d) is still open." name
               f.name f.floc.line,
             Printf.sprintf "Close <%s> first: elements nest properly." f.name ))
  | f :: _ ->
      raise
        (A.Problem
           ( loc,
             Printf.sprintf "</%s> has no matching start tag; <%s> (line %d) is open here." name
               f.name f.floc.line,
             Printf.sprintf "Remove it, or close <%s> with </%s>." f.name f.name ))
  | [] ->
      raise (A.Problem (loc, Printf.sprintf "</%s> has no matching start tag." name, "Remove it."))

let is_name_char c =
  match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '_' | ':' | '.' -> true | _ -> false

(* Buffer tests that read in place: the passes below run per character, so nothing may copy a
   buffer that grows with the input. *)
let ends_with buf suffix =
  let n = Buffer.length buf and m = String.length suffix in
  n >= m
  &&
  let rec eq k = k = m || (Buffer.nth buf (n - m + k) = suffix.[k] && eq (k + 1)) in
  eq 0

let is_named buf name =
  Buffer.length buf = String.length name
  &&
  let rec eq k =
    k = String.length name || (Char.lowercase_ascii (Buffer.nth buf k) = name.[k] && eq (k + 1))
  in
  eq 0

(* Whether the raw text ends with the start of "</name" or, in a script, of "<!--" (any case, at
   least its "<"): text printed next could complete it. *)
let ends_in_tag_start buf (lang : Lit.lang) =
  let name = Lit.tag lang in
  let n = Buffer.length buf in
  let ends_ci s k =
    n >= k
    &&
    let rec eq i =
      i = k || (Char.lowercase_ascii (Buffer.nth buf (n - k + i)) = s.[i] && eq (i + 1))
    in
    eq 0
  in
  let starts s =
    let rec any k = k >= 1 && (ends_ci s k || any (k - 1)) in
    any (String.length s)
  in
  starts ("</" ^ name) || (lang = Js && starts "<!--")

(* Whether the raw text, before its last character, ends with "</name" (any case): that last
   character then decides, as browsers decide, that an end tag began. Answers where the text ends. *)
let raw_close buf name =
  let close = "</" ^ name and n = Buffer.length buf in
  let m = String.length close in
  let e = n - 1 in
  if
    e >= m
    &&
    let rec eq k =
      k = m || (Char.lowercase_ascii (Buffer.nth buf (e - m + k)) = close.[k] && eq (k + 1))
    in
    eq 0
  then Some (e - m)
  else None

(* Feed one character of source text at its location. *)
let rec feed b c =
  match b.mode with
  | Data ->
      if c = '<' then (
        flush_text b;
        b.mode <- In_decl (Buffer.create 4);
        b.text_loc <- here b)
      else (
        if Buffer.length b.text = 0 then b.text_loc <- here b;
        Buffer.add_char b.text c)
  | In_decl buf when Buffer.length buf = 0 ->
      (* Just after '<': decide what this is. *)
      if c = '!' then Buffer.add_char buf c
      else if c = '/' then b.mode <- End_tag (Buffer.create 8, b.text_loc)
      else if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') then (
        let t = fresh_tag b.text_loc in
        Buffer.add_char t.tname c;
        b.mode <- In_tag t)
      else (
        (* "a < b": a lone '<' is text. *)
        b.mode <- Data;
        Buffer.add_char b.text '<';
        feed b c)
  | In_decl buf ->
      Buffer.add_char buf c;
      if Buffer.length buf = 3 && Buffer.contents buf = "!--" then
        b.mode <- In_comment (Buffer.create 32)
      else if c = '>' then
        let s = Buffer.contents buf in
        let body = String.sub s 1 (String.length s - 2) in
        if Lfm_base.Text.starts_with_ci ~prefix:"doctype" body then (
          emit b (Doctype body);
          b.mode <- Data)
        else
          raise
            (A.Problem
               ( b.text_loc,
                 "<!" ^ body ^ "> is not something HTML pages contain.",
                 "Remove it; comments are <!-- … -->." ))
  | In_comment buf ->
      Buffer.add_char buf c;
      (* Where browsers end a comment: "-->" and "--!>", and the abrupt "<!-->" and "<!--->". *)
      if c = '>' then
        let n = Buffer.length buf in
        let ending =
          if n = 1 || (n = 2 && Buffer.nth buf 0 = '-') then Some n
          else if ends_with buf "-->" then Some 3
          else if ends_with buf "--!>" then Some 4
          else None
        in
        Option.iter
          (fun k ->
            emit b (Comment (Buffer.sub buf 0 (n - k)));
            b.mode <- Data)
          ending
  | End_tag (buf, l) ->
      if c = '>' then (
        close_element b (String.trim (Buffer.contents buf)) l;
        b.mode <- Data)
      else Buffer.add_char buf c
  | In_raw r -> (
      let finish at =
        let lit = Buffer.sub r.buf 0 at in
        if lit <> "" then r.rparts <- Lit lit :: r.rparts;
        emit b
          (Raw_element { lang = r.rlang; attrs = r.rattrs; body = List.rev r.rparts; loc = r.rloc });
        b.mode <- Data
      in
      match r.closing with
      (* The rest of the end tag, up to its '>', is not text. *)
      | Some at -> if c = '>' then finish at
      | None -> (
          Buffer.add_char r.buf c;
          Lit.step r.lit c;
          (* "<!--" in a script puts the HTML parser in a state where the end tag lfm sees may not
             end the element for the browser. *)
          if r.rlang = Js && c = '-' && ends_with r.buf "<!--" then
            raise
              (A.Problem
                 ( here b,
                   "\"<!--\" inside a script changes where the browser ends it.",
                   "Write \"<\\!--\" in the string, or split it: \"<!\" + \"--\"." ));
          (* A browser ends raw text at "</script" (or style) followed by whitespace, "/" or ">". *)
          if Lfm_base.Text.is_space c || c = '/' || c = '>' then
            match raw_close r.buf (Lit.tag r.rlang) with
            | Some at -> if c = '>' then finish at else r.closing <- Some at
            | None -> ()))
  | In_tag t -> (
      match t.phase with
      | Tag_name ->
          if is_name_char c then Buffer.add_char t.tname c
          else if Lfm_base.Text.is_space c then t.phase <- Before_attr
          else if c = '>' then open_element b t
          else if c = '/' then (
            t.slash <- true;
            t.phase <- Before_attr)
          else
            raise
              (A.Problem
                 ( here b,
                   Printf.sprintf "%C cannot be part of a tag name." c,
                   "Tag names are letters, digits and dashes." ))
      | Before_attr ->
          if Lfm_base.Text.is_space c then ()
          else if c = '>' then open_element b t
          else if c = '/' then t.slash <- true
          else if is_name_char c || c = '@' then (
            t.slash <- false;
            Buffer.add_char t.aname c;
            t.aloc <- here b;
            t.phase <- Attr_name)
          else
            raise
              (A.Problem
                 (here b, Printf.sprintf "%C cannot start an attribute." c, "Write name=\"value\"."))
      | Attr_name ->
          if is_name_char c || c = '@' then Buffer.add_char t.aname c
          else if c = '=' then t.phase <- Before_value
          else if Lfm_base.Text.is_space c then t.phase <- After_attr_name
          else if c = '>' then (
            finish_attr t ~valued:false;
            open_element b t)
          else if c = '/' then (
            finish_attr t ~valued:false;
            t.slash <- true;
            t.phase <- Before_attr)
          else
            raise
              (A.Problem
                 ( here b,
                   Printf.sprintf "%C cannot be part of an attribute name." c,
                   "Write name=\"value\"." ))
      | After_attr_name ->
          if Lfm_base.Text.is_space c then ()
          else if c = '=' then t.phase <- Before_value
          else (
            finish_attr t ~valued:false;
            t.phase <- Before_attr;
            feed b c)
      | Before_value ->
          if Lfm_base.Text.is_space c then ()
          else if c = '"' || c = '\'' then t.phase <- Value c
          else if c = '>' then
            raise
              (A.Problem (here b, "An attribute value is missing after =.", "Write name=\"value\"."))
          else (
            t.phase <- Unquoted;
            Buffer.add_char t.abuf c)
      | Value q ->
          if c = q then (
            finish_attr t ~valued:true;
            t.phase <- Before_attr)
          else (
            Buffer.add_char t.abuf c;
            if is_named t.aname "style" then (
              if c = '&' then t.css_ref <- true;
              Lit.step t.css c))
      | Unquoted ->
          if Lfm_base.Text.is_space c then (
            finish_attr t ~valued:true;
            t.phase <- Before_attr)
          else if c = '>' then (
            finish_attr t ~valued:true;
            open_element b t)
          else Buffer.add_char t.abuf c)

(* The position advances per character as two integers; a location record is built only where one
   is kept (a tag's start, an error). *)
let feed_text b (s, (l : A.loc)) =
  b.line <- l.line;
  b.col <- l.column;
  String.iter
    (fun c ->
      feed b c;
      if c = '\n' then (
        b.line <- b.line + 1;
        b.col <- 1)
      else if Lfm_base.Utf8.begins c then b.col <- b.col + 1)
    s

let rec expr_is_markup (e : A.expr) =
  match e.e with
  | A.Call _ | A.Caller -> true
  | A.Cond { then_; else_; _ } -> expr_is_markup then_ || expr_is_markup else_
  | _ -> false

(* Attributes that a page's libraries evaluate as code (Alpine, Vue, htmx, AngularJS, Knockout,
   hyperscript): a value there is a script, which no escaping makes safe. *)
let evaluated_by_scripts an =
  List.exists
    (fun prefix -> String.starts_with ~prefix an)
    [ "@"; ":"; "x-"; "v-"; "hx-"; "data-hx-"; "ng-"; "data-ng-" ]
  || List.mem an [ "_"; "data-bind"; "data-script" ]

let hole b (e : A.expr) =
  match b.mode with
  | Data ->
      if foreign_code b then foreign_code_err e.loc;
      flush_text b;
      emit b (Print e)
  | In_tag t -> (
      match t.phase with
      | Value _ ->
          let an = lower (Buffer.contents t.aname) in
          if (String.length an > 2 && String.starts_with ~prefix:"on" an) || evaluated_by_scripts an
          then
            raise
              (A.Problem
                 ( e.loc,
                   Printf.sprintf
                     "An expression in %s, which scripts evaluate as code, cannot be escaped \
                      safely."
                     an,
                   "Move the handler into the page's JS and read the value there." ));
          if an = "srcdoc" then
            raise
              (A.Problem
                 ( e.loc,
                   "An expression in srcdoc becomes HTML inside the frame, where escaping does not \
                    protect it.",
                   "Make the frame's content a page of its own and point src at it." ));
          if expr_is_markup e then
            raise
              (A.Problem
                 ( e.loc,
                   "A component's HTML cannot go into an attribute.",
                   "Pass the value itself, not a component call." ));
          (if an = "style" then
             if t.css_ref then
               raise
                 (A.Problem
                    ( e.loc,
                      "An expression in style=\"…\" after a character reference, which the browser \
                       decodes before CSS reads it (&#59; is a \";\").",
                      "Write the characters themselves in style=\"…\", not references." ))
             else
               match Lit.where t.css with
               | In_code -> ()
               | In_rule ->
                   raise
                     (A.Problem
                        ( e.loc,
                          "An expression in style=\"…\" outside a declaration's value, where it \
                           could add declarations.",
                          "Print it after a property: style=\"--x: {{ … }}\"." ))
               | _ ->
                   raise
                     (A.Problem
                        ( e.loc,
                          "An expression inside a CSS string in style=\"…\".",
                          "Set a custom property instead: style=\"--image: {{ … }}\" and read \
                           var(--image) in CSS." )));
          flush_lit t;
          if an = "style" then Lit.value t.css;
          t.parts <- Hole e :: t.parts
      | Unquoted | Before_value ->
          raise
            (A.Problem
               ( e.loc,
                 "An expression in an unquoted attribute value.",
                 "Quote the value: name=\"{{ … }}\"." ))
      | Tag_name | Attr_name ->
          raise
            (A.Problem
               ( e.loc,
                 "An expression in a tag or attribute name.",
                 "Names are fixed; choose between whole attributes with {% if %}." ))
      | Before_attr | After_attr_name ->
          raise
            (A.Problem
               ( e.loc,
                 "An expression where an attribute belongs.",
                 "Write the attribute with its name: name=\"{{ … }}\", or choose whole attributes \
                  with {% if %}." )))
  | In_comment _ ->
      raise
        (A.Problem
           ( e.loc,
             "An expression inside an HTML comment.",
             "Remove it; comments are not rendered for readers." ))
  | In_decl _ | End_tag _ ->
      raise (A.Problem (e.loc, "An expression inside a tag's name.", "Names are fixed."))
  | In_raw r ->
      (* Inside the end tag, or right after a start of one ("<", "</sty", "<!-" in a script): the
         value would be read as part of the tag, and could end the element where lfm does not. *)
      if r.closing <> None || ends_in_tag_start r.buf r.rlang then
        raise
          (A.Problem
             ( e.loc,
               "An expression where the " ^ Lit.tag r.rlang ^ " element's end tag could begin.",
               "Move the expression away from the \"<\" before it, or write that text another way."
             ));
      refuse_in_literal ~lang:r.rlang e (Lit.where r.lit);
      if expr_is_markup e then
        raise
          (A.Problem
             ( e.loc,
               "A component's HTML cannot go into a " ^ Lit.tag r.rlang ^ " element.",
               "Call components in HTML." ));
      let s = Buffer.contents r.buf in
      if s <> "" then r.rparts <- Lit s :: r.rparts;
      Buffer.clear r.buf;
      Lit.value r.lit;
      r.rparts <- Hole e :: r.rparts

let block_err (l : A.loc) =
  raise
    (A.Problem
       ( l,
         "A block must hold whole elements or whole attributes; this one is inside a tag, a value \
          or raw text.",
         "Use an inline value instead: {{ 'a' if cond else 'b' }}." ))

let rec run b (nodes : A.node list) =
  List.iter
    (fun (n : A.node) ->
      match n with
      | A.Text (s, l) -> feed_text b (s, l)
      | A.Print e -> hole b e
      | A.Set { name; value; loc } -> (
          match b.mode with
          | Data ->
              flush_text b;
              emit b (Set { name; value; loc })
          | _ -> block_err loc)
      | A.If { branches; else_; loc } -> (
          match b.mode with
          | Data ->
              flush_text b;
              emit b
                (If
                   {
                     branches = List.map (fun (c, body) -> (c, sub_nodes b loc body)) branches;
                     else_ = Option.map (sub_nodes b loc) else_;
                     loc;
                   })
          | In_tag t when t.phase = Before_attr || t.phase = After_attr_name || t.phase = Attr_name
            ->
              finish_attr t ~valued:false;
              t.phase <- Before_attr;
              let a =
                Attr_if
                  {
                    branches = List.map (fun (c, body) -> (c, sub_attrs loc body)) branches;
                    else_ = Option.map (sub_attrs loc) else_;
                    loc;
                  }
              in
              (* Branches exclude each other: one name in several of them is set once. *)
              List.iter (claim t loc) (List.sort_uniq compare (attr_names a));
              t.attrs <- a :: t.attrs
          | _ -> block_err loc)
      | A.For { targets; iter; body; empty; loc } -> (
          match b.mode with
          | Data ->
              flush_text b;
              let body = sub_nodes b loc body in
              emit b
                (For
                   {
                     targets;
                     iter;
                     body;
                     empty = Option.map (sub_nodes b loc) empty;
                     (* Conservative: a nested loop's own loop counts too. *)
                     uses_loop = exists_expr (fun e -> e.e = A.Var "loop") body;
                     loc;
                   })
          | In_tag _ ->
              raise
                (A.Problem
                   ( loc,
                     "A loop inside a tag.",
                     "Loop over elements, not attributes; build one value with join instead." ))
          | _ -> block_err loc)
      | A.Call_block { name; kwargs; body; loc } -> (
          match b.mode with
          | Data ->
              if foreign_code b then foreign_code_err loc;
              flush_text b;
              emit b (Call_block { name; kwargs; body = sub_nodes b loc body; loc })
          | _ -> block_err loc))
    nodes

(* A block's body in HTML text: whole elements only. *)
and sub_nodes outer (loc : A.loc) body =
  let s =
    {
      mode = Data;
      root = { name = ""; fattrs = []; floc = loc; kids = [] };
      open_ = [];
      text = Buffer.create 64;
      text_loc = loc;
      line = loc.line;
      col = loc.column;
      in_foreign = foreign outer;
      in_foreign_code = foreign_code outer;
    }
  in
  run s body;
  flush_text s;
  (match (s.mode, s.open_) with
  | Data, [] -> ()
  | Data, f :: _ ->
      raise
        (A.Problem
           ( f.floc,
             Printf.sprintf "<%s> opens inside a block (line %d) but closes outside it." f.name
               loc.line,
             "Open and close the element within the same block, or move the block inside the \
              element." ))
  | _ ->
      raise
        (A.Problem
           ( loc,
             "A tag starts inside this block and ends outside it.",
             "Keep each tag whole inside the block." )));
  List.rev s.root.kids

(* A block's body inside a start tag: whole attributes only. *)
and sub_attrs (loc : A.loc) body =
  let t = fresh_tag loc in
  t.phase <- Before_attr;
  let s =
    {
      mode = In_tag t;
      root = { name = ""; fattrs = []; floc = loc; kids = [] };
      open_ = [];
      text = Buffer.create 4;
      text_loc = loc;
      line = loc.line;
      col = loc.column;
      in_foreign = false;
      in_foreign_code = false;
    }
  in
  run s body;
  (match s.mode with
  | In_tag t'
    when t' == t && (t.phase = Before_attr || t.phase = Attr_name || t.phase = After_attr_name) ->
      finish_attr t ~valued:false
  | _ ->
      raise
        (A.Problem
           ( loc,
             "This block's attributes are not whole.",
             "Each branch holds complete attributes: name=\"value\"." )));
  List.rev t.attrs

let build (t : A.template) =
  let root = { name = ""; fattrs = []; floc = { line = 1; column = 1 }; kids = [] } in
  let b =
    {
      mode = Data;
      root;
      open_ = [];
      text = Buffer.create 256;
      text_loc = { line = 1; column = 1 };
      line = 1;
      col = 1;
      in_foreign = false;
      in_foreign_code = false;
    }
  in
  match
    run b t.nodes;
    flush_text b;
    (match b.mode with
    | Data -> ()
    | In_raw r ->
        raise
          (A.Problem
             ( r.rloc,
               Printf.sprintf "<%s> is never closed." (Lit.tag r.rlang),
               Printf.sprintf "Add </%s>." (Lit.tag r.rlang) ))
    | In_comment _ ->
        raise (A.Problem (b.text_loc, "A comment is never closed.", "Close it with -->."))
    | In_tag tg -> raise (A.Problem (tg.tloc, "A tag is never closed.", "Close it with >."))
    | End_tag (_, l) -> raise (A.Problem (l, "An end tag is never closed.", "Close it with >."))
    | In_decl _ -> raise (A.Problem (b.text_loc, "A tag is never closed.", "Close it with >.")));
    match b.open_ with
    | [] -> List.rev root.kids
    | f :: _ ->
        raise
          (A.Problem
             ( f.floc,
               Printf.sprintf "<%s> is never closed." f.name,
               Printf.sprintf "Add </%s>: every element is closed explicitly." f.name ))
  with
  | nodes -> Ok nodes
  | exception A.Problem (l, what, fix) ->
      Error (Lfm_base.Rule.at Tmpl_rules.structure t.file ~line:l.line ~column:l.column what ~fix)

(* ── JS and CSS files as templates (5.5) ── *)

let build_raw ~lang (t : A.template) =
  let parts = ref [] and st = Lit.create ~lang () in
  let js = lang = Lit.Js in
  let language = if js then "JS" else "CSS" in
  match
    List.iter
      (function
        | A.Text (s, _) ->
            Lit.feed st s;
            parts := Lit s :: !parts
        | A.Print e ->
            refuse_in_literal ~lang e (Lit.where st);
            if expr_is_markup e then
              raise
                (A.Problem
                   ( e.loc,
                     "A component's HTML cannot go into a " ^ language ^ " file.",
                     "Call components in HTML." ));
            Lit.value st;
            parts := Hole e :: !parts
        | A.If { loc; _ } | A.For { loc; _ } | A.Set { loc; _ } | A.Call_block { loc; _ } ->
            raise
              (A.Problem
                 ( loc,
                   "Blocks are for HTML; a " ^ language ^ " file only prints values.",
                   if js then
                     "Print the value and branch in JS: const on = {{ page.flag }}; if (on) …"
                   else "Print values into custom properties and choose in CSS." )))
      t.nodes
  with
  | () -> Ok (List.rev !parts)
  | exception A.Problem (l, what, fix) ->
      Error (Lfm_base.Rule.at Tmpl_rules.structure t.file ~line:l.line ~column:l.column what ~fix)

(* ── Tests ── *)

let%fixture st s = match Parser.parse ~file:"t.html" s with Ok t -> build t | Error d -> Error d
let%fixture ok s = Result.is_ok (st s)
let%fixture err_fix s = match st s with Error d -> d.fix | Ok _ -> "(no error)"

let%fixture err_line s =
  match st s with Error { location = Some { at = Some p; _ }; _ } -> p.line | _ -> -1

let%test "a well-formed page with expressions in every allowed place" =
  ok
    {|<!doctype html><html lang="en"><head><title>{{ page.title }}</title><style>.a{color:{{ site.c }}}</style></head>
<body><a href="{{ page.url }}" class="x" {% if page.n %}target="_blank"{% else %}rel="me"{% endif %} hidden>{{ page.t }}</a>
<img src="./a.webp" alt="{{ page.alt }}"><br><svg viewBox="0 0 1 1"><path d="M0"/></svg>
<script>const brand = {{ site.brand }}; if (a < b) {}</script><!-- note -->
{% for x in page.xs %}<li>{{ x }}</li>{% endfor %}</body></html>|}

let%test "a block may not cut an element" =
  err_fix "{% if x %}<div>{% endif %}</div>"
  = "Open and close the element within the same block, or move the block inside the element."

let%test "misnesting points at the open element" =
  err_fix "<p><b>x</p></b>" = "Close <b> first: elements nest properly."
  && err_line "<p>\n<b>x</p></b>" = 2

let%test "unclosed and stray tags" =
  err_fix "<div><p>x</p>" = "Add </div>: every element is closed explicitly."
  && err_fix "x</span>" = "Remove it."
  && err_fix "<br></br>" = "Remove </br>."
  && err_fix "<div/>" = "Write <div></div>."

let%test "expressions where escaping cannot make them safe" =
  err_fix {|<a onclick="go({{ x }})">|}
  = "Move the handler into the page's JS and read the value there."
  && err_fix "<a href={{ x }}>" = "Quote the value: name=\"{{ … }}\"."
  && err_fix "<{{ t }}>" = "Names are fixed."
  && err_fix "<a {{ x }}>"
     = "Write the attribute with its name: name=\"{{ … }}\", or choose whole attributes with {% if \
        %}."
  && err_fix "<!-- {{ x }} -->" = "Remove it; comments are not rendered for readers."
  && err_fix "<script>const a = '{{ x }}';</script>"
     = "Drop the quotes: the value is printed as a JS literal already."
  && err_fix "<script>// {{ x }}\n</script>" = "Move it out of the comment."
  && err_fix "<style>a{content:\"{{ x }}\"}</style>"
     = "Use a custom property: --x: {{ … }}; and var(--x)."
  && err_fix {|<div style="background:url('{{ x }}')"></div>|}
     = "Set a custom property instead: style=\"--image: {{ … }}\" and read var(--image) in CSS."
  && err_fix {|<a title="{{ card(x=1) }}"></a>|} = "Pass the value itself, not a component call."

let%test "blocks inside values or raw text are refused" =
  err_fix {|<a class="a {% if x %}b{% endif %}"></a>|}
  = "Use an inline value instead: {{ 'a' if cond else 'b' }}."
  && err_fix "<script>{% if x %}a(){% endif %}</script>"
     = "Use an inline value instead: {{ 'a' if cond else 'b' }}."

let%test "duplicate attributes, unclosed script" =
  err_fix {|<a href="a" href="b"></a>|}
  = "Keep one of them; branches of one {% if %} may each set it."
  && err_fix "<script>x" = "Add </script>."

let%test "a lone < in text is text" = ok "<p>a < b and 3 <= 4</p>"

let%prop "never raises on any input [budget 200ms: 100 random inputs]" =
 fun (s : string) ->
  ignore (st s);
  true

let%fixture raw_st ~lang s =
  match Parser.parse ~file:(if lang = Lit.Js then "page.js" else "page.css") s with
  | Ok t -> build_raw ~lang t
  | Error d -> Error d

let%fixture raw_fix ~lang s = match raw_st ~lang s with Error d -> d.fix | Ok _ -> "(ok)"

let%test "JS and CSS files: values in code, never in strings, comments or blocks" =
  Result.is_ok
    (raw_st ~lang:Js "const brand = {{ site.brand }}, n = {{ page.n }};\nconst s = 'a{b}';")
  && Result.is_ok (raw_st ~lang:Css ".a { color: {{ page.c }}; } .b::after { content: 'x' }")
  && raw_fix ~lang:Js "const s = \"{{ page.x }}\";"
     = "Drop the quotes: the value is printed as a JS literal already."
  && raw_fix ~lang:Js "/* {{ page.x }} */" = "Move it out of the comment."
  && raw_fix ~lang:Css "a { content: '{{ page.x }}' }"
     = "Use a custom property: --x: {{ … }}; and var(--x)."
  && raw_fix ~lang:Js "{% if page.x %}a(){% endif %}"
     = "Print the value and branch in JS: const on = {{ page.flag }}; if (on) …"

let%test "literal tracking: an escaped quote ends the string, /*/ does not close a comment" =
  let raw lang src =
    match Parser.parse ~file:"f" src with
    | Ok t -> Result.is_ok (build_raw ~lang t)
    | Error _ -> false
  in
  raw Js "const s = 'a\\\\'; const x = {{ page.x }};"
  && (not (raw Css "/*/ {{ page.x }} */"))
  && raw Css "/* a */ .x { color: {{ page.c }} }"

let%test "an attribute set in an if branch and again after it is set twice" =
  match Parser.parse ~file:"t.html" "<p {% if page.a %}class=\"a\"{% endif %} class=\"b\"></p>" with
  | Ok t -> Result.is_error (build t)
  | Error _ -> false

let%test "no expression in srcdoc or a meta refresh" =
  let refused s = not (ok s) in
  refused {|<iframe srcdoc="{{ page.x }}"></iframe>|}
  && refused {|<meta http-equiv="refresh" content="0;url={{ page.x }}">|}
  && refused {|<meta content="{{ page.x }}" http-equiv="refresh">|}
  && not (refused {|<meta name="description" content="{{ page.x }}">|})

let%test "an attribute an if may set is set twice with the same one before or after it" =
  (not (ok {|<p class="b" {% if page.a %}class="a"{% endif %}></p>|}))
  && (not (ok {|<p {% if page.a %}class="a"{% endif %} {% if page.b %}class="b"{% endif %}></p>|}))
  && ok {|<p {% if page.a %}class="a"{% else %}class="b"{% endif %}></p>|}

let%test "HTML names are stored lowercase; SVG keeps its case" =
  match st {|<TITLE Lang="en">x</TITLE><svg viewBox="0 0 1 1"><linearGradient/></svg>|} with
  | Ok
      [
        Element { name = "title"; attrs = [ Attr { name = "lang"; _ } ]; _ };
        Element
          {
            name = "svg";
            attrs = [ Attr { name = "viewBox"; _ } ];
            children = [ Element { name = "linearGradient"; _ } ];
            _;
          };
      ] ->
      true
  | _ -> false

let%test "a script value may not land in a regex, or in a string a regex's quote hid" =
  (not (ok "<script>const r = /x{{ page.v }}/;</script>"))
  && (not (ok "<script>const r = /'/; s = '{{ page.v }}';</script>"))
  && (not (ok "<script>t = `a ${ b } {{ page.v }}`;</script>"))
  && ok "<script>t = `a ${ {{ page.v }} } b`; x = a / {{ page.n }};</script>"

let%test "no expression in framework attributes or in an animation of href" =
  (not (ok {|<button @click="{{ page.x }}"></button>|}))
  && (not (ok {|<div x-init="{{ page.x }}"></div>|}))
  && (not (ok {|<a :href="{{ page.x }}"></a>|}))
  && (not (ok {|<svg><a><animate attributeName="href" values="{{ page.x }}"/></a></svg>|}))
  && (not (ok {|<svg><animate attributeName="{{ page.a }}" to="x"/></svg>|}))
  && ok {|<svg><animate attributeName="opacity" to="{{ page.o }}"/></svg>|}

let%test "blocks inside <svg> keep its rules: self-closing and case-sensitive names" =
  match
    st
      {|<svg viewBox="0 0 1 1">{% for p in page.ps %}<path d="{{ p }}"/><linearGradient/>{% endfor %}</svg>|}
  with
  | Ok
      [
        Element
          {
            children =
              [
                For
                  {
                    body =
                      [
                        Element { name = "path"; self_closing = true; _ };
                        Element { name = "linearGradient"; _ };
                      ];
                    _;
                  };
              ];
            _;
          };
      ] ->
      true
  | _ -> false

let%prop "never raises on template-like input [budget 300ms: 500 generated templates]" =
  Fennec_hunt_prop.forall ~count:500 Lfm_testkit.template_gen (fun s ->
      ignore (st s);
      ignore (raw_st ~lang:Js s);
      ignore (raw_st ~lang:Css s);
      true)

let%test "no expression in attributes any common library evaluates" =
  List.for_all
    (fun a -> not (ok (Printf.sprintf {|<div %s="{{ page.x }}"></div>|} a)))
    [
      "hx-vars";
      "hx-vals";
      "data-hx-on--click";
      "ng-click";
      "data-ng-init";
      "data-bind";
      "_";
      "data-script";
    ]
  && ok {|<div data-name="{{ page.x }}"></div>|}

let%test "raw text ends where a browser ends it; <!-- in a script is refused" =
  (match st "<script>go()</script/><p>x</p>" with
    | Ok [ Raw_element { lang = Js; body = [ Lit "go()" ]; _ }; Element { name = "p"; _ } ] -> true
    | _ -> false)
  && (match st "<style>a{}</STYLE x>" with
    | Ok [ Raw_element { body = [ Lit "a{}" ]; _ } ] -> true
    | _ -> false)
  && not (ok "<script>s = '<!--<script>';</script>")

let%test "no expression inside a raw element's end tag or where one could begin" =
  List.for_all
    (fun t -> match st t with Error _ -> true | Ok _ -> false)
    [
      "<style>a{}</style {{ page.x }}>";
      "<script>x</script/{{ page.x }}>";
      "<style>a{}</sty{{ page.v }}></style>";
      "<style>a{}<{{ page.v }}</style>";
      "<script>a = 1;<!-{{ page.v }}</script>";
    ]
  && ok "<script>if (i < {{ page.n }}) {}</script>"
  && ok "<style>a{width:{{ page.w }}}</style>"

let%test "an HTML tag that ends SVG in browsers is refused inside it; annotation-xml needs HTML" =
  (not (ok "<svg><text>A <b>B</b></text></svg>"))
  && (not (ok "<svg><p></p></svg>"))
  && ok "<svg><foreignObject><p>x</p></foreignObject></svg>"
  && ok {|<svg><font fill="red"></font></svg>|}
  && (not (ok {|<math><annotation-xml><p>x</p></annotation-xml></math>|}))
  && ok {|<math><annotation-xml encoding="text/html"><p>x</p></annotation-xml></math>|}

let%test "inside <svg>, script and style are ordinary elements, and take no expression" =
  ok {|<svg><script href="a.js"/><style>.a{fill:red}</style><path/></svg><p>after</p>|}
  && (match st {|<svg><script href="a.js"/></svg>|} with
    | Ok
        [
          Element
            { name = "svg"; children = [ Element { name = "script"; self_closing = true; _ } ]; _ };
        ] ->
        true
    | _ -> false)
  && (not (ok {|<svg><script>s = &quot;{{ page.v }}&quot;;</script></svg>|}))
  && (not (ok {|<svg><style>.a{fill:{{ page.c }}}</style></svg>|}))
  && (not (ok {|<svg><script>{% if page.x %}{{ page.x }}{% endif %}</script></svg>|}))
  && (not (ok {|<svg><style>{% for c in page.cs %}.a{fill:{{ c }}}{% endfor %}</style></svg>|}))
  && (not (ok {|<svg><script>{% call card() %}x{% endcall %}</script></svg>|}))
  && ok {|<svg><script>{% if page.x %}go();{% endif %}</script></svg>|}
  && ok {|<svg><foreignObject><p>{{ page.v }}</p></foreignObject></svg>|}

let%test "a CSS value goes only into a declaration's value, never where it could add rules" =
  (not (ok "<style>{{ site.extra }}</style>"))
  && (not (ok "<style>a{color:red} {{ site.extra }}</style>"))
  && (not (ok {|<div style="{{ page.s }}"></div>|}))
  && (not (ok {|<div style="color: red; {{ page.s }}"></div>|}))
  && ok {|<div style="color: {{ page.c }}; --x: {{ page.x }}"></div>|}
  && (not (ok {|<div style="color:red&#59 {{ page.s }}"></div>|}))
  && ok "<style>:root{--brand: {{ site.brand }}}</style>"
  && Result.is_error (raw_st ~lang:Css "@media {{ page.m }} {}")
  && Result.is_ok (raw_st ~lang:Css "a { width: {{ page.w }}px }")

let%test "after a printed value, the tracker reads on as after any value" =
  (not (ok {|<script>const x = {{ page.a }} / 2, s = "/{{ page.b }}";</script>|}))
  && ok "<script>const avg = {{ page.total }} / {{ page.count }};</script>"
  && Result.is_ok (raw_st ~lang:Js "const avg = {{ page.total }} / {{ page.count }};")

let%test "| tojson in a script or a JS file is refused, before rendering" =
  (not (ok "<script>const c = {{ page.cfg | tojson }};</script>"))
  && Result.is_error (raw_st ~lang:Js "const c = {{ page.cfg | tojson }};")

let%test "HTML again inside foreignObject; comments end where browsers end them" =
  (not (ok "<svg><foreignObject><div/>text</foreignObject></svg>"))
  && ok "<svg><foreignObject><div>text</div></foreignObject><path/></svg>"
  &&
  match st "<!--><p>{{ page.x }}</p><!---><!-- a --!><b></b>" with
  | Ok
      [
        Comment ""; Element { name = "p"; _ }; Comment ""; Comment " a "; Element { name = "b"; _ };
      ] ->
      true
  | _ -> false
