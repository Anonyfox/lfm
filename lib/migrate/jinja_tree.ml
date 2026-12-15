(* ── The Jinja tree ── *)

type ex =
  | V of string
  | A of ex * string
  | I of ex * ex
  | Sl of ex * ex option * ex option
  | S of string
  | N of string
  | B of bool
  | Null
  | M of (string * ex) list
  | Bin of string * ex * ex
  | Not of ex
  | Cond of ex * ex * ex
  | Flt of ex * string * ex list
  | Call of string * (string * ex) list
  | Fn of string * ex list * (string * ex) list
  | Defined of ex  (** [e is defined] *)

type nd =
  | T of string
  | P of ex
  | If of (ex * nd list) list * nd list option
  | For of string list * ex * nd list * nd list option
  | Set of string * ex
  | Com of string

let is_ident s =
  s <> ""
  && (match s.[0] with 'a' .. 'z' | 'A' .. 'Z' | '_' -> true | _ -> false)
  && String.for_all (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false) s

let quote s =
  let b = Buffer.create (String.length s + 2) in
  Buffer.add_char b '"';
  String.iter
    (function
      | '"' -> Buffer.add_string b "\\\""
      | '\\' -> Buffer.add_string b "\\\\"
      | '\n' -> Buffer.add_string b "\\n"
      | '\t' -> Buffer.add_string b "\\t"
      | c -> Buffer.add_char b c)
    s;
  Buffer.add_char b '"';
  Buffer.contents b

let rec ex_str e =
  let atom e =
    match e with
    | V _ | A _ | I _ | Sl _ | S _ | N _ | B _ | Null | M _ | Call _ | Fn _ | Flt _ -> ex_str e
    | _ -> "(" ^ ex_str e ^ ")"
  in
  (* What a field, index or slice applies to: a filter binds looser than either. *)
  let base e = match e with Flt _ -> "(" ^ ex_str e ^ ")" | e -> atom e in
  match e with
  | V v -> v
  | A (e, f) -> if is_ident f then base e ^ "." ^ f else base e ^ "[" ^ quote f ^ "]"
  | I (e, k) -> base e ^ "[" ^ ex_str k ^ "]"
  | Sl (e, a, b) ->
      base e ^ "["
      ^ Option.fold ~none:"" ~some:ex_str a
      ^ ":"
      ^ Option.fold ~none:"" ~some:ex_str b
      ^ "]"
  | S s -> quote s
  | N n -> n
  | B b -> if b then "true" else "false"
  | Null -> "none"
  | M kvs -> "{" ^ String.concat ", " (List.map (fun (k, v) -> quote k ^ ": " ^ ex_str v) kvs) ^ "}"
  | Bin (op, a, b) -> atom a ^ " " ^ op ^ " " ^ atom b
  | Not e -> "not " ^ atom e
  | Cond (c, a, b) -> atom a ^ " if " ^ atom c ^ " else " ^ atom b
  | Defined e -> atom e ^ " is defined"
  | Flt (e, f, []) -> atom e ^ " | " ^ f
  | Flt (e, f, args) -> atom e ^ " | " ^ f ^ "(" ^ String.concat ", " (List.map ex_str args) ^ ")"
  | Call (n, kw) ->
      n ^ "(" ^ String.concat ", " (List.map (fun (k, v) -> k ^ "=" ^ ex_str v) kw) ^ ")"
  | Fn (n, args, kw) ->
      n ^ "("
      ^ String.concat ", " (List.map ex_str args @ List.map (fun (k, v) -> k ^ "=" ^ ex_str v) kw)
      ^ ")"

(* Text Jinja would read as a tag stays text: a raw block holds it. *)
let text s =
  if Lfm_base.Text.contains s "{%" || Lfm_base.Text.contains s "{#" || Lfm_base.Text.contains s "{{"
  then "{% raw %}" ^ s ^ "{% endraw %}"
  else s

let print_nodes nodes =
  let b = Buffer.create 4096 in
  (* A "{" right before a tag would join it ("{{{"): it is printed as a string. *)
  let pending_brace = ref false in
  let flush_text s =
    let s, brace =
      if String.ends_with ~suffix:"{" s then (String.sub s 0 (String.length s - 1), true)
      else (s, false)
    in
    Buffer.add_string b (text s);
    pending_brace := brace
  in
  let tag s =
    if !pending_brace then begin
      Buffer.add_string b "{{ \"{\" }}";
      pending_brace := false
    end;
    Buffer.add_string b s
  in
  let rec go = function
    | T s ->
        if !pending_brace then begin
          Buffer.add_char b '{';
          pending_brace := false
        end;
        flush_text s
    | P e -> tag ("{{ " ^ ex_str e ^ " }}")
    | Com c -> tag ("{# " ^ Lfm_base.Text.replace_all c ~sub:"#}" ~by:"# }" ^ " #}")
    | Set (n, e) -> tag ("{% set " ^ n ^ " = " ^ ex_str e ^ " %}")
    | If (branches, else_) ->
        List.iteri
          (fun k (c, body) ->
            tag ((if k = 0 then "{% if " else "{% elif ") ^ ex_str c ^ " %}");
            List.iter go body)
          branches;
        Option.iter
          (fun e ->
            tag "{% else %}";
            List.iter go e)
          else_;
        tag "{% endif %}"
    | For (vars, iter, body, empty) ->
        tag ("{% for " ^ String.concat ", " vars ^ " in " ^ ex_str iter ^ " %}");
        List.iter go body;
        Option.iter
          (fun e ->
            tag "{% else %}";
            List.iter go e)
          empty;
        tag "{% endfor %}"
  in
  List.iter go nodes;
  if !pending_brace then Buffer.add_char b '{';
  Buffer.contents b
