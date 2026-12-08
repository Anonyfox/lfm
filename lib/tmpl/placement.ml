(* Where a printed value may land (5.5): every place an expression is refused, as one list of
   reasons with one wording each. Structure decides which reason applies while it reads a template;
   what the author is told lives only here. *)

type reason =
  | Js_string  (** inside a JS string or template literal *)
  | Js_regex  (** inside a JS regular expression *)
  | Unsure_line  (** on a JS line whose "/" may be a regex or a division *)
  | Comment_in of Lit.lang  (** inside a JS or CSS comment *)
  | Css_string  (** inside a CSS string *)
  | Css_outside_value  (** in CSS outside a declaration's value *)
  | Tojson_in_script  (** | tojson where values are JSON literals already *)
  | Code_attribute of string  (** an attribute that scripts evaluate: on*, x-, v-, hx-, … *)
  | Srcdoc
  | Markup_in_attribute
  | Markup_in_raw of Lit.lang  (** a component's HTML in a script or style *)
  | Style_reference  (** style="…" after a character reference *)
  | Style_outside_value  (** style="…" outside a declaration's value *)
  | Style_string  (** style="…" inside a CSS string *)
  | Unquoted_value
  | In_name  (** a tag or attribute name *)
  | Where_attribute  (** where an attribute belongs *)
  | Html_comment
  | Tag_name  (** inside "<…" before it is a tag *)
  | End_tag_start of Lit.lang  (** where a raw element's end tag could begin *)
  | Foreign_code  (** inside an SVG or MathML script or style *)
  | Animation_target  (** the attribute an SVG animation sets *)
  | Animation_link  (** the link an SVG animation of href sets *)
  | Refresh  (** the content of <meta http-equiv> *)

let lang_name = function Lit.Js -> "JS" | Css -> "CSS"

let describe = function
  | Unsure_line ->
      ( "An expression on a line where a \"/\" may start a regular expression or divide, so where \
         the value lands cannot be known.",
        "Put the value on a line of its own: const v = {{ … }};" )
  | Css_outside_value ->
      ( "An expression outside a CSS declaration's value, where it could add rules or imports.",
        "Print values after a property only: color: {{ … }}; or --x: {{ … }};" )
  | Comment_in lang ->
      ("An expression inside a " ^ lang_name lang ^ " comment.", "Move it out of the comment.")
  | Js_string ->
      ( "An expression inside a JS string literal.",
        "Drop the quotes: the value is printed as a JS literal already." )
  | Js_regex ->
      ( "An expression inside a JS regular expression.",
        "Build the pattern in JS from the value: new RegExp(value)." )
  | Css_string ->
      ("An expression inside a CSS string.", "Use a custom property: --x: {{ … }}; and var(--x).")
  | Tojson_in_script -> ("Values in a script are JSON literals already.", "Drop | tojson.")
  | Code_attribute an ->
      ( Printf.sprintf
          "An expression in %s, which scripts evaluate as code, cannot be escaped safely." an,
        "Move the handler into the page's JS and read the value there." )
  | Srcdoc ->
      ( "An expression in srcdoc becomes HTML inside the frame, where escaping does not protect it.",
        "Make the frame's content a page of its own and point src at it." )
  | Markup_in_attribute ->
      ( "A component's HTML cannot go into an attribute.",
        "Pass the value itself, not a component call." )
  | Markup_in_raw lang ->
      ( "A component's HTML cannot go into a " ^ Lit.tag lang ^ " element.",
        "Call components in HTML." )
  | Style_reference ->
      ( "An expression in style=\"…\" after a character reference, which the browser decodes \
         before CSS reads it (&#59; is a \";\").",
        "Write the characters themselves in style=\"…\", not references." )
  | Style_outside_value ->
      ( "An expression in style=\"…\" outside a declaration's value, where it could add \
         declarations.",
        "Print it after a property: style=\"--x: {{ … }}\"." )
  | Style_string ->
      ( "An expression inside a CSS string in style=\"…\".",
        "Set a custom property instead: style=\"--image: {{ … }}\" and read var(--image) in CSS." )
  | Unquoted_value ->
      ("An expression in an unquoted attribute value.", "Quote the value: name=\"{{ … }}\".")
  | In_name ->
      ( "An expression in a tag or attribute name.",
        "Names are fixed; choose between whole attributes with {% if %}." )
  | Where_attribute ->
      ( "An expression where an attribute belongs.",
        "Write the attribute with its name: name=\"{{ … }}\", or choose whole attributes with {% \
         if %}." )
  | Html_comment ->
      ("An expression inside an HTML comment.", "Remove it; comments are not rendered for readers.")
  | Tag_name -> ("An expression inside a tag's name.", "Names are fixed.")
  | End_tag_start lang ->
      ( "An expression where the " ^ Lit.tag lang ^ " element's end tag could begin.",
        "Move the expression away from the \"<\" before it, or write that text another way." )
  | Foreign_code ->
      ( "An expression or component inside an SVG or MathML script or style, whose text the \
         browser decodes before running it.",
        "Move the script or style out of the <svg>, into the page's own HTML." )
  | Animation_target ->
      ("An expression chooses what this animation sets.", "Write attributeName literally.")
  | Animation_link ->
      ( "An expression supplies the link an animation sets, past every URL check.",
        "Write the values literally, or animate something other than href." )
  | Refresh ->
      ( "An expression in the content of <meta http-equiv> can redirect the page past every URL \
         check.",
        "Write the value literally, or link with <a href> instead." )

let refuse loc reason =
  let what, fix = describe reason in
  raise (Ast.Problem (loc, what, fix))

(* In JS or CSS: a value goes into code only; in a script | tojson would make a string of the JSON
   the value already is. *)
let literal ~lang (e : Ast.expr) (where : Lit.where) =
  (match (lang, e.e) with
  | Lit.Js, Ast.Filter { filter = Tojson; _ } -> refuse e.loc Tojson_in_script
  | _ -> ());
  match (where : Lit.where) with
  | In_code -> ()
  | In_unsure -> refuse e.loc Unsure_line
  | In_rule -> refuse e.loc Css_outside_value
  | In_comment -> refuse e.loc (Comment_in lang)
  | In_regex -> refuse e.loc Js_regex
  | In_string | In_template -> refuse e.loc (if lang = Js then Js_string else Css_string)

(* Attributes whose value is a URL: their scheme is checked when they are printed. *)
let url_attr = function
  | "href" | "src" | "action" | "formaction" | "poster" | "srcset" | "cite" | "data" | "ping"
  | "xlink:href" ->
      true
  | _ -> false

(* Attributes that a page or its libraries evaluate as code: on* handlers, and Alpine, Vue, htmx,
   AngularJS, Knockout and hyperscript. *)
let code_attribute an =
  (String.length an > 2 && String.starts_with ~prefix:"on" an)
  || List.exists
       (fun prefix -> String.starts_with ~prefix an)
       [ "@"; ":"; "x-"; "v-"; "hx-"; "data-hx-"; "ng-"; "data-ng-" ]
  || List.mem an [ "_"; "data-bind"; "data-script" ]

(* HTML start tags that end SVG or MathML content where they appear (the HTML parser's breakout
   list); font only with color, face or size. *)
let breakout_tags =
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

let font_breakout_attrs = [ "color"; "face"; "size" ]

(* SVG elements that animate another attribute: what they set must be written out. *)
let animation = [ "animate"; "set"; "animatemotion"; "animatetransform" ]
