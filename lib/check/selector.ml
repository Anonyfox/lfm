(* Selectors matched right to left over the Dom's parent links. *)
type test = Exists | Equals | Word | Dash | Prefix | Suffix | Contains
type simple = Type of string | Id of string | Class of string | Attr of string * test * string
type compound = simple list

type complex = {
  last : compound;
  before : ([ `Child | `Descendant ] * compound) list;  (** Nearest first. *)
}

type t = complex list

exception Bad of string

let ident_char c =
  (c >= 'a' && c <= 'z')
  || (c >= 'A' && c <= 'Z')
  || (c >= '0' && c <= '9')
  || c = '-' || c = '_'
  || Char.code c >= 128

let parse src =
  let s = String.trim src and pos = ref 0 in
  let n = String.length s in
  let peek () = if !pos < n then Some s.[!pos] else None in
  let ident what =
    let a = !pos in
    while !pos < n && ident_char s.[!pos] do
      incr pos
    done;
    if !pos = a then raise (Bad ("expected " ^ what));
    String.sub s a (!pos - a)
  in
  let skip_ws () =
    while !pos < n && (s.[!pos] = ' ' || s.[!pos] = '\t' || s.[!pos] = '\n') do
      incr pos
    done
  in
  let value () =
    match peek () with
    | Some (('"' | '\'') as q) -> (
        incr pos;
        match String.index_from_opt s !pos q with
        | Some e ->
            let v = String.sub s !pos (e - !pos) in
            pos := e + 1;
            v
        | None -> raise (Bad "an unclosed quote"))
    | _ -> ident "a value"
  in
  let compound () =
    let parts = ref [] and universal = ref false in
    (match peek () with
    | Some '*' ->
        incr pos;
        universal := true
    | Some c when ident_char c -> parts := [ Type (String.lowercase_ascii (ident "a type")) ]
    | _ -> ());
    let rec more () =
      match peek () with
      | Some '#' ->
          incr pos;
          parts := Id (ident "an id") :: !parts;
          more ()
      | Some '.' ->
          incr pos;
          parts := Class (ident "a class") :: !parts;
          more ()
      | Some '[' ->
          incr pos;
          skip_ws ();
          let name = String.lowercase_ascii (ident "an attribute name") in
          skip_ws ();
          let test =
            match peek () with
            | Some ']' -> Exists
            | Some '=' ->
                incr pos;
                Equals
            | Some (('~' | '|' | '^' | '$' | '*') as c) when !pos + 1 < n && s.[!pos + 1] = '=' -> (
                pos := !pos + 2;
                match c with
                | '~' -> Word
                | '|' -> Dash
                | '^' -> Prefix
                | '$' -> Suffix
                | _ -> Contains)
            | _ -> raise (Bad "an attribute test lfm does not know")
          in
          skip_ws ();
          let v = if test = Exists then "" else value () in
          skip_ws ();
          if peek () <> Some ']' then raise (Bad "an unclosed [");
          incr pos;
          parts := Attr (name, test, v) :: !parts;
          more ()
      | Some ':' -> raise (Bad "pseudo-classes such as :hover or :nth-child")
      | _ -> ()
    in
    more ();
    (* Nothing at all, as before a leading , or > or after a trailing one: not "every element". *)
    if !parts = [] && not !universal then raise (Bad "an empty selector");
    List.rev !parts
  in
  let complex () =
    let first = compound () in
    let rec go acc =
      let had_ws = !pos < n && (s.[!pos] = ' ' || s.[!pos] = '\t' || s.[!pos] = '\n') in
      skip_ws ();
      match peek () with
      | None | Some ',' -> acc
      | Some '>' ->
          incr pos;
          skip_ws ();
          go ((`Child, compound ()) :: acc)
      | Some ('+' | '~') -> raise (Bad "sibling combinators (+, ~)")
      | Some _ when had_ws -> go ((`Descendant, compound ()) :: acc)
      | Some c -> raise (Bad (Printf.sprintf "an unexpected %C" c))
    in
    (* acc: (combinator before compound, compound), outermost first reversed. *)
    match go [] with
    | [] -> { last = first; before = [] }
    | (_, last) :: _ as rev ->
        (* rev holds the later compounds, nearest last first; rebuild nearest-first. *)
        let all = List.rev rev in
        let compounds = first :: List.map snd all and combs = List.map fst all in
        let rec pairs cs cbs =
          match (cs, cbs) with c :: rest, cb :: cbr -> (cb, c) :: pairs rest cbr | _ -> []
        in
        let before = List.rev (pairs compounds combs) in
        { last; before }
  in
  match
    let rec group acc =
      skip_ws ();
      let c = complex () in
      skip_ws ();
      match peek () with
      | Some ',' ->
          incr pos;
          group (c :: acc)
      | None -> List.rev (c :: acc)
      | Some c -> raise (Bad (Printf.sprintf "an unexpected %C" c))
    in
    if s = "" then raise (Bad "a selector") else group []
  with
  | t -> Ok t
  | exception Bad what ->
      Error
        (Printf.sprintf
           "%s has %s; lfm's selectors take type, #id, .class and [attribute] with descendant and \
            > combinators."
           (Lfm_base.Text.quote src) what)

(* Class lists and ~= split on HTML's white space: space, tab, line feed, form feed, return. *)
let words v =
  List.filter (( <> ) "")
    (String.split_on_char ' '
       (String.map (function '\t' | '\n' | '\012' | '\r' -> ' ' | c -> c) v))

let simple d i = function
  | Type t -> (not (Dom.foreign d i)) && Dom.name d i = t
  | Id v -> Dom.attr d i "id" = Some v
  | Class c -> List.mem c (words (Option.value ~default:"" (Dom.attr d i "class")))
  | Attr (a, Exists, _) -> Dom.has d i a
  | Attr (a, test, v) -> (
      match Dom.attr d i a with
      | None -> false
      | Some x -> (
          match test with
          | Equals -> x = v
          | Word -> List.mem v (words x)
          | Dash -> x = v || String.starts_with ~prefix:(v ^ "-") x
          | Prefix -> v <> "" && String.starts_with ~prefix:v x
          | Suffix -> v <> "" && String.ends_with ~suffix:v x
          | Contains -> v <> "" && Lfm_base.Text.contains x v
          | Exists -> true))

let compound d i c = List.for_all (simple d i) c

let rec chain d i = function
  | [] -> true
  | (`Child, c) :: rest ->
      let p = Dom.parent d i in
      p >= 0 && compound d p c && chain d p rest
  | (`Descendant, c) :: rest ->
      let rec up p = p >= 0 && ((compound d p c && chain d p rest) || up (Dom.parent d p)) in
      up (Dom.parent d i)

let matches d t i = List.exists (fun x -> compound d i x.last && chain d i x.before) t

let%test "selectors: compounds, attributes, combinators, groups; others refused" =
  match
    Lfm_native.Html5.parse
      [
        ( (),
          {
            Lfm_native.Html5.bytes =
              {|<main><section class="a b" id=s><p data-k="x-y">t</p></section><footer><p>f</p></footer></main>|};
            charset = Some "utf-8";
          } );
      ]
  with
  | Ok [ ((), Ok doc) ] ->
      let d = Dom.build doc.nodes in
      let find n =
        let rec go i = if Dom.name d i = n then i else go (i + 1) in
        go 0
      in
      let p = find "p" in
      let sel s = match parse s with Ok t -> matches d t p | Error _ -> false in
      sel "p" && sel "section p" && sel "main > section > p" && sel ".a.b p" && sel "#s p"
      && sel "[data-k]" && sel "[data-k|=x]" && sel "[data-k^=x]" && sel "footer p, section p"
      && (not (sel "footer p"))
      && (not (sel "main > p"))
      && sel "*"
      && Result.is_error (parse "p:hover")
      && Result.is_error (parse "a + b")
      && Result.is_error (parse "")
  | _ -> false

let%test "an empty compound is refused, not read as every element; classes split on any white space"
    =
  let bad s = Result.is_error (parse s) in
  bad ", .x" && bad "> p" && bad "p >" && bad "p, " && bad ""
  && Result.is_ok (parse "*")
  && Result.is_ok (parse "* > p")
  && words "hero\n  intro\tcard" = [ "hero"; "intro"; "card" ]
