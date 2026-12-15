(* Go lfm templates to lfm's Jinja subset. The Go dot is resolved statically: at the top of a page it
   is the page's config, inside range and with the current element, inside a partial whatever the
   call passed. Partials become components whose inputs are the fields they read of their dot, or are
   written in place. A small Jinja tree is built and printed, then read back by lfm's own parser. *)

module G = Gotmpl
module J = Lfm_base.Json

type finding = { file : string; line : int; message : string; fix : string }

type component = {
  name : string;
  html : string;
  css : string list;
  js : string list;
  from : string;
}

type output = {
  html : string;
  css : string list;
  js : string list;
  components : component list;
  findings : finding list;
  sorted : string list list;
  lacking : string list;
}

type page = {
  file : string;
  source : string;
  partial : string -> (string * string) option;
  templates : (string * string) list;
  data : J.t;
  urls : (string * string) list;
  browser_data : string list;
  renames : (string * string) list;
  offer_details : (string * string) list;
  printable : bool;
  variants : (string * string list) list;
}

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

(* Reads of a page value that the new config holds elsewhere: a renamed data key, and Go's
   commerce.offers, which is lfm's offers. *)
let rec renamed_ex ?(details = []) r e =
  let f = renamed_ex ~details r in
  match e with
  | A (A (V "page", "commerce"), "offers") -> A (V "page", "offers")
  | A (V "page", k) when List.mem_assoc k r -> A (V "page", List.assoc k r)
  | A (e, k) -> (
      match f e with
      | A (A (V "page", "offers"), o) when List.mem (o, k) details ->
          A (A (A (V "page", "offerDetails"), o), k)
      | e -> A (e, k))
  | I (e, k) -> I (f e, f k)
  | Sl (e, a, b) -> Sl (f e, Option.map f a, Option.map f b)
  | M kvs -> M (List.map (fun (k, v) -> (k, f v)) kvs)
  | Bin (op, a, b) -> Bin (op, f a, f b)
  | Not e -> Not (f e)
  | Cond (c, a, b) -> Cond (f c, f a, f b)
  | Flt (e, n, args) -> Flt (f e, n, List.map f args)
  | Call (n, kw) -> Call (n, List.map (fun (k, v) -> (k, f v)) kw)
  | Fn (n, args, kw) -> Fn (n, List.map f args, List.map (fun (k, v) -> (k, f v)) kw)
  | Defined e -> Defined (f e)
  | V _ | S _ | N _ | B _ | Null -> e

let rec renamed ?(details = []) r nodes =
  let renamed_ex = renamed_ex ~details and renamed = renamed ~details in
  List.map
    (function
      | T s -> T s
      | P e -> P (renamed_ex r e)
      | Set (n, e) -> Set (n, renamed_ex r e)
      | Com c -> Com c
      | If (bs, el) ->
          If (List.map (fun (c, b) -> (renamed_ex r c, renamed r b)) bs, Option.map (renamed r) el)
      | For (v, it, b, el) -> For (v, renamed_ex r it, renamed r b, Option.map (renamed r) el))
    nodes

(* Values Go had at hand when it ran: a field of a literal dict is that value, or nothing (Go's
   zero for a missing key); a block on a literal condition is the branch it takes. lfm checks every
   branch, so a field read on a literal that the branch never reaches would not pass. *)
let rec folded_ex e =
  match e with
  | A (e', k) -> (
      match folded_ex e' with
      | M kvs -> ( match List.assoc_opt k kvs with Some v -> folded_ex v | None -> Null)
      | e' -> A (e', k))
  | I (e', S k) -> folded_ex (A (e', k))
  | I (e', k) -> I (folded_ex e', folded_ex k)
  | M kvs -> M (List.map (fun (k, v) -> (k, folded_ex v)) kvs)
  | Bin (op, a, b) -> Bin (op, folded_ex a, folded_ex b)
  | Not e -> Not (folded_ex e)
  | Cond (c, a, b) -> Cond (folded_ex c, folded_ex a, folded_ex b)
  | Flt (e, n, args) -> Flt (folded_ex e, n, List.map folded_ex args)
  | Call (n, kw) -> Call (n, List.map (fun (k, v) -> (k, folded_ex v)) kw)
  | Fn (n, args, kw) -> Fn (n, List.map folded_ex args, List.map (fun (k, v) -> (k, folded_ex v)) kw)
  | Sl (e, a, b) -> Sl (folded_ex e, a, b)
  | Defined e -> Defined (folded_ex e)
  | V _ | S _ | N _ | B _ | Null -> e

(* A literal's truth as Go and Jinja agree on it; [None] for anything computed. *)
let literal_truth = function
  | S s -> Some (s <> "")
  | B b -> Some b
  | Null -> Some false
  | N n -> Some (float_of_string_opt n <> Some 0.)
  | M kvs -> Some (kvs <> [])
  | _ -> None

let rec folded nodes =
  List.concat_map
    (function
      | P e -> [ P (folded_ex e) ]
      | Set (n, e) -> [ Set (n, folded_ex e) ]
      | (T _ | Com _) as n -> [ n ]
      | For (v, it, b, el) -> [ For (v, folded_ex it, folded b, Option.map folded el) ]
      | If (bs, el) -> (
          let rec pick = function
            | [] -> ( match el with Some e -> `Taken (folded e) | None -> `Taken [])
            | (c, b) :: rest -> (
                let c = folded_ex c in
                match literal_truth c with
                | Some true -> `Taken (folded b)
                | Some false -> pick rest
                | None ->
                    `Open ((c, folded b) :: List.map (fun (c, b) -> (folded_ex c, folded b)) rest))
          in
          match pick bs with `Taken body -> body | `Open bs -> [ If (bs, Option.map folded el) ]))
    nodes

(* Go's and and or return an operand; lfm's are conditions only. In a condition they stay; where a
   value is wanted, or is [a if a else b] and and is [b if a else a]: what Go returns. *)
let rec cond_ex e =
  match e with
  | Bin ((("and" | "or") as op), a, b) -> Bin (op, cond_ex a, cond_ex b)
  | Not e -> Not (cond_ex e)
  | e -> value_ex e

and value_ex e =
  let v = value_ex in
  match e with
  | Bin ("or", a, b) ->
      let a = v a in
      Cond (a, a, v b)
  | Bin ("and", a, b) ->
      let a = v a in
      Cond (a, v b, a)
  | Bin (op, a, b) -> Bin (op, v a, v b)
  | Not e -> Not (cond_ex e)
  | Cond (c, a, b) -> Cond (cond_ex c, v a, v b)
  | A (e, k) -> A (v e, k)
  | I (e, k) -> I (v e, v k)
  | Sl (e, a, b) -> Sl (v e, Option.map v a, Option.map v b)
  | M kvs -> M (List.map (fun (k, x) -> (k, v x)) kvs)
  | Flt (e, n, args) -> Flt (v e, n, List.map v args)
  | Call (n, kw) -> Call (n, List.map (fun (k, x) -> (k, v x)) kw)
  | Fn (n, args, kw) -> Fn (n, List.map v args, List.map (fun (k, x) -> (k, v x)) kw)
  | Defined e -> Defined (v e)
  | V _ | S _ | N _ | B _ | Null -> e

let rec operands nodes =
  List.map
    (function
      | P e -> P (value_ex e)
      | Set (n, e) -> Set (n, value_ex e)
      | (T _ | Com _) as n -> n
      | For (vs, it, b, el) -> For (vs, value_ex it, operands b, Option.map operands el)
      | If (bs, el) ->
          If (List.map (fun (c, b) -> (cond_ex c, operands b)) bs, Option.map operands el))
    nodes

(* An element chosen by a condition, closed by the same condition later:
   {{if c}}<span>{{else}}<a href>{{end}} … {{if c}}</span>{{else}}</a>{{end}}. lfm's blocks hold
   whole elements, so the two blocks become one, with what lies between written into each
   branch. *)
(* Text that is end tags only, such as "</span>" or "</b></a>". *)
let end_tags t =
  let t = String.trim t and n = ref 0 in
  let len = String.length t in
  let rec go i =
    if i >= len then !n > 0
    else if i + 2 < len && t.[i] = '<' && t.[i + 1] = '/' then
      match String.index_from_opt t i '>' with
      | Some k
        when k > i + 2
             && String.for_all
                  (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' -> true | _ -> false)
                  (String.sub t (i + 2) (k - i - 2)) ->
          incr n;
          go (k + 1)
      | _ -> false
    else false
  in
  go 0

let only_end_tags body = body <> [] && List.for_all (function T t -> end_tags t | _ -> false) body

let rec joined nodes =
  let rec go = function
    | [] -> []
    | If (bs, el) :: rest -> (
        let conds = List.map fst bs in
        (* Without an else, Go wrote nothing there: the close has no else either. *)
        let closes el2 =
          match (el, el2) with
          | None, None -> true
          | Some _, Some e2 -> only_end_tags e2
          | _ -> false
        in
        let rec find middle = function
          | If (bs2, el2) :: after
            when List.map fst bs2 = conds
                 && List.for_all (fun (_, b) -> only_end_tags b) bs2
                 && closes el2 ->
              Some (List.rev middle, bs2, el2, after)
          | n :: after -> find (n :: middle) after
          | [] -> None
        in
        let opens = not (List.for_all (fun (_, b) -> only_end_tags b) bs) in
        match if opens then find [] rest else None with
        | Some (middle, bs2, el2, after) ->
            let middle = joined middle in
            let else_ =
              match (el, el2) with
              | Some e, Some e2 -> Some (joined e @ middle @ e2)
              | _ -> Some middle
            in
            If (List.map2 (fun (c, b) (_, b2) -> (c, joined b @ middle @ b2)) bs bs2, else_)
            :: go after
        | None -> If (List.map (fun (c, b) -> (c, joined b)) bs, Option.map joined el) :: go rest)
    | For (v, it, b, el) :: rest -> For (v, it, joined b, Option.map joined el) :: go rest
    | n :: rest -> n :: go rest
  in
  go nodes

(* ── Where in the HTML ── *)

(* Go lets a block sit anywhere; lfm's blocks hold whole elements or whole attributes. The text
   around each node says where it is: a block inside an attribute's value becomes an inline value,
   a loop there or between attributes has no translation. *)
type place = Data | Tag | Value of char | Unquoted | Raw of string | Comment

type html = {
  mutable place : place;
  name : Buffer.t;  (** The tag being read. *)
  mutable naming : bool;
  attr : Buffer.t;  (** The attribute being read, for messages. *)
  mutable open_ : string list;  (** Elements open here, innermost first. *)
}

let raw_tags = [ "script"; "style"; "textarea"; "title" ]

let void =
  [ "area"; "base"; "br"; "col"; "embed"; "hr"; "img"; "input"; "link"; "meta"; "source";
    "track"; "wbr" ]
[@@ocamlformat "disable"]

(* Elements whose end tag HTML lets an author leave out. *)
let optional_end =
  [ "li"; "dt"; "dd"; "p"; "rt"; "rp"; "optgroup"; "option"; "colgroup"; "caption"; "thead";
    "tbody"; "tfoot"; "tr"; "td"; "th" ]
[@@ocamlformat "disable"]

(* A tag read whole: a start tag opens its element, an end tag closes it and what it holds. *)
let tag_done h ~self_closing =
  let name = String.lowercase_ascii (Buffer.contents h.name) in
  if String.starts_with ~prefix:"/" name then begin
    let n = String.sub name 1 (String.length name - 1) in
    if List.mem n h.open_ then
      let rec drop = function [] -> [] | x :: rest -> if x = n then rest else drop rest in
      h.open_ <- drop h.open_
  end
  else if name <> "" && name.[0] <> '!' && (not self_closing) && not (List.mem name void) then
    h.open_ <- name :: h.open_;
  if List.mem name raw_tags then Raw name else Data

let feed h s =
  let n = String.length s in
  let i = ref 0 in
  while !i < n do
    let c = s.[!i] in
    (match h.place with
    | Data ->
        if c = '<' && !i + 3 < n && String.sub s !i 4 = "<!--" then (
          h.place <- Comment;
          i := !i + 3)
        else if c = '<' then begin
          h.place <- Tag;
          Buffer.clear h.name;
          Buffer.clear h.attr;
          h.naming <- true
        end
    | Comment -> if c = '>' && !i >= 2 && String.sub s (!i - 2) 2 = "--" then h.place <- Data
    | Tag -> (
        match c with
        | '>' -> h.place <- tag_done h ~self_closing:(!i > 0 && s.[!i - 1] = '/')
        | '=' ->
            let j = ref (!i + 1) in
            while !j < n && (s.[!j] = ' ' || s.[!j] = '\n') do
              incr j
            done;
            if !j < n && (s.[!j] = '"' || s.[!j] = '\'') then (
              h.place <- Value s.[!j];
              i := !j)
            else h.place <- Unquoted
        | '/' when h.naming && Buffer.length h.name = 0 -> Buffer.add_char h.name '/'
        | ' ' | '\n' | '\t' | '/' ->
            h.naming <- false;
            Buffer.clear h.attr
        | c -> if h.naming then Buffer.add_char h.name c else Buffer.add_char h.attr c)
    | Value q ->
        if c = q then (
          h.place <- Tag;
          h.naming <- false)
    | Unquoted -> (
        match c with
        | ' ' | '\n' | '\t' -> h.place <- Tag
        | '>' -> h.place <- tag_done h ~self_closing:false
        | _ -> ())
    | Raw name ->
        let close = "</" ^ name in
        let k = String.length close in
        if c = '<' && !i + k <= n && String.lowercase_ascii (String.sub s !i k) = close then begin
          h.place <- Tag;
          Buffer.clear h.name;
          Buffer.add_string h.name ("/" ^ name);
          h.naming <- false;
          i := !i + k - 1
        end);
    incr i
  done

(* A block's branches as one value: their text and values joined with ~. *)
let rec as_value body =
  let part = function
    | T s -> Some (S s)
    | P e -> Some e
    | If (branches, else_) -> branches_value branches else_
    | Com _ -> Some (S "")
    | For _ | Set _ -> None
  in
  let parts = List.map part body in
  if List.mem None parts then None
  else
    match List.filter (fun e -> e <> S "") (List.filter_map Fun.id parts) with
    | [] -> Some (S "")
    | e :: rest -> Some (List.fold_left (fun a b -> Bin ("~", a, b)) e rest)

and branches_value branches else_ =
  let rest = match else_ with None -> Some (S "") | Some e -> as_value e in
  List.fold_right
    (fun (c, body) acc ->
      match (as_value body, acc) with Some v, Some a -> Some (Cond (c, v, a)) | _ -> None)
    branches rest

(* [v] replaced by [by] in an expression and in nodes. *)
let rec subst_ex v by e =
  let f = subst_ex v by in
  match e with
  | V w when w = v -> by
  | A (e, k) -> A (f e, k)
  | I (e, k) -> I (f e, f k)
  | Sl (e, a, b) -> Sl (f e, Option.map f a, Option.map f b)
  | M kvs -> M (List.map (fun (k, x) -> (k, f x)) kvs)
  | Bin (op, a, b) -> Bin (op, f a, f b)
  | Not e -> Not (f e)
  | Cond (c, a, b) -> Cond (f c, f a, f b)
  | Flt (e, n, args) -> Flt (f e, n, List.map f args)
  | Call (n, kw) -> Call (n, List.map (fun (k, x) -> (k, f x)) kw)
  | Fn (n, args, kw) -> Fn (n, List.map f args, List.map (fun (k, x) -> (k, f x)) kw)
  | Defined e -> Defined (f e)
  | V _ | S _ | N _ | B _ | Null -> e

let rec subst v by nodes =
  List.map
    (function
      | P e -> P (subst_ex v by e)
      | Set (n, e) -> Set (n, subst_ex v by e)
      | (T _ | Com _) as n -> n
      | If (bs, el) ->
          If
            (List.map (fun (c, b) -> (subst_ex v by c, subst v by b)) bs, Option.map (subst v by) el)
      | For (vs, it, b, el) -> For (vs, subst_ex v by it, subst v by b, Option.map (subst v by) el))
    nodes

(* A loop that finds an item, {{range xs}}{{if and (eq .a X) (eq .b Y)}}…{{end}}{{end}}: the items
   whose fields match, and their first, as lfm says it without a loop. *)
let found = function
  | For ([ v ], it, body, None) -> (
      match List.filter (function T t -> String.trim t <> "" | _ -> true) body with
      | [ If ([ (cond, inner) ], None) ] -> (
          let rec matches = function
            | Bin ("and", a, b) -> (
                match (matches a, matches b) with Some x, Some y -> Some (x @ y) | _ -> None)
            | Bin ("==", a, b) -> (
                let free e = subst_ex v (V "\000") e = e in
                match (a, b) with
                | A (V w, f), e when w = v && free e -> Some [ (f, e) ]
                | e, A (V w, f) when w = v && free e -> Some [ (f, e) ]
                | _ -> None)
            | _ -> None
          in
          match matches cond with
          | Some tests ->
              let hits =
                List.fold_left
                  (fun acc (f, e) -> Flt (acc, "selectattr", [ S f; S "eq"; e ]))
                  it tests
              in
              Some
                (If
                   ( [
                       ( Bin (">", Flt (hits, "length", []), N "0"),
                         subst v (Flt (hits, "first", [])) inner );
                     ],
                     None ))
          | None -> None)
      | _ -> None)
  | _ -> None

(* The nodes with every block inside a value made inline, and what could not be. *)
let in_place nodes =
  let h =
    { place = Data; name = Buffer.create 8; naming = false; attr = Buffer.create 8; open_ = [] }
  in
  let problems = ref [] in
  let where () =
    let tag = Buffer.contents h.name and attr = Buffer.contents h.attr in
    if attr = "" then Printf.sprintf "<%s>" tag else Printf.sprintf "%s= of <%s>" attr tag
  in
  (* A block's body with the elements it opened and HTML lets end by themselves closed, as lfm's
     blocks hold whole elements: <option>s in a loop. The page renders the same. *)
  (* A loop's body with the elements it opened and HTML lets end by themselves closed: in Go's
     output the next round's <option> or <li> ended them; lfm's blocks hold whole elements. The
     page renders the same. Only elements opened on top of what was open before count. *)
  let rec block ?(loop = false) body =
    let before = h.open_ in
    let body = go body in
    let rec opened l =
      if l == before then Some []
      else match l with [] -> None | x :: rest -> Option.map (List.cons x) (opened rest)
    in
    match opened h.open_ with
    | Some (_ :: _ as extra)
      when loop && h.place = Data && List.for_all (fun e -> List.mem e optional_end) extra ->
        h.open_ <- before;
        body @ [ T (String.concat "" (List.map (fun e -> "</" ^ e ^ ">") extra)) ]
    | _ -> body
  and go nodes = List.map node nodes
  and node n =
    match (n, h.place) with
    | T s, _ ->
        feed h s;
        n
    | If (branches, else_), (Value _ | Unquoted) -> (
        match branches_value branches else_ with
        | Some v -> P v
        | None ->
            problems :=
              Printf.sprintf "An if inside the value %s holds a loop or a variable." (where ())
              :: !problems;
            n)
    | (For _ as f), (Value _ | Unquoted | Tag) when found f <> None -> node (Option.get (found f))
    | For _, (Value _ | Unquoted | Tag) ->
        problems :=
          Printf.sprintf "A range inside %s: lfm's loops make elements, not parts of a tag."
            (where ())
          :: !problems;
        n
    | If (branches, else_), _ ->
        (* Each branch starts where the block does; the text after it reads from the first. *)
        let start = h.place in
        let branches =
          List.mapi
            (fun k (c, body) ->
              let saved = h.place in
              if k > 0 then h.place <- start;
              let body = block body in
              if k > 0 then h.place <- saved;
              (c, body))
            branches
        in
        let saved = h.place in
        let else_ =
          Option.map
            (fun e ->
              h.place <- start;
              let e = block e in
              h.place <- saved;
              e)
            else_
        in
        If (branches, else_)
    | For (v, it, body, empty), _ ->
        let body = block ~loop:true body in
        For (v, it, body, Option.map (fun e -> block e) empty)
    | (P _ | Set _ | Com _), _ -> n
  in
  let nodes = go nodes in
  (nodes, List.rev !problems)

(* ── Names ── *)

let reserved =
  [ "page"; "site"; "loop"; "caller"; "true"; "false"; "none"; "and"; "or"; "not"; "in"; "is";
    "if"; "else"; "elif"; "for"; "endfor"; "endif"; "set"; "call"; "raw"; "range"; "edition";
    "printable"; "data" ]
  @ Lfm_tmpl.Ast.filter_names
[@@ocamlformat "disable"]

let component_name name =
  let base = Filename.basename name in
  let base =
    List.fold_left
      (fun s suf ->
        if String.ends_with ~suffix:suf s then String.sub s 0 (String.length s - String.length suf)
        else s)
      base
      [ ".html.tmpl"; ".tmpl"; ".html" ]
  in
  let dir =
    let d = Filename.dirname name in
    let d =
      if String.starts_with ~prefix:"partials" d then String.sub d 8 (String.length d - 8) else d
    in
    String.concat "_" (List.filter (( <> ) "") (String.split_on_char '/' d))
  in
  let raw = if dir = "" || dir = "." then base else dir ^ "_" ^ base in
  let b = Buffer.create (String.length raw) in
  String.iteri
    (fun i c ->
      match c with
      | 'A' .. 'Z' ->
          (* A word starts at a capital after a small letter or digit, or at the last capital of a
             run that a small letter follows: ISODate is iso_date, ID is id. *)
          let lower = function 'a' .. 'z' | '0' .. '9' -> true | _ -> false in
          let starts =
            i > 0
            && (lower raw.[i - 1]
               || i + 1 < String.length raw
                  && (match raw.[i - 1] with 'A' .. 'Z' -> true | _ -> false)
                  && match raw.[i + 1] with 'a' .. 'z' -> true | _ -> false)
          in
          if starts && Buffer.length b > 0 && Buffer.nth b (Buffer.length b - 1) <> '_' then
            Buffer.add_char b '_';
          Buffer.add_char b (Char.lowercase_ascii c)
      | 'a' .. 'z' | '0' .. '9' -> Buffer.add_char b c
      | _ ->
          if Buffer.length b > 0 && Buffer.nth b (Buffer.length b - 1) <> '_' then
            Buffer.add_char b '_')
    raw;
  let s = Buffer.contents b in
  let s = if String.ends_with ~suffix:"_" s then String.sub s 0 (String.length s - 1) else s in
  let s =
    match s with "" -> "part" | s when s.[0] >= '0' && s.[0] <= '9' -> "part_" ^ s | s -> s
  in
  if List.mem s reserved then s ^ "_part" else s

(* Go struct fields (a printable generator's results, the edition's size) are capitalized; lfm's
   are snake_case. Keys of the printable's data are JSON's and stay as written. *)
let field_name = function
  | "IsoDate" -> "date" (* Go's method on a day; lfm's day has the date as text *)
  | f -> if f <> "" && f.[0] >= 'A' && f.[0] <= 'Z' then component_name f else f

(* ── State ── *)

type dotv =
  | Page  (** The page's config. *)
  | Print  (** A printable's view: edition, printable, data. *)
  | Inputs of { fold : bool; pages : string list }
      (** A component's own root: its fields are its inputs; [pages] are inputs that hold the page.
      *)
  | Page_as of ex  (** The page, held by a name (a component's input). *)
  | Ex of ex
  | Dict of (string * dotv) list

type comp_state = {
  mutable inputs : string list;  (** In first-use order. *)
  mutable css_c : string list;
  mutable js_c : string list;
}

type st = {
  pg : page;
  mutable findings : finding list;
  mutable comps : component list;  (** Newest first. *)
  mutable sorted : string list list;
  mutable lacking : string list;  (** Components called without a value this page lacks. *)
  elems : (string, J.t option list) Hashtbl.t;
      (** Each loop variable's possible values, from the data it walks; [None] a missing one. *)
  declared : (string, unit) Hashtbl.t;  (** Names a {% set %} made, which later sets may change. *)
  memo : (string, string * string list * bool) Hashtbl.t;
      (** By name and call kind: the call name, its inputs, whether it takes its dot whole. *)
  used_names : (string, unit) Hashtbl.t;  (** Call names given, per page. *)
  defines : (string, string * G.node list) Hashtbl.t;
  mutable stack : string list;
  inline : string -> bool;
  generated : (string, unit) Hashtbl.t;
      (** Local names holding a generator's result or a part of one: their fields are Go's. *)
}

type env = {
  dot : dotv;
  root : dotv;
  vars : (string * ex) list;
  file : string;
  cs : comp_state option;  (** Inside a component. *)
  component : bool;  (** In a component's own template (not the page's, not written in place). *)
  names : (string, unit) Hashtbl.t;  (** Local names taken in this template. *)
  in_loop : bool;
  defined : ex list;  (** Values a condition around here asked for: [x is defined and …]. *)
}

exception Refused of int * string * string

let refuse line message fix = raise (Refused (line, message, fix))

let fresh env base =
  let base = component_name base in
  let rec go k =
    let n = if k = 1 then base else base ^ string_of_int k in
    if Hashtbl.mem env.names n then go (k + 1)
    else (
      Hashtbl.replace env.names n ();
      n)
  in
  go 1

(* ── Values ── *)

(* Where lfm migrate puts Go's external urls in the new config: lfm prints an external link only
   from the config (links.declared). A URL on the site itself is written in as its path. *)
let external_key = "externalLinks"

let is_external u =
  String.starts_with ~prefix:"https://" u || String.starts_with ~prefix:"http://" u

let url_ex k u = if is_external u then A (A (V "page", external_key), k) else S u

let fold_url st line k rest =
  match List.assoc_opt k st.pg.urls with
  | Some u when rest = [] -> url_ex k u
  | Some _ ->
      refuse line
        (Printf.sprintf "urls.%s is read below its value (urls.%s.%s)." k k (String.concat "." rest))
        "Read the URL itself."
  | None when rest = [] ->
      (* Go read a URL the page does not have as empty: in a condition, false. *)
      Null
  | None ->
      refuse line
        (Printf.sprintf "urls.%s is read, and the page's urls have no %s." k k)
        "Add the URL to urls in the Go lfm.json or remove the reference."

let rec mentions v = function
  | V w -> v = w
  | A (e, _) | Not e | Defined e | Flt (e, _, []) -> mentions v e
  | I (a, b) | Bin (_, a, b) -> mentions v a || mentions v b
  | Sl (e, a, b) ->
      mentions v e
      || Option.fold ~none:false ~some:(mentions v) a
      || Option.fold ~none:false ~some:(mentions v) b
  | Cond (a, b, c) -> mentions v a || mentions v b || mentions v c
  | Flt (e, _, args) -> mentions v e || List.exists (mentions v) args
  | M kvs | Call (_, kvs) -> List.exists (fun (_, e) -> mentions v e) kvs
  | Fn (_, args, kw) -> List.exists (mentions v) args || List.exists (fun (_, e) -> mentions v e) kw
  | S _ | N _ | B _ | Null -> false

let url_var k = component_name k ^ "_url"

(* A component input's variable: its field's name, unless that is one of lfm's or Jinja's own. *)
let input_var n =
  if List.mem n reserved then n ^ "_data" else if not (is_ident n) then component_name n else n

(* urls read by a key from the data ([index $.urls .key]): a map of the URLs whose keys the page's
   data names, which is every key such a lookup can take. *)
(* The page's urls as one value, for a key computed in the template (index $.urls .key). Its
   entries are narrowed where the key is read (index). *)
let urls_map st = M (List.map (fun (k, u) -> (k, url_ex k u)) st.pg.urls)
let generators = [ "calendar"; "bingo"; "wordsearch"; "sudoku"; "maze" ]

let rec generated st = function
  | Fn (f, _, _) -> List.mem f generators
  | V v -> Hashtbl.mem st.generated v
  | A (e, _) | I (e, _) | Sl (e, _, _) | Flt (e, _, _) -> generated st e
  | _ -> false

let chain st e fs =
  List.fold_left (fun e f -> A (e, if generated st e then field_name f else f)) e fs

let mark st name e = if st.pg.printable && generated st e then Hashtbl.replace st.generated name ()

let rec resolve st env line (d : dotv) fs =
  let page_fields base = function
    | "data" :: k :: rest -> chain st (A (base, k)) rest
    | [ "data" ] -> refuse line "The whole of .data is read." "Read its fields one by one."
    | "urls" :: k :: rest -> url_read st env line k rest
    | [ "urls" ] -> urls_map st
    | fs -> chain st base fs
  in
  match d with
  | Page -> page_fields (V "page") fs
  | Page_as e -> page_fields e fs
  | Inputs { fold; pages } -> (
      let input n rest =
        let v = input_var n in
        let e =
          if List.mem n pages then resolve st env line (Page_as (V v)) rest else chain st (V v) rest
        in
        (* An input that holds the page may fold away entirely (urls): then it is no input. *)
        (if mentions v e then
           match env.cs with
           | Some cs -> if not (List.mem n cs.inputs) then cs.inputs <- cs.inputs @ [ n ]
           | None -> ());
        e
      in
      match fs with
      | "data" :: k :: rest when fold -> input k rest
      | "urls" :: k :: rest when fold -> url_read st env line k rest
      | [ "urls" ] when fold -> urls_map st
      | n :: rest -> input n rest
      | [] -> whole st env line d)
  | Print -> (
      match fs with
      | "Edition" :: rest -> edition st line (V "edition") rest
      | "Data" :: rest -> chain st (V "data") rest
      | [ "Name" ] -> A (V "printable", "name")
      | [ "Version" ] -> A (V "printable", "version")
      | [ "Language" ] -> A (V "page", "language")
      | [ "Shop" ] -> A (V "printable", "seller")
      | "Parts" :: _ ->
          refuse line
            "The printable's .Parts (the Contents of its concept, which is gone) has no \
             counterpart: parts are read from the pages' data-part."
            "Count them with <span class=\"part-count\"></span>, or write the parts into the \
             template."
      | "Promise" :: _ ->
          refuse line
            "The printable's .Promise (the Promise of its concept, which is gone) has no \
             counterpart."
            "Write the promise into the template as text."
      | f :: _ ->
          refuse line
            (Printf.sprintf "The printable's .%s has no counterpart." f)
            "Write it in the template, or read it from the page's config."
      | [] -> refuse line "The printable's whole view is read." "Read its fields.")
  | Ex e -> chain st e fs
  | Dict kvs -> (
      match fs with
      | n :: rest -> (
          match List.assoc_opt n kvs with
          | Some dv -> if rest = [] then whole st env line dv else resolve st env line dv rest
          | None ->
              refuse line
                (Printf.sprintf "The dict passed here has no %s." n)
                "Pass the value in the dict, or read what it holds.")
      | [] -> whole st env line d)

and edition _st line e = function
  | [] -> e
  | [ "Key" ] -> A (e, "key")
  | [ "Label" ] -> A (e, "label")
  | "Size" :: rest -> List.fold_left (fun e f -> A (e, field_name f)) (A (e, "paper")) rest
  | f :: _ ->
      refuse line
        (Printf.sprintf ".Edition.%s has no counterpart." f)
        "Test the axis by name: edition.ink == \"ink-saver\"."

(* A URL read: in a page, the URL itself; in a component, an input the call passes, so one component
   serves pages whose URLs differ. *)
and url_read st env line k rest =
  if not env.component then fold_url st line k rest
  else begin
    if rest <> [] then ignore (fold_url st line k rest);
    if not (List.mem_assoc k st.pg.urls) then ignore (fold_url st line k []);
    (match env.cs with
    | Some cs ->
        if not (List.mem ("urls." ^ k) cs.inputs) then cs.inputs <- cs.inputs @ [ "urls." ^ k ]
    | None -> ());
    V (url_var k)
  end

and whole st env line = function
  | Page -> V "page"
  | Page_as e -> e
  | Print -> refuse line "The printable's whole view is passed." "Pass the values it needs."
  | Ex e -> e
  | Dict kvs -> M (List.map (fun (k, dv) -> (k, whole st env line dv)) kvs)
  | Inputs _ ->
      refuse line "A partial passes or reads its whole dot, which holds the page's fields."
        "Pass the values the partial reads with dict."

(* ── Pipelines ── *)

(* ── Shapes, for range and slice ── *)

let rec static st = function
  | V "page" when not st.pg.printable -> Some st.pg.data
  | V "data" when st.pg.printable -> Some st.pg.data
  | A (V "page", f) when List.mem_assoc f st.pg.renames ->
      static st (A (V "page", List.assoc f st.pg.renames))
  | A (A (V "page", "commerce"), "offers") -> static st (A (V "page", "offers"))
  | A (e, f) -> ( match static st e with Some (`Assoc l) -> List.assoc_opt f l | _ -> None)
  | I (e, N n) -> (
      match (static st e, int_of_string_opt n) with
      | Some (`List l), Some k when k >= 0 && k < List.length l -> Some (List.nth l k)
      | _ -> None)
  | I (e, S k) -> static st (A (e, k))
  | _ -> None

let path_ex = function V _ | A _ | I _ -> true | _ -> false

(* Every value an expression can hold, from the page's data and the data each loop walks; [None]
   where a field is missing from one of them. [None] overall when not known. *)
let rec values st e : J.t option list option =
  match e with
  | V v when Hashtbl.mem st.elems v -> Some (Hashtbl.find st.elems v)
  | A (e', f) ->
      Option.map
        (List.map (function Some (`Assoc l) -> List.assoc_opt f l | _ -> None))
        (values st e')
  | I (e', k) when match k with S _ | N _ -> false | _ -> true ->
      (* A lookup by a computed key: any of the values there. *)
      Option.map
        (List.concat_map (function
          | Some (`Assoc l) -> List.map (fun (_, v) -> Some v) l
          | Some (`List l) -> List.map Option.some l
          | _ -> [ None ]))
        (values st e')
  | _ -> ( match static st e with Some v -> Some [ Some v ] | None -> None)

(* A value that differs from item to item: read from a loop's items or by a computed key. *)
let rec varied st = function
  | V v -> Hashtbl.mem st.elems v
  | A (e, _) -> varied st e
  | I (e, k) -> ( match k with S _ | N _ -> varied st e | _ -> true)
  | _ -> false

(* What a loop walks, as the values of its variable. *)
let elements st iter =
  Option.map
    (List.concat_map (function
      | Some (`List l) -> List.map Option.some l
      | Some (`Assoc l) -> List.map (fun (_, v) -> Some v) l
      | _ -> []))
    (values st iter)

(* A field some values lack, or all: Go read it as empty; lfm asks first whether it is there. *)
let guard ?(component = false) st c =
  (* Each level that some value lacks is asked for, outermost first: lfm reads none of a missing
     value's fields. In a component the callers' values are not known here, so every field level
     of a condition is asked for. *)
  let rec prefixes = function A (e, f) -> prefixes e @ [ A (e, f) ] | _ -> [] in
  let lacking =
    List.filter
      (fun p -> match values st p with Some vs -> List.mem None vs | None -> component)
      (prefixes c)
  in
  if lacking = [] then c else List.fold_right (fun p acc -> Bin ("and", Defined p, acc)) lacking c

(* A read of a field some items a loop walks lack: Go never reached it there (a missing key stopped its build),
   so it is that value where there is one, else nothing. lfm checks every read against every
   value, so it asks. *)

let rec optional ?(defined = []) st e =
  let o = optional ~defined st in
  match e with
  | A _ when path_ex e && varied st e -> (
      let rec prefixes = function A (e, f) -> prefixes e @ [ A (e, f) ] | _ -> [] in
      (* Null in every item: whatever guards it, it prints nothing. *)
      if
        match values st e with
        | Some (_ :: _ as vs) -> List.for_all (fun v -> v = Some `Null) vs
        | _ -> false
      then S ""
      else
        let lacking =
          List.filter
            (fun p ->
              (not (List.mem p defined))
              && match values st p with Some vs -> List.mem None vs | None -> false)
            (prefixes e)
        in
        match lacking with
        | [] -> e
        | p :: rest ->
            let c = List.fold_left (fun acc p -> Bin ("and", acc, Defined p)) (Defined p) rest in
            Cond (c, e, S ""))
  | I (e, k) -> I (o e, o k)
  | Bin (op, a, b) -> Bin (op, o a, o b)
  | Not e -> Not (o e)
  | Cond (c, a, b) -> Cond (c, o a, o b)
  | Flt (e, n, args) -> Flt (o e, n, List.map o args)
  | M kvs -> M (List.map (fun (k, v) -> (k, o v)) kvs)
  | e -> e

(* What a condition asks is defined, so its branch need not ask again. *)
let rec asked = function Bin ("and", a, b) -> asked a @ asked b | Defined p -> [ p ] | _ -> []

(* Go prints a boolean as true or false; lfm prints only strings and numbers. *)
let boolean st e =
  match values st e with
  | Some (_ :: _ as vs) -> List.for_all (function Some (`Bool _) -> true | _ -> false) vs
  | _ -> false

(* Go slices a text by bytes, lfm by characters: a byte offset into a known text as the characters
   before it. *)
let char_offset line text = function
  | N n as e -> (
      match int_of_string_opt n with
      | Some b when b >= 0 && b <= String.length text ->
          if b < String.length text && Char.code text.[b] land 0xC0 = 0x80 then
            refuse line
              (Printf.sprintf "slice cuts the text %S inside a character at byte %d." text b)
              "Cut it between characters."
          else
            let k = ref 0 in
            for i = 0 to b - 1 do
              if Char.code text.[i] land 0xC0 <> 0x80 then incr k
            done;
            if !k = b then e else N (string_of_int !k)
      | _ ->
          refuse line
            (Printf.sprintf "slice reaches past the text %S." text)
            "Slice within the text.")
  | _ ->
      refuse line
        (Printf.sprintf "slice cuts the text %S at a computed byte offset." text)
        "Cut it at a fixed offset, or keep the parts apart in the data."

let num_ex n = N n

let rec arg st env line (a : G.arg) =
  match a with
  | G.Dot -> whole st env line env.dot
  | G.Field (None, fs) -> resolve st env line env.dot fs
  | G.Field (Some (G.Var ""), fs) -> resolve st env line env.root fs
  | G.Field (Some (G.Var v), fs) -> (
      match var st env line v with
      | V "edition" -> edition st line (V "edition") fs
      | e -> chain st e fs)
  | G.Field (Some G.Dot, fs) -> resolve st env line env.dot fs
  | G.Field (Some b, fs) -> chain st (arg st env line b) fs
  | G.Var "" -> whole st env line env.root
  | G.Var v -> var st env line v
  | G.Str s -> S s
  | G.Num n -> num_ex n
  | G.Bool b -> B b
  | G.Nil -> Null
  | G.Ident f -> call st env line f []
  | G.Paren p -> pipe st env line p

and var _st env line v =
  match List.assoc_opt v env.vars with
  | Some e -> e
  | None -> refuse line (Printf.sprintf "$%s is not declared here." v) "Declare it before its use."

and pipe st env line (p : G.pipeline) =
  List.fold_left
    (fun piped cmd ->
      match (cmd, piped) with
      | [ a ], None -> Some (arg st env line a)
      | G.Field (base, fs) :: margs, _
        when st.pg.printable && fs <> []
             && List.mem (List.nth fs (List.length fs - 1)) [ "Is"; "Option" ] ->
          let prefix = List.filteri (fun i _ -> i < List.length fs - 1) fs in
          let target = arg st env line (G.Field (base, prefix)) in
          let args = List.map (arg st env line) margs @ Option.to_list piped in
          Some (method_ st line target (List.nth fs (List.length fs - 1)) args)
      | G.Ident f :: args, _ ->
          let args = List.map (arg st env line) args in
          Some (call st env line f (args @ Option.to_list piped))
      | _, Some _ ->
          refuse line "A value is piped into something that is not a function."
            "Call a function there."
      | _ -> refuse line "A command has arguments but no function." "Name the function first.")
    None p.cmds
  |> function
  | Some e -> e
  | None -> refuse line "An empty pipeline." "Write a value."

(* Go's Edition methods: Is names a value of some axis, Option an axis. *)
and method_ st line target m args =
  match (m, args) with
  | "Is", [ S v ] -> (
      let v = String.lowercase_ascii v in
      match
        List.find_opt
          (fun (_, values) -> List.mem v (List.map String.lowercase_ascii values))
          st.pg.variants
      with
      | Some (axis, _) -> Bin ("==", A (target, String.lowercase_ascii axis), S v)
      | None ->
          refuse line
            (Printf.sprintf "No axis of the printable has the value %s." v)
            "Name the value as the concept's Editions list it.")
  | "Option", [ S axis ] -> A (target, String.lowercase_ascii axis)
  | _ -> refuse line ("." ^ m ^ " with these values has no translation.") "Test the axis by name."

and call st _env line f args =
  let bin op = function
    | [ a; b ] -> Bin (op, a, b)
    | _ -> refuse line (f ^ " takes two values here.") "Compare two values."
  in
  let rec fold_bin op = function
    | [ a ] -> a
    | a :: rest -> Bin (op, a, fold_bin op rest)
    | [] -> refuse line (f ^ " takes values.") "Give it values."
  in
  match (f, args) with
  | "eq", a :: (_ :: _ as bs) -> fold_bin "or" (List.map (fun b -> Bin ("==", a, b)) bs)
  | "ne", _ -> bin "!=" args
  | "lt", _ -> bin "<" args
  | "le", _ -> bin "<=" args
  | "gt", _ -> bin ">" args
  | "ge", _ -> bin ">=" args
  | "and", _ :: _ :: _ -> fold_bin "and" args
  | "or", _ :: _ :: _ -> fold_bin "or" args
  | "not", [ a ] -> Not a
  | "index", [ (M _ as x); k ] when x = urls_map st -> (
      (* Only the urls the key can name, when the data says which: else all of them. *)
      let all = match x with M kvs -> kvs | _ -> [] in
      match values st k with
      | Some vs when vs <> [] && List.for_all (function Some (`String _) -> true | _ -> false) vs
        -> (
          let names = List.filter_map (function Some (`String n) -> Some n | _ -> None) vs in
          let kvs = List.filter (fun (n, _) -> List.mem n names) all in
          match kvs with [ (n, v) ] when k = S n -> v | _ -> I (M kvs, k))
      | _ -> I (x, k))
  | "index", x :: keys ->
      List.fold_left
        (fun e k -> match k with S s when is_ident s -> A (e, s) | k -> I (e, k))
        x keys
  | "slice", x :: bounds when List.length bounds <= 2 -> (
      let bounds =
        match static st x with
        | Some (`String text) when not (String.for_all (fun c -> Char.code c < 128) text) ->
            List.map (char_offset line text) bounds
        | _ -> bounds
      in
      match bounds with
      | [ a ] -> Sl (x, Some a, None)
      | [ a; b ] -> Sl (x, Some a, Some b)
      | _ -> x)
  | "len", [ x ] -> Flt (x, "length", [])
  | ("html" | "js" | "urlquery"), [ x ] -> x
  | "printf", S fmt :: vals -> printf_ex line fmt vals
  | "dict", kvs ->
      let rec pairs = function
        | S k :: v :: rest -> (k, v) :: pairs rest
        | [] -> []
        | _ ->
            refuse line "dict takes string keys and values in pairs." "Write dict \"key\" value …"
      in
      M (pairs kvs)
  | "add", [ a; b ] when st.pg.printable -> Bin ("+", a, b)
  | "sub", [ a; b ] when st.pg.printable -> Bin ("-", a, b)
  | "mul", [ a; b ] when st.pg.printable -> Bin ("*", a, b)
  | "mod", [ a; b ] when st.pg.printable -> Bin ("%", a, b)
  | "seq", [ n ] when st.pg.printable -> Fn ("range", [ N "1"; Bin ("+", n, N "1") ], [])
  | "chunk", [ xs; n ] when st.pg.printable -> Flt (xs, "batch", [ n ])
  | "calendar", from :: start :: months when st.pg.printable ->
      Fn ("calendar", [ from ], ("start", start) :: List.map (fun m -> ("months", m)) months)
  | ("bingo" | "wordsearch" | "sudoku" | "maze"), _ when st.pg.printable -> Fn (f, args, [])
  | _ ->
      refuse line
        (Printf.sprintf "%s with %d value%s has no translation." f (List.length args)
           (if List.length args = 1 then "" else "s"))
        "Rewrite the spot with comparisons, index, slice, len or printf \"%s\"."

and printf_ex line fmt vals =
  (* %s %d %v and %%: the parts joined with ~. *)
  let parts = ref [] and lit = Buffer.create 16 and vals = ref vals in
  let flush () =
    if Buffer.length lit > 0 then begin
      parts := S (Buffer.contents lit) :: !parts;
      Buffer.clear lit
    end
  in
  let n = String.length fmt in
  let i = ref 0 in
  while !i < n do
    if fmt.[!i] = '%' && !i + 1 < n then begin
      (match fmt.[!i + 1] with
      | '%' -> Buffer.add_char lit '%'
      | 's' | 'd' | 'v' -> (
          flush ();
          match !vals with
          | v :: rest ->
              parts := v :: !parts;
              vals := rest
          | [] -> refuse line "printf has more verbs than values." "Give each verb its value.")
      | '0' when !i + 3 < n && fmt.[!i + 2] >= '1' && fmt.[!i + 2] <= '9' && fmt.[!i + 3] = 'd' -> (
          (* %02d: zero-padded to a width; a longer number prints whole, as Go printed it. *)
          flush ();
          let w = Char.code fmt.[!i + 2] - Char.code '0' in
          match !vals with
          | v :: rest ->
              let padded =
                Sl (Bin ("~", S (String.make (w - 1) '0'), v), Some (N (string_of_int (-w))), None)
              in
              let short = Bin ("<", Flt (Bin ("~", S "", v), "length", []), N (string_of_int w)) in
              parts := Cond (short, padded, v) :: !parts;
              vals := rest;
              i := !i + 2
          | [] -> refuse line "printf has more verbs than values." "Give each verb its value.")
      | c ->
          refuse line
            (Printf.sprintf "printf's %%%c has no translation." c)
            "Use %s, %d, %v or %0Nd, or format the value in config.");
      i := !i + 2
    end
    else begin
      Buffer.add_char lit fmt.[!i];
      incr i
    end
  done;
  flush ();
  match List.rev !parts with
  | [] -> S ""
  | [ p ] -> p
  | p :: rest -> List.fold_left (fun a b -> Bin ("~", a, b)) p rest

(* A literal printed as Go printed it: as text, its markup characters escaped. *)
let escape s =
  let b = Buffer.create (String.length s) in
  String.iter
    (function
      | '&' -> Buffer.add_string b "&amp;"
      | '<' -> Buffer.add_string b "&lt;"
      | '>' -> Buffer.add_string b "&gt;"
      | '"' -> Buffer.add_string b "&#34;"
      | c -> Buffer.add_char b c)
    s;
  Buffer.contents b

(* and/or outside a condition give an operand, which lfm's templates say with an inline if. *)
let rec value = function
  | Bin ("or", a, b) -> Cond (a, a, value b)
  | Bin ("and", a, b) -> Cond (a, value b, a)
  | e -> e

(* A pipeline printed: printf's parts printed one after another, so numbers need no ~. *)
let printed st env line (p : G.pipeline) =
  match List.rev p.cmds with
  (* Go's count of the concept's parts is lfm's count of the pages' parts. *)
  | [ [ G.Ident "len"; G.Field (base, [ "Parts" ]) ] ]
    when match (base, env.dot, env.root) with
         | None, Print, _ | Some (G.Var ""), _, Print -> true
         | _ -> false ->
      [ T {|<span class="part-count"></span>|} ]
  | (G.Ident "printf" :: G.Str fmt :: args) :: [] ->
      let vals = List.map (arg st env line) args in
      let rec split acc = function Bin ("~", a, b) -> split (b :: acc) a | e -> e :: acc in
      List.map
        (fun e -> match e with S s -> T (escape s) | e -> P e)
        (split [] (printf_ex line fmt vals))
  | _ -> (
      match value (pipe st env line p) with
      | S s -> [ T (escape s) ]
      (* Go prints a boolean as true or false; lfm prints only strings and numbers. *)
      | e when boolean st e -> [ P (Cond (e, S "true", S "false")) ]
      | e -> [ P e ])

(* ── Nodes ── *)

let style_or_script st env (p : G.pipeline) =
  match p.cmds with
  | [ [ G.Ident ("style" as k); G.Str path ] ] | [ [ G.Ident ("script" as k); G.Str path ] ] ->
      (match env.cs with
      | Some cs ->
          if k = "style" then cs.css_c <- cs.css_c @ [ path ] else cs.js_c <- cs.js_c @ [ path ]
      | None -> ());
      ignore st;
      Some (k, path)
  | _ -> None

(* Whether a template's top scope uses its dot whole: printed, passed on (other than to a
   template, which inherits fields), ranged or withed over. *)
let uses_whole_dot nodes =
  let rec in_arg = function
    | G.Dot -> true
    | G.Paren p -> in_pipe p
    | G.Field (Some a, _) -> in_arg a
    | _ -> false
  and in_pipe (p : G.pipeline) = List.exists (List.exists in_arg) p.cmds in
  let rec go = function
    | G.Action (p, _) -> in_pipe p
    | G.If { branches; else_; _ } ->
        List.exists (fun (p, b) -> in_pipe p || List.exists go b) branches
        || Option.fold ~none:false ~some:(List.exists go) else_
    | G.Range { pipe; else_; _ } ->
        in_pipe pipe || Option.fold ~none:false ~some:(List.exists go) else_
    | G.With { branches; else_; _ } ->
        List.exists (fun ((p : G.pipeline), _) -> in_pipe p) branches
        || Option.fold ~none:false ~some:(List.exists go) else_
    | G.Template { arg = Some { cmds = [ [ (G.Dot | G.Var "") ] ]; _ }; _ } -> false
    | G.Template { arg = Some p; _ } -> in_pipe p
    | _ -> false
  in
  List.exists go nodes

let rec nodes st env (ns : G.node list) : nd list =
  let out = ref [] in
  let env = ref env in
  List.iter
    (fun n ->
      try
        match node st !env n with
        | `Nodes l -> out := List.rev_append l !out
        | `Bind (name, v, set) ->
            env := { !env with vars = (name, v) :: !env.vars };
            Option.iter (fun s -> out := s :: !out) set
      with Refused (line, message, fix) ->
        st.findings <- { file = !env.file; line; message; fix } :: st.findings)
    ns;
  List.rev !out

and node st env (n : G.node) =
  match n with
  | G.Text s -> `Nodes [ T s ]
  | G.Comment c -> `Nodes [ Com c ]
  | G.Define _ -> `Nodes []
  | G.Break line | G.Continue line ->
      refuse line "break and continue have no translation." "Filter the list before the loop."
  | G.Action (p, line) -> (
      match style_or_script st env p with
      | Some _ -> `Nodes []
      | None -> (
          match p.decl with
          | [] ->
              `Nodes
                (List.map
                   (function P e -> P (optional ~defined:env.defined st e) | n -> n)
                   (printed st env line p))
          | [ v ] when not p.assign -> (
              let e = value (pipe st env line { p with decl = [] }) in
              match e with
              | V _ ->
                  (* Another name for the item, the page or the edition: the same value. *)
                  `Bind (v, e, None)
              | e ->
                  let name = fresh env v in
                  mark st name e;
                  Hashtbl.replace st.declared name ();
                  `Bind (v, V name, Some (Set (name, e))))
          | [ v ] -> (
              match List.assoc_opt v env.vars with
              | Some (V name) when (not env.in_loop) && Hashtbl.mem st.declared name ->
                  let e = value (pipe st env line { p with decl = [] }) in
                  mark st name e;
                  `Nodes [ Set (name, e) ]
              | _ ->
                  refuse line
                    (Printf.sprintf "$%s is changed inside a loop." v)
                    "Compute the value before the loop, or in config.")
          | _ -> refuse line "Several variables declared at once." "Declare one per action."))
  | G.If { branches; else_; line } ->
      let branches =
        List.map
          (fun ((p : G.pipeline), body) ->
            let c = guard ~component:env.component st (pipe st env line p) in
            (c, nodes st { env with defined = asked c @ env.defined } body))
          branches
      in
      `Nodes [ If (branches, Option.map (nodes st env) else_) ]
  | G.With
      {
        branches =
          [
            ( { decl = []; cmds = [ [ (G.Field ((None | Some (G.Var "")), [ "data" ]) as a) ] ]; _ },
              body );
          ];
        else_ = None;
        _;
      }
    when match a with G.Field (None, _) -> env.dot = Page | _ -> env.root = Page ->
      (* {{with .data}}: the data is the page's top level now, so its body reads the page. *)
      `Nodes (nodes st { env with dot = Page } body)
  | G.With { branches; else_; line } ->
      let sets = ref [] in
      let branches =
        List.map
          (fun ((p : G.pipeline), body) ->
            let e = pipe st env line { p with decl = [] } in
            let e, env' =
              if path_ex e || literal_truth e <> None then (e, env)
              else
                let name = fresh env "value" in
                mark st name e;
                sets := Set (name, e) :: !sets;
                (V name, env)
            in
            let env' =
              match p.decl with [ v ] -> { env' with vars = (v, e) :: env'.vars } | _ -> env'
            in
            let c = guard ~component:env.component st e in
            (c, nodes st { env' with dot = Ex e; defined = asked c @ env'.defined } body))
          branches
      in
      `Nodes (List.rev !sets @ [ If (branches, Option.map (nodes st env) else_) ])
  | G.Range { pipe = p; body; else_; line } ->
      let iter = pipe st env line { p with decl = [] } in
      let shape = static st iter in
      let is_map = match shape with Some (`Assoc _) -> true | _ -> false in
      (match shape with
      | Some (`Assoc l) -> (
          let keys = List.map fst l in
          let rec path = function
            | V "page" -> Some []
            | A (e, f) -> Option.map (fun p -> p @ [ f ]) (path e)
            | _ -> None
          in
          if keys <> List.sort compare keys then
            match path iter with
            | Some (_ :: _ as p) ->
                (* The config is lfm migrate's to write: the map's keys go in Go's order. *)
                if not (List.mem p st.sorted) then st.sorted <- p :: st.sorted
            | _ ->
                refuse line "This range walks a map whose keys are not in order; Go sorts them."
                  "Order the keys in the Go config, or make the map a list.")
      | _ -> ());
      let base =
        match iter with
        | A (_, f) when String.length f > 4 && String.ends_with ~suffix:"ies" f ->
            String.sub f 0 (String.length f - 3) ^ "y"
        | A (_, f) when String.length f > 3 && String.ends_with ~suffix:"s" f ->
            String.sub f 0 (String.length f - 1)
        | _ -> "item"
      in
      let index_var, value_var =
        match p.decl with
        | [] -> (None, fresh env base)
        | [ v ] -> (None, fresh env v)
        | [ i; v ] -> (Some i, fresh env v)
        | _ -> refuse line "A range declares more than two variables." "Declare at most two."
      in
      let vars_go, targets, prelude =
        match (index_var, is_map) with
        | None, false -> ([], [ value_var ], [])
        | None, true -> ([], [ fresh env "key"; value_var ], [])
        | Some i, true ->
            let k = fresh env i in
            ([ (i, V k) ], [ k; value_var ], [])
        | Some i, false ->
            let k = fresh env i in
            ([ (i, V k) ], [ value_var ], [ Set (k, A (V "loop", "index0")) ])
      in
      let vars_go =
        (match p.decl with [ v ] | [ _; v ] -> [ (v, V value_var) ] | _ -> []) @ vars_go
      in
      mark st value_var iter;
      Option.iter (Hashtbl.replace st.elems value_var) (elements st iter);
      (* A variable set at the end of each round to the item ($p = $w) is the previous item when
         read in the next: lfm reads it from the list, list[pos - 1], and the first round from
         the value it had before the loop. *)
      let outer v =
        match List.assoc_opt v env.vars with
        | Some (V n) when Hashtbl.mem st.declared n -> Some n
        | _ -> None
      in
      (* A top-level $v = … that nothing after it in the round reads. *)
      let rec arg_reads v = function
        | G.Var w -> v = w
        | G.Field (Some a, _) -> arg_reads v a
        | G.Paren q -> pipe_reads v q
        | _ -> false
      and pipe_reads v (q : G.pipeline) =
        List.mem v q.decl || List.exists (List.exists (arg_reads v)) q.cmds
      and reads v = function
        | G.Action (q, _) -> pipe_reads v q
        | G.If { branches; else_; _ } | G.With { branches; else_; _ } ->
            List.exists (fun (q, b) -> pipe_reads v q || List.exists (reads v) b) branches
            || Option.fold ~none:false ~some:(List.exists (reads v)) else_
        | G.Range { pipe; body; else_; _ } ->
            pipe_reads v pipe
            || List.exists (reads v) body
            || Option.fold ~none:false ~some:(List.exists (reads v)) else_
        | G.Template { arg = Some q; _ } -> pipe_reads v q
        | _ -> false
      in
      let body, carried =
        if is_map then (body, [])
        else
          let rec go before = function
            | [] -> ([], [])
            | (G.Action (({ assign = true; decl = [ v ]; _ } as q), l) as n) :: rest
              when outer v <> None && not (List.exists (reads v) rest) ->
                let rest', carried = go (n :: before) rest in
                (rest', (v, q, l, List.rev before) :: carried)
            | n :: rest ->
                let rest', carried = go (n :: before) rest in
                (n :: rest', carried)
          in
          go [] body
      in
      let pos, prelude =
        match (carried, index_var, prelude) with
        | [], _, _ -> (None, prelude)
        | _, Some _, Set (k, _) :: _ -> (Some k, prelude)
        | _ ->
            let k = fresh env "position" in
            (Some k, prelude @ [ Set (k, A (V "loop", "index0")) ])
      in
      let item_at at index =
        let vars =
          (match p.decl with [ v ] | [ _; v ] -> [ (v, at) ] | _ -> [])
          @ (match index_var with Some i -> [ (i, index) ] | None -> [])
          @ env.vars
        in
        { env with dot = Ex at; vars }
      in
      let carried_vars, after =
        match pos with
        | None -> ([], [])
        | Some pos ->
            let before = Bin ("-", V pos, N "1") in
            let last = Flt (iter, "last", []) in
            List.fold_left
              (fun (vars, after) (v, (q : G.pipeline), l, before_it) ->
                let n = Option.get (outer v) in
                (* The round's own variables declared before it, for that item too. *)
                let e at index =
                  let env =
                    List.fold_left
                      (fun env node ->
                        match node with
                        | G.Action (({ assign = false; decl = [ x ]; _ } as d), dl) ->
                            let x_e = value (pipe st env dl { d with decl = [] }) in
                            { env with vars = (x, x_e) :: env.vars }
                        | _ -> env)
                      (item_at at index) before_it
                  in
                  value (pipe st env l { q with decl = []; assign = false })
                in
                ( (v, Cond (Bin ("==", V pos, N "0"), V n, e (I (iter, before)) before)) :: vars,
                  after
                  @ [
                      Set (n, Cond (iter, e last (Bin ("-", Flt (iter, "length", []), N "1")), V n));
                    ] ))
              ([], []) carried
      in
      let env' =
        {
          env with
          dot = Ex (V value_var);
          vars = carried_vars @ vars_go @ env.vars;
          in_loop = true;
        }
      in
      let iter = if is_map then Flt (iter, "items", []) else iter in
      `Nodes
        (For (targets, iter, prelude @ nodes st env' body, Option.map (nodes st env) else_) :: after)
  | G.Template { name; arg; line } -> `Nodes (template st env line name arg)

and template st env line name argp =
  let source =
    match Hashtbl.find_opt st.defines name with
    | Some (file, body) -> Some (file, body)
    | None -> (
        match st.pg.partial name with
        | Some (file, src) -> (
            match G.parse src with
            | Ok ns ->
                collect_defines st file ns;
                Some (file, ns)
            | Error (l, m) ->
                refuse line
                  (Printf.sprintf "The partial %s does not parse (line %d: %s)." name l m)
                  "Fix the partial.")
        | None -> None)
  in
  match source with
  | None ->
      refuse line
        (Printf.sprintf "The template %s is neither a partial nor defined." name)
        "Create the partial or remove the call."
  | Some (file, body) ->
      if List.mem name st.stack then
        refuse line
          (Printf.sprintf "%s calls itself (%s)." name
             (String.concat " → " (List.rev (name :: st.stack))))
          "Break the cycle.";
      (* (dict …) and (.) say what dict … and . say. *)
      let rec bare (p : G.pipeline) =
        match p with { cmds = [ [ G.Paren inner ] ]; decl = []; _ } -> bare inner | p -> p
      in
      let argp = Option.map bare argp in
      let d : dotv =
        match argp with
        | None -> Ex Null
        | Some { cmds = [ [ G.Dot ] ]; decl = []; _ } -> env.dot
        | Some { cmds = [ [ G.Var "" ] ]; decl = []; _ } -> env.root
        | Some { cmds = [ G.Ident "dict" :: kvs ]; decl = []; _ } ->
            (* The dot and the root stay what they are, so their fields keep folding. *)
            let value = function
              | G.Dot -> env.dot
              | G.Var "" -> env.root
              | a -> Ex (arg st env line a)
            in
            let rec pairs = function
              | G.Str k :: v :: rest -> (k, value v) :: pairs rest
              | [] -> []
              | _ ->
                  refuse line "dict takes string keys and values in pairs."
                    "Write dict \"key\" value …"
            in
            Dict (pairs kvs)
        | Some p -> Ex (pipe st env line p)
      in
      let cname = component_name name in
      st.stack <- name :: st.stack;
      let result =
        if st.inline cname then
          (* In place: the partial's dot is what the call passed; its variables start afresh. *)
          nodes st { env with dot = d; root = d; vars = []; file; cs = env.cs } body
        else component_call st env line name cname file body d
      in
      st.stack <- List.tl st.stack;
      result

and collect_defines st file ns =
  List.iter
    (function
      | G.Define { name; body; _ } ->
          if not (Hashtbl.mem st.defines name) then Hashtbl.replace st.defines name (file, body)
      | _ -> ())
    ns

and component_call st env line name cname file body d =
  let kind =
    match d with
    | Page -> "page"
    | Print -> "print"
    | Inputs { fold; _ } -> if fold then "page" else "root"
    | Page_as _ -> "page"
    | Ex _ -> "value"
    | Dict kvs ->
        "dict:"
        ^ String.concat ","
            (List.sort compare
               (List.map
                  (fun (k, dv) -> match dv with Page | Page_as _ -> k ^ "=page" | _ -> k)
                  kvs))
  in
  let call_name, inputs, whole_mode =
    match Hashtbl.find_opt st.memo (name ^ "\000" ^ kind) with
    | Some r -> r
    | None ->
        let call_name =
          let rec pick k =
            let n = if k = 1 then cname else cname ^ "_" ^ string_of_int k in
            if Hashtbl.mem st.used_names n then pick (k + 1) else n
          in
          pick 1
        in
        Hashtbl.replace st.used_names call_name ();
        let whole_mode = uses_whole_dot body in
        let cs = { inputs = []; css_c = []; js_c = [] } in
        let root : dotv =
          if whole_mode then begin
            cs.inputs <- [ "item" ];
            Ex (V "item")
          end
          else
            Inputs
              {
                fold =
                  (match d with
                  | Page | Page_as _ -> true
                  | Inputs { fold; _ } -> fold
                  | _ -> false);
                pages =
                  (match d with
                  | Dict kvs ->
                      List.filter_map
                        (fun (k, dv) -> match dv with Page | Page_as _ -> Some k | _ -> None)
                        kvs
                  | _ -> []);
              }
        in
        let names = Hashtbl.create 16 in
        List.iter (fun n -> Hashtbl.replace names n ()) [ "item" ];
        let cenv =
          {
            dot = root;
            root;
            vars = [];
            file;
            cs = Some cs;
            component = true;
            names;
            in_loop = false;
            defined = [];
          }
        in
        (* Inputs are found while translating; the locals avoid every field name it reads. *)
        let rec reserve = function
          | G.Field (None, f :: _) -> Hashtbl.replace names f ()
          | G.Field (Some a, _) | G.Paren { cmds = [ [ a ] ]; _ } -> reserve a
          | G.Paren p -> List.iter (List.iter reserve) p.cmds
          | _ -> ()
        in
        let rec scan = function
          | G.Action (p, _) -> List.iter (List.iter reserve) p.cmds
          | G.If { branches; else_; _ } | G.With { branches; else_; _ } ->
              List.iter
                (fun ((p : G.pipeline), b) ->
                  List.iter (List.iter reserve) p.cmds;
                  List.iter scan b)
                branches;
              Option.iter (List.iter scan) else_
          | G.Range { pipe; body; else_; _ } ->
              List.iter (List.iter reserve) pipe.cmds;
              List.iter scan body;
              Option.iter (List.iter scan) else_
          | G.Template { arg = Some p; _ } -> List.iter (List.iter reserve) p.cmds
          | _ -> ()
        in
        List.iter scan body;
        let translated, problems =
          in_place
            (joined
               (operands
                  (folded (renamed ~details:st.pg.offer_details st.pg.renames (nodes st cenv body)))))
        in
        List.iter
          (fun message ->
            st.findings <-
              {
                file;
                line;
                message;
                fix =
                  "Put the whole value in the page data and print it there, or make the loop build \
                   whole elements.";
              }
              :: st.findings)
          problems;
        let html = print_nodes translated in
        (match Lfm_tmpl.Parser.parse ~file:(call_name ^ ".html") html with
        | Ok _ -> ()
        | Error d ->
            st.findings <-
              {
                file;
                line;
                message = "lfm migrate wrote a component lfm cannot read: " ^ d.message;
                fix = "Report this partial to lfm.";
              }
              :: st.findings);
        st.comps <-
          { name = call_name; html; css = cs.css_c; js = cs.js_c; from = file } :: st.comps;
        let r = (call_name, cs.inputs, whole_mode) in
        Hashtbl.replace st.memo (name ^ "\000" ^ kind) r;
        r
  in
  let args =
    if whole_mode then [ ("item", whole st env line d) ]
    else
      List.map
        (fun n ->
          if String.starts_with ~prefix:"urls." n then
            let k = String.sub n 5 (String.length n - 5) in
            (url_var k, url_read st env line k [])
          else
            let e = resolve st env line d [ n ] in
            (* A field this page does not have: Go's partial read it as empty. *)
            let e =
              match values st e with
              | Some vs when List.for_all Option.is_none vs ->
                  if not (List.mem call_name st.lacking) then st.lacking <- call_name :: st.lacking;
                  Null
              | _ -> e
            in
            (input_var n, e))
        inputs
  in
  [ P (Call (call_name, args)) ]

let calls src =
  match G.parse src with
  | Error _ -> []
  | Ok ns ->
      let acc = ref [] in
      let rec go = function
        | G.Template { name; _ } -> if not (List.mem name !acc) then acc := name :: !acc
        | G.If { branches; else_; _ } | G.With { branches; else_; _ } ->
            List.iter (fun (_, b) -> List.iter go b) branches;
            Option.iter (List.iter go) else_
        | G.Range { body; else_; _ } ->
            List.iter go body;
            Option.iter (List.iter go) else_
        | G.Define { body; _ } -> List.iter go body
        | _ -> ()
      in
      List.iter go ns;
      List.rev !acc

(* Go appended the selected config as JSON at the end of the body, its paths' structure kept. *)
let browser_data (pg : page) =
  match pg.browser_data with
  | [] -> None
  | paths ->
      let leaf full =
        match full with
        | [ "urls"; k ] -> S (Option.value ~default:"" (List.assoc_opt k pg.urls))
        | "data" :: k :: rest -> List.fold_left (fun e f -> A (e, f)) (A (V "page", k)) rest
        | fs -> List.fold_left (fun e f -> A (e, f)) (V "page") fs
      in
      let rec add tree parts full =
        match parts with
        | [] -> tree
        | [ last ] -> List.filter (fun (k, _) -> k <> last) tree @ [ (last, `Leaf (leaf full)) ]
        | p :: rest ->
            let sub = match List.assoc_opt p tree with Some (`Node t) -> t | _ -> [] in
            List.filter (fun (k, _) -> k <> p) tree @ [ (p, `Node (add sub rest full)) ]
      in
      let tree =
        List.fold_left
          (fun t path ->
            let parts = String.split_on_char '.' path in
            add t parts parts)
          [] paths
      in
      let rec to_ex t =
        M (List.map (fun (k, v) -> (k, match v with `Leaf e -> e | `Node t -> to_ex t)) t)
      in
      Some
        ("<script type=\"application/json\" id=\"product-data\">{{ "
        ^ ex_str (renamed_ex ~details:pg.offer_details pg.renames (to_ex tree))
        ^ " }}</script>")

let page ~inline (pg : page) =
  let st =
    {
      pg;
      findings = [];
      comps = [];
      sorted = [];
      lacking = [];
      elems = Hashtbl.create 16;
      declared = Hashtbl.create 16;
      memo = Hashtbl.create 16;
      used_names = Hashtbl.create 16;
      defines = Hashtbl.create 16;
      stack = [];
      (* A printable's dialect holds in its own file only: its partials are written in place. *)
      inline = (if pg.printable then fun _ -> true else inline);
      generated = Hashtbl.create 8;
    }
  in
  match G.parse pg.source with
  | Error (line, m) ->
      {
        html = "";
        css = [];
        js = [];
        components = [];
        findings =
          [
            {
              file = pg.file;
              line;
              message = "The Go template does not parse: " ^ m;
              fix = "Fix it with Go lfm first.";
            };
          ];
        sorted = [];
        lacking = [];
      }
  | Ok ns ->
      List.iter
        (fun (file, src) ->
          match G.parse src with Ok ns -> collect_defines st file ns | Error _ -> ())
        pg.templates;
      collect_defines st pg.file ns;
      (* Locals never shadow a component: every name a template of the project calls is taken. *)
      let taken = Hashtbl.create 32 in
      let rec reach name =
        if not (Hashtbl.mem taken name) then begin
          Hashtbl.replace taken name ();
          match pg.partial name with Some (_, src) -> List.iter reach (calls src) | None -> ()
        end
      in
      List.iter reach (calls pg.source);
      List.iter (fun (_, src) -> List.iter reach (calls src)) pg.templates;
      Hashtbl.iter (fun name _ -> Hashtbl.replace taken name ()) st.defines;
      let cs = { inputs = []; css_c = []; js_c = [] } in
      let root = if pg.printable then Print else Page in
      let env =
        {
          dot = root;
          root;
          vars = [];
          file = pg.file;
          cs = None;
          component = false;
          names =
            (let t = Hashtbl.create 16 in
             Hashtbl.iter (fun name () -> Hashtbl.replace t (component_name name) ()) taken;
             t);
          in_loop = false;
          defined = [];
        }
      in
      (* The page's own helpers are collected through a state of its own. *)
      let env = { env with cs = Some cs } in
      let translated, problems =
        in_place
          (joined
             (operands
                (folded (renamed ~details:st.pg.offer_details st.pg.renames (nodes st env ns)))))
      in
      List.iter
        (fun message ->
          st.findings <-
            {
              file = pg.file;
              line = 0;
              message;
              fix =
                "Put the whole value in the page data and print it there, or make the loop build \
                 whole elements.";
            }
            :: st.findings)
        problems;
      let html = print_nodes translated in
      let html =
        match browser_data pg with
        | None -> html
        | Some tag -> (
            let rec last from acc =
              match Lfm_base.Text.find ~from html "</body>" with
              | Some k -> last (k + 1) (Some k)
              | None -> acc
            in
            match last 0 None with
            | Some k -> String.sub html 0 k ^ tag ^ String.sub html k (String.length html - k)
            | None -> html ^ tag)
      in
      let file = if pg.printable then "printable.html" else "page.html" in
      (match Lfm_tmpl.Parser.parse ~file html with
      | Ok _ -> ()
      | Error d ->
          st.findings <-
            {
              file = pg.file;
              line = 1;
              message = "lfm migrate wrote a template lfm cannot read: " ^ d.message;
              fix = "Report this template to lfm.";
            }
            :: st.findings);
      {
        html;
        css = cs.css_c;
        js = cs.js_c;
        components = List.rev st.comps;
        findings = List.rev st.findings;
        sorted = List.rev st.sorted;
        lacking = st.lacking;
      }

(* ── Tests ── *)

let%fixture run ?(inline = fun _ -> false) ?(partials = []) ?(urls = []) ?(data = `Assoc [])
    ?(printable = false) ?(variants = []) src =
  page ~inline
    {
      file = "index.html.tmpl";
      source = src;
      partial = (fun n -> Option.map (fun s -> (n, s)) (List.assoc_opt n partials));
      templates = [];
      data;
      urls;
      browser_data = [];
      renames = [];
      offer_details = [];
      printable;
      variants;
    }

let%test "fields, data and urls fold as the config moves them; literals are text" =
  let o =
    run
      ~urls:[ ("anfrage", "/#anfrage?a=1&b=2") ]
      {|<h1>{{.title}}</h1><p>{{.data.lead}}</p><a href="{{.urls.anfrage}}">x</a>|}
  in
  o.findings = []
  && o.html
     = {|<h1>{{ page.title }}</h1><p>{{ page.lead }}</p><a href="/#anfrage?a=1&amp;b=2">x</a>|}

let%test "range, with, index, eq and printf say the same in Jinja" =
  let o =
    run
      ~data:(`Assoc [ ("plan", `Assoc [ ("min", `Int 1) ]) ])
      {|{{range $i, $v := .data.faq}}{{if eq $i 0}}first{{end}}{{$v.q}}{{end}}{{with .data.plan}}{{.min}}{{end}}{{index .data.xs 1}}{{printf "%d of %s" .data.n .title}}|}
  in
  o.findings = []
  && o.html
     = {|{% for v in page.faq %}{% set i = loop.index0 %}{% if i == 0 %}first{% endif %}{{ v.q }}{% endfor %}{% if page.plan %}{{ page.plan.min }}{% endif %}{{ page.xs[1] }}{{ page.n }} of {{ page.title }}|}

let%test
    "a partial called with the dot is a component of the fields it reads; with dict, of its keys" =
  let o =
    run
      ~partials:
        [
          ("partials/site/footer.html.tmpl", {|<footer>{{.title}} {{.data.year}}</footer>|});
          ("partials/card.html.tmpl", {|<a href="{{.root.urls.shop}}">{{.c.name}}</a>|});
        ]
      ~urls:[ ("shop", "/shop/") ]
      ~data:
        (`Assoc
           [
             ("title", `String "T");
             ("year", `Int 2026);
             ("cards", `List [ `Assoc [ ("name", `String "c") ] ]);
           ])
      {|{{template "partials/site/footer.html.tmpl" .}}{{range .data.cards}}{{template "partials/card.html.tmpl" (dict "root" $ "c" .)}}{{end}}|}
  in
  o.findings = []
  && o.html
     = {|{{ site_footer(title=page.title, year=page.year) }}{% for card2 in page.cards %}{{ card(shop_url="/shop/", c=card2) }}{% endfor %}|}
  && List.map (fun (c : component) -> (c.name, c.html)) o.components
     = [
         ("site_footer", {|<footer>{{ title }} {{ year }}</footer>|});
         ("card", {|<a href="{{ shop_url }}">{{ c.name }}</a>|});
       ]

let%test "inlined partials take the call's dot; style and script become imports" =
  let o =
    run
      ~inline:(fun _ -> true)
      ~partials:[ ("partials/x.html.tmpl", {|{{style "assets/x.css"}}<b>{{.name}}</b>|}) ]
      {|{{style "assets/main.css"}}{{script "assets/main.js"}}{{range .data.items}}{{template "partials/x.html.tmpl" .}}{{end}}|}
  in
  o.findings = []
  && o.html = {|{% for item in page.items %}<b>{{ item.name }}</b>{% endfor %}|}
  && o.css = [ "assets/main.css"; "assets/x.css" ]
  && o.js = [ "assets/main.js" ]

let%test "what has no translation is named at its line" =
  let o = run "a\n{{range .data.xs}}{{$n = 1}}{{end}}\n{{printf \"%x\" .data.n}}" in
  List.map (fun (f : finding) -> f.line) o.findings = [ 2; 3 ]

let%test "printables: the edition's axes by name, generators and arithmetic" =
  let o =
    run ~printable:true
      ~variants:[ ("ink", [ "color"; "ink-saver" ]) ]
      {|{{if .Edition.Is "ink-saver"}}i{{end}}{{.Version}}{{range seq 3}}{{mul . 2}}{{end}}{{range chunk .Data.days 7}}w{{end}}|}
  in
  o.findings = []
  && o.html
     = {|{% if edition.ink == "ink-saver" %}i{% endif %}{{ printable.version }}{% for item in range(1, 3 + 1) %}{{ item * 2 }}{% endfor %}{% for item2 in data.days | batch(7) %}w{% endfor %}|}

let%test "printables: a generator's fields are Go's, the data's keys stay as written" =
  let o =
    run ~printable:true
      ~data:(`Assoc [ ("final", `Assoc [ ("de", `Assoc [ ("T01", `String "x") ]) ]) ])
      {|{{with .Data.final.de}}{{.T01}}{{end}}{{range (calendar "2027-01" "monday" 1).Months}}{{.Name}}{{end}}|}
  in
  o.findings = []
  && o.html
     = {|{% if data.final.de %}{{ data.final.de.T01 }}{% endif %}{% for month in calendar("2027-01", start="monday", months=1).months %}{{ month.name }}{% endfor %}|}

let%test "printables: Go slices a known text by bytes, lfm by characters" =
  let data = `Assoc [ ("t", `String "38,5 °C oder") ] in
  let o =
    run ~printable:true ~data {|{{slice .Data.t 0 8}}|{{slice .Data.t 8}}|{{slice .Data.t 0 2}}|}
  in
  o.findings = []
  && o.html = {|{{ data.t[0:7] }}|{{ data.t[7:] }}|{{ data.t[0:2] }}|}
  && List.map
       (fun (f : finding) -> f.line)
       (run ~printable:true ~data {|{{slice .Data.t 6}}|}).findings
     = [ 1 ]

let%test "printables: the count of parts and the seller have counterparts; the plan does not" =
  let o = run ~printable:true {|{{len .Parts}} {{.Shop}} {{len $.Parts}}|} in
  o.findings = []
  && o.html
     = {|<span class="part-count"></span> {{ printable.seller }} <span class="part-count"></span>|}
  && List.length (run ~printable:true "{{range .Parts}}{{.Name}}{{end}}{{.Promise}}").findings = 2

let%test "an external url prints from the config; one on the site is its path" =
  let o =
    run
      ~urls:[ ("shop", "https://shop.example/"); ("home", "/") ]
      {|<a href="{{.urls.shop}}">a</a><a href="{{.urls.home}}">b</a>|}
  in
  o.html = {|<a href="{{ page.externalLinks.shop }}">a</a><a href="/">b</a>|}

let%test "an if inside an attribute's value is an inline value; outside a tag it stays a block" =
  let o =
    run
      ~data:(`Assoc [ ("on", `Bool true) ])
      {|<a class="x {{if .data.on}}y{{else}}z{{end}}">{{if .data.on}}<b>k</b>{{end}}</a>|}
  in
  o.findings = []
  && o.html = {|<a class="x {{ "y" if page.on else "z" }}">{% if page.on %}<b>k</b>{% endif %}</a>|}

let%test "a range inside a tag is named; a loop's <option>s are closed as HTML closes them" =
  let bad = run {|<i data-x="{{range .data.l}}{{.}}{{end}}"></i>|} in
  let ok = run {|<select>{{range .data.l}}<option>{{.}}{{end}}</select>|} in
  List.map (fun f -> f.message) bad.findings
  = [ "A range inside data-x= of <i>: lfm's loops make elements, not parts of a tag." ]
  && ok.html = {|<select>{% for item in page.l %}<option>{{ item }}</option>{% endfor %}</select>|}

let%test "literal dicts and conditions fold; a missing key is Go's zero" =
  let o =
    run
      ~partials:
        [ ("head", {|{{if index . "month"}}M{{end}}<h1>{{.title}}</h1>{{if .c}}{{.c.we}}{{end}}|}) ]
      ~inline:(fun _ -> true)
      {|{{template "head" (dict "title" "T" "c" "")}}|}
  in
  o.findings = [] && o.html = "<h1>T</h1>"

let%test "a field some loop items lack is asked for; a boolean prints as Go printed it" =
  let o =
    run
      ~data:
        (`Assoc
           [
             ( "l",
               `List
                 [ `Assoc [ ("a", `String "x"); ("b", `Bool true) ]; `Assoc [ ("b", `Bool false) ] ]
             );
           ])
      {|{{range .data.l}}{{if .a}}{{.a}}{{end}}<i data-b="{{.b}}"></i>{{end}}|}
  in
  o.findings = []
  && o.html
     = {|{% for item in page.l %}{% if (item.a is defined) and item.a %}{{ item.a }}{% endif %}<i data-b="{{ "true" if item.b else "false" }}"></i>{% endfor %}|}

let%test "a variable carried to the next round is the previous item; %02d pads as Go did" =
  let o =
    run
      ~data:(`Assoc [ ("ws", `List [ `Int 10; `Int 30 ]) ])
      {|{{$p := 0}}{{range $i, $w := .data.ws}}<i data-p="{{$p}}" data-n="{{printf "%02d" $i}}"></i>{{$p = $w}}{{end}}{{$p}}|}
  in
  o.findings = []
  && o.html
     = {|{% set p = 0 %}{% for w in page.ws %}{% set i = loop.index0 %}<i data-p="{{ p if (i == 0) else page.ws[i - 1] }}" data-n="{{ ("0" ~ i)[-2:] if (("" ~ i) | length < 2) else i }}"></i>{% endfor %}{% set p = page.ws | last if page.ws else p %}{{ p }}|}

let%test "an element chosen by a condition and closed by it is one block; or and and as values" =
  let o =
    run
      ~data:(`Assoc [ ("cur", `String "a"); ("k", `String "x") ])
      {|{{if eq .data.cur "a"}}<span>{{else}}<a href="/a">{{end}}<b>A</b>{{if eq .data.cur "a"}}</span>{{else}}</a>{{end}}{{if eq (or .data.k "") "x"}}y{{end}}|}
  in
  o.findings = []
  && o.html
     = {|{% if page.cur == "a" %}<span><b>A</b></span>{% else %}<a href="/a"><b>A</b></a>{% endif %}{% if (page.k if page.k else "") == "x" %}y{% endif %}|}
