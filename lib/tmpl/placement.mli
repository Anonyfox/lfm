(** Where a printed value may land (5.5): every reason an expression is refused, each with one
    wording and fix. {!Structure} decides which reason applies while it reads a template. *)

type reason =
  | Js_string  (** inside a JS string or template literal *)
  | Js_regex  (** inside a JS regular expression *)
  | Unsure_line  (** on a JS line whose "/" may be a regex or a division *)
  | Comment_in of Lit.lang  (** inside a JS or CSS comment *)
  | Css_string  (** inside a CSS string *)
  | Css_outside_value  (** in CSS outside a declaration's value *)
  | Tojson_in_script  (** [| tojson] where values are JSON literals already. *)
  | Code_attribute of string  (** An attribute scripts evaluate: [on*], [x-], [v-], [hx-], … *)
  | Srcdoc
  | Markup_in_attribute
  | Markup_in_raw of Lit.lang  (** A component's HTML in a script or style. *)
  | Style_reference  (** [style="…"] after a character reference. *)
  | Style_outside_value  (** [style="…"] outside a declaration's value. *)
  | Style_string  (** [style="…"] inside a CSS string. *)
  | Unquoted_value
  | In_name  (** A tag or attribute name. *)
  | Where_attribute  (** Where an attribute belongs. *)
  | Html_comment
  | Tag_name  (** Inside ["<…"] before it is a tag. *)
  | End_tag_start of Lit.lang  (** Where a raw element's end tag could begin. *)
  | Foreign_code  (** Inside an SVG or MathML script or style. *)
  | Animation_target  (** The attribute an SVG animation sets. *)
  | Animation_link  (** The link an SVG animation of [href] sets. *)
  | Refresh  (** The content of [<meta http-equiv>]. *)

val describe : reason -> string * string
(** What is wrong, and the fix. *)

val refuse : Ast.loc -> reason -> 'a
(** Raises {!Ast.Problem} with the reason's wording. *)

val literal : lang:Lit.lang -> Ast.expr -> Lit.where -> unit
(** A value in JS or CSS goes into code only; [| tojson] never into a script. *)

val url_attr : string -> bool
(** Attributes whose value is a URL: [href], [src], [action], [srcset], … *)

val code_attribute : string -> bool
(** Attributes scripts evaluate as code (lowercase name): [onclick], [x-on:click], [hx-vals], … *)

val breakout_tags : string list
(** HTML start tags that end SVG or MathML content (the HTML parser's breakout list). *)

val font_breakout_attrs : string list
(** The attributes that make [<font>] one of them. *)

val animation : string list
(** SVG elements that set another attribute: [animate], [set], … *)
