open Jinja_tree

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
