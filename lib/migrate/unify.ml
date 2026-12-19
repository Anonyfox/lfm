(* Copies of one partial that differ between pages, made one component (design.md, lfm migrate):
   links resolved against each copy's page and written as site paths, aria-current on the link to
   the calling page as a [current] input, and any other attribute value or text that differs as an
   input of its own. Copies whose element structure differs stay apart. Works on the template's
   text: tags without template syntax are read, everything else must be the same in every copy. *)
open Lfm_base
module H = Lfm_html.Html

let escape_attr s = String.concat "&quot;" (String.split_on_char '"' (Lfm_html.Html.escape_text s))

type attr = { name : string; value : string option  (** As written, escaped. *) }
type tag = { el : string; attrs : attr list; close : bool; raw : string }
type tok = Tag of tag | Same of string

let is_name_char c =
  match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '_' | ':' | '.' -> true | _ -> false

(* A tag's name and attributes; [None] when it is not plain markup. *)
let parse_tag raw =
  let n = String.length raw in
  if
    n < 3
    || raw.[0] <> '<'
    || raw.[n - 1] <> '>'
    || not (match raw.[1] with 'a' .. 'z' | 'A' .. 'Z' -> true | _ -> false)
  then None
  else
    let close = n >= 2 && raw.[n - 2] = '/' in
    let stop = if close then n - 2 else n - 1 in
    let i = ref 1 in
    while !i < stop && is_name_char raw.[!i] do
      incr i
    done;
    let name = String.lowercase_ascii (String.sub raw 1 (!i - 1)) in
    let attrs = ref [] and ok = ref true in
    let skip () =
      while
        !i < stop && (raw.[!i] = ' ' || raw.[!i] = '\n' || raw.[!i] = '\t' || raw.[!i] = '\r')
      do
        incr i
      done
    in
    skip ();
    while !ok && !i < stop do
      let s = !i in
      while !i < stop && is_name_char raw.[!i] do
        incr i
      done;
      if !i = s then ok := false
      else
        let an = String.sub raw s (!i - s) in
        skip ();
        if !i < stop && raw.[!i] = '=' then (
          incr i;
          skip ();
          if !i < stop && (raw.[!i] = '"' || raw.[!i] = '\'') then
            let q = raw.[!i] in
            let s = !i + 1 in
            match String.index_from_opt raw s q with
            | Some e when e < stop ->
                attrs := { name = an; value = Some (String.sub raw s (e - s)) } :: !attrs;
                i := e + 1
            | _ -> ok := false
          else
            let s = !i in
            while !i < stop && not (List.mem raw.[!i] [ ' '; '\n'; '\t'; '\r'; '>' ]) do
              incr i
            done;
            attrs := { name = an; value = Some (String.sub raw s (!i - s)) } :: !attrs)
        else attrs := { name = an; value = None } :: !attrs;
        skip ()
    done;
    if !ok then Some (Tag { el = name; attrs = List.rev !attrs; close; raw }) else None

(* The template's text as tags and runs that must match as they are: text, template syntax,
   comments and tags that hold template syntax. *)
let tokens s =
  let n = String.length s in
  let out = ref [] and buf = Buffer.create 64 in
  let flush () =
    if Buffer.length buf > 0 then (
      out := Same (Buffer.contents buf) :: !out;
      Buffer.clear buf)
  in
  let starts i p = i + String.length p <= n && String.sub s i (String.length p) = p in
  let rec go i =
    if i >= n then ()
    else if starts i "{{" || starts i "{%" || starts i "{#" then (
      let close = match s.[i + 1] with '{' -> "}}" | '%' -> "%}" | _ -> "#}" in
      let e = match Text.find ~from:(i + 2) s close with Some e -> e + 2 | None -> n in
      flush ();
      out := Same (String.sub s i (e - i)) :: !out;
      go e)
    else if s.[i] = '<' && i + 1 < n && (s.[i + 1] = '/' || s.[i + 1] = '!') then (
      (* A closing tag or a comment: one run of its own. *)
      let close = if starts i "<!--" then "-->" else ">" in
      let e =
        match Text.find ~from:(i + 2) s close with Some e -> e + String.length close | None -> n
      in
      flush ();
      out := Same (String.sub s i (e - i)) :: !out;
      go e)
    else if
      s.[i] = '<'
      && i + 1 < n
      && match s.[i + 1] with 'a' .. 'z' | 'A' .. 'Z' -> true | _ -> false
    then (
      (* The tag ends at the first > outside quotes and template syntax. *)
      let rec close j q =
        if j >= n then n
        else
          match q with
          | Some c -> close (j + 1) (if s.[j] = c then None else q)
          | None ->
              if starts j "{{" || starts j "{%" then
                let c = if s.[j + 1] = '{' then "}}" else "%}" in
                match Text.find ~from:(j + 2) s c with Some e -> close (e + 2) None | None -> n
              else if s.[j] = '"' || s.[j] = '\'' then close (j + 1) (Some s.[j])
              else if s.[j] = '>' then j + 1
              else close (j + 1) None
      in
      let e = close (i + 1) None in
      let raw = String.sub s i (e - i) in
      flush ();
      out :=
        (* A tag holding a block is one run; one printing values in its attributes is read. *)
        (if Text.contains raw "{%" || Text.contains raw "{#" then Same raw
         else match parse_tag raw with Some t -> t | None -> Same raw)
        :: !out;
      go e)
    else (
      Buffer.add_char buf s.[i];
      go (i + 1))
  in
  go 0;
  flush ();
  List.rev !out

let print_tag name attrs close =
  "<" ^ name
  ^ String.concat ""
      (List.map
         (fun (a : attr) ->
           " " ^ a.name ^ match a.value with Some v -> "=\"" ^ v ^ "\"" | None -> "")
         attrs)
  ^ if close then "/>" else ">"

let print toks = String.concat "" (List.map (function Same s -> s | Tag { raw; _ } -> raw) toks)

(* Each link's relative address, resolved against the page and written by [site] (a site path, or
   None to keep it). Only links change; a tag written differently is printed anew. *)
let links ~resolve html =
  let changed = ref false in
  let toks =
    List.map
      (function
        | Tag ({ el = "a"; attrs; close; _ } as t) ->
            let attrs' =
              List.map
                (fun a ->
                  match (a.name, a.value) with
                  | "href", Some v -> (
                      match resolve (H.unescape v) with
                      | Some p when p <> H.unescape v ->
                          changed := true;
                          { a with value = Some (escape_attr p) }
                      | _ -> a)
                  | _ -> a)
                attrs
            in
            if attrs' == attrs || attrs' = attrs then Tag t
            else Tag { t with attrs = attrs'; raw = print_tag "a" attrs' close }
        | t -> t)
      (tokens html)
  in
  if !changed then print toks else html

(* A relative link from a page at [base] (a path ending in /), as a path from the root. *)
let resolve_path ~base href =
  let lower = String.lowercase_ascii href in
  if
    href = ""
    || href.[0] = '/'
    || href.[0] = '#'
    || href.[0] = '?'
    || href.[0] = '{'
    || String.contains
         (String.sub lower 0
            (Option.value ~default:(String.length lower) (String.index_opt lower '/')))
         ':'
  then None
  else
    let path, rest =
      match String.index_opt href '#' with
      | Some k -> (String.sub href 0 k, String.sub href k (String.length href - k))
      | None -> (href, "")
    in
    let segs = List.filter (( <> ) "") (String.split_on_char '/' base) in
    let trailing = path = "" || path = "." || path = ".." || String.ends_with ~suffix:"/" path in
    let parts = String.split_on_char '/' path in
    let segs =
      List.fold_left
        (fun acc p ->
          match p with
          | "" | "." -> acc
          | ".." -> ( match List.rev acc with _ :: r -> List.rev r | [] -> [])
          | s -> acc @ [ s ])
        segs parts
    in
    Some (("/" ^ String.concat "/" segs ^ if trailing && segs <> [] then "/" else "") ^ rest)

type result = {
  template : string;
  args : (string * (string * string) list) list;
      (** Per page, the arguments its calls gain: (input, expression). *)
}

let max_inputs = 4

exception Apart

let trim_split s =
  let n = String.length s in
  let ws c = c = ' ' || c = '\n' || c = '\t' || c = '\r' in
  let i = ref 0 in
  while !i < n && ws s.[!i] do
    incr i
  done;
  let j = ref n in
  while !j > !i && ws s.[!j - 1] do
    decr j
  done;
  (String.sub s 0 !i, String.sub s !i (!j - !i), String.sub s !j (n - !j))

(* The calls of [name] in a template: where each one's arguments start and end. *)
let call_spans name html =
  let n = String.length html and m = String.length name in
  let ident c =
    match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '.' -> true | _ -> false
  in
  (* The matching ), past quoted strings and nested parentheses. *)
  let rec close j depth q =
    if j >= n then None
    else
      match q with
      | Some c ->
          if html.[j] = '\\' then close (j + 2) depth q
          else close (j + 1) depth (if html.[j] = c then None else q)
      | None -> (
          match html.[j] with
          | '"' | '\'' -> close (j + 1) depth (Some html.[j])
          | '(' -> close (j + 1) (depth + 1) None
          | ')' -> if depth = 0 then Some j else close (j + 1) (depth - 1) None
          | _ -> close (j + 1) depth None)
  in
  let rec go i acc =
    match Text.find ~from:i html (name ^ "(") with
    | Some k when k = 0 || not (ident html.[k - 1]) -> (
        let open_ = k + m + 1 in
        match close open_ 0 None with
        | Some e -> go (e + 1) ((open_, e) :: acc)
        | None -> List.rev acc)
    | Some k -> go (k + 1) acc
    | None -> List.rev acc
  in
  go 0 []

(* Top-level pieces of an argument list, split at commas outside strings and parentheses. *)
let split_args s =
  let n = String.length s and out = ref [] and start = ref 0 in
  let rec go j depth q =
    if j >= n then ()
    else
      match q with
      | Some c ->
          if s.[j] = '\\' then go (j + 2) depth q
          else go (j + 1) depth (if s.[j] = c then None else q)
      | None -> (
          match s.[j] with
          | '"' | '\'' -> go (j + 1) depth (Some s.[j])
          | '(' | '[' | '{' -> go (j + 1) (depth + 1) None
          | ')' | ']' | '}' -> go (j + 1) (depth - 1) None
          | ',' when depth = 0 ->
              out := String.sub s !start (j - !start) :: !out;
              start := j + 1;
              go (j + 1) depth None
          | _ -> go (j + 1) depth None)
  in
  go 0 0 None;
  out := String.sub s !start (n - !start) :: !out;
  List.filter (fun x -> x <> "") (List.rev_map String.trim !out)

(* The arguments the first call of [name] passes: (input, expression as written). *)
let call_args name html =
  match call_spans name html with
  | (o, e) :: _ ->
      List.filter_map
        (fun a ->
          match String.index_opt a '=' with
          | Some k ->
              Some
                ( String.trim (String.sub a 0 k),
                  String.trim (String.sub a (k + 1) (String.length a - k - 1)) )
          | None -> None)
        (split_args (String.sub html o (e - o)))
  | [] -> []

(* A double-quoted string as written by {!Jinja_tree.quote}, read back. *)
let literal e =
  let n = String.length e in
  if n < 2 || e.[0] <> '"' || e.[n - 1] <> '"' then None
  else
    let b = Buffer.create n in
    let rec go i =
      if i >= n - 1 then Some (Buffer.contents b)
      else if e.[i] = '\\' && i + 1 < n - 1 then (
        Buffer.add_char b e.[i + 1];
        go (i + 2))
      else if e.[i] = '"' then None
      else (
        Buffer.add_char b e.[i];
        go (i + 1))
    in
    go 1

(* The input an attribute value prints whole: [{{ name }}]. *)
let var_of v =
  let v = String.trim v in
  let n = String.length v in
  if n > 4 && String.sub v 0 2 = "{{" && String.sub v (n - 2) 2 = "}}" then
    let x = String.trim (String.sub v 2 (n - 4)) in
    if x <> "" && Jinja_tree.is_ident x then Some x else None
  else None

let bare p =
  if String.length p > 1 && String.ends_with ~suffix:"/" p then String.sub p 0 (String.length p - 1)
  else p

(* [copies]: (page, its served path, its copy, what its call passes). The copies as one template,
   or [None]. *)
let unify copies =
  match copies with
  | [] | [ _ ] -> None
  | _ -> (
      let all = List.map (fun (p, path, html, args) -> (p, path, tokens html, args)) copies in
      let len = List.length (match all with (_, _, t, _) :: _ -> t | [] -> []) in
      (* Names the copies' template syntax uses: an input must not shadow one. *)
      let words =
        String.concat "\000"
          (List.concat_map
             (fun (_, _, t, args) ->
               List.map fst args
               @ List.filter_map
                   (function
                     | Same x when String.length x > 1 && (x.[0] = '{' || x.[0] = '<') -> Some x
                     | Tag t when Text.contains t.raw "{{" -> Some t.raw
                     | _ -> None)
                   t)
             all)
      in
      let taken = Hashtbl.create 8 in
      let fresh base =
        let base = String.map (fun c -> if c = '-' || c = ':' || c = '.' then '_' else c) base in
        let rec pick k =
          let n = if k = 1 then base else base ^ "_" ^ string_of_int k in
          if Hashtbl.mem taken n || Text.contains words n then pick (k + 1) else n
        in
        let n = pick 1 in
        Hashtbl.replace taken n ();
        n
      in
      let inputs = ref [] (* (name, per-page value) *) and current = ref None in
      (* Arguments a page's call lacks for an input the one template reads. *)
      let needs = Hashtbl.create 8 in
      let input base values =
        let n = fresh base in
        inputs := (n, values) :: !inputs;
        if List.length !inputs > max_inputs then raise Apart;
        n
      in
      let current_name () =
        match !current with
        | Some c -> c
        | None ->
            let c = fresh "current" in
            current := Some c;
            c
      in
      (* The page a link leads to, by its href as written: a literal path, or an input whose value
         every page passing it agrees on. Pages that do not pass it are given it. *)
      let target href pages =
        match var_of href with
        | None -> (Jinja_tree.quote (H.unescape href), H.unescape href)
        | Some v -> (
            let passed =
              List.filter_map (fun (_, _, args) -> Option.map literal (List.assoc_opt v args)) pages
            in
            match List.sort_uniq compare passed with
            | [ Some l ] ->
                List.iter
                  (fun (p, _, args) ->
                    if not (List.mem_assoc v args) then
                      Hashtbl.replace needs p
                        ((v, Jinja_tree.quote l)
                        :: Option.value ~default:[] (Hashtbl.find_opt needs p)))
                  pages;
                (v, l)
            | _ -> raise Apart)
      in
      (* The mark is right on exactly the pages the link leads to. *)
      let check_marks l marked =
        if List.exists (fun (path, m) -> m <> (bare path = bare l)) marked then raise Apart
      in
      let same_text col =
        match col with
        | (_, _, Same s, _) :: _
          when List.for_all (function _, _, Same x, _ -> x = s | _ -> false) col ->
            Some s
        | _ -> None
      in
      try
        if List.exists (fun (_, _, t, _) -> List.length t <> len) all then raise Apart;
        let column k = List.map (fun (p, path, t, args) -> (p, path, List.nth t k, args)) all in
        let pages = List.map (fun (p, path, _, args) -> (p, path, args)) all in
        let rec walk k acc =
          if k >= len then List.rev acc
          else
            let col = column k in
            match col with
            | [] -> List.rev acc
            | (_, _, Same s, _) :: _ ->
                if List.for_all (function _, _, Same x, _ -> x = s | _ -> false) col then
                  walk (k + 1) (s :: acc)
                else
                  let parts =
                    List.map
                      (function
                        | p, _, Same x, _ when not (Text.contains x "{" || Text.contains x "<") ->
                            (p, trim_split x)
                        | _ -> raise Apart)
                      col
                  in
                  let lead, _, trail = snd (List.hd parts) in
                  if List.exists (fun (_, (l, c, t)) -> l <> lead || t <> trail || c = "") parts
                  then raise Apart;
                  let n = input "text" (List.map (fun (p, (_, c, _)) -> (p, H.unescape c)) parts) in
                  walk (k + 1) ((lead ^ "{{ " ^ n ^ " }}" ^ trail) :: acc)
            | (_, _, Tag t0, _) :: _ ->
                let tags =
                  List.map (function p, path, Tag t, _ -> (p, path, t) | _ -> raise Apart) col
                in
                let plain (t : tag) = List.filter (fun a -> a.name <> "aria-current") t.attrs in
                let shape (t : tag) =
                  (t.el, t.close, List.map (fun a -> (a.name, a.value = None)) (plain t))
                in
                if List.exists (fun (_, _, t) -> shape t <> shape t0) tags then (
                  (* A link on most pages, another element marked current on the page it leads to:
                     the whole element is chosen by the page, <a>text</a> or <span …>text</span>. *)
                  let links, others = List.partition (fun (_, _, (t : tag)) -> t.el = "a") tags in
                  let one l =
                    match List.sort_uniq compare (List.map (fun (_, _, (t : tag)) -> t.raw) l) with
                    | [ r ] -> r
                    | _ -> raise Apart
                  in
                  if links = [] || others = [] || k + 2 >= len then raise Apart;
                  let link = one links and other = one others in
                  let el = match others with (_, _, t) :: _ -> t.el | [] -> raise Apart in
                  let text =
                    match same_text (column (k + 1)) with
                    | Some s when not (Text.contains s "<") -> s
                    | _ -> raise Apart
                  in
                  let closes = column (k + 2) in
                  List.iter2
                    (fun (_, _, (t : tag)) (_, _, tok, _) ->
                      if tok <> Same ("</" ^ t.el ^ ">") then raise Apart)
                    tags closes;
                  (match
                     List.find_opt
                       (fun a -> a.name = "aria-current")
                       (match others with (_, _, t) :: _ -> t.attrs | [] -> [])
                   with
                  | Some _ -> ()
                  | None -> raise Apart);
                  let href =
                    match
                      List.find_opt
                        (fun a -> a.name = "href")
                        (match links with (_, _, t) :: _ -> t.attrs | [] -> [])
                    with
                    | Some { value = Some h; _ } -> h
                    | _ -> raise Apart
                  in
                  let expr, l = target href pages in
                  check_marks l (List.map (fun (_, path, (t : tag)) -> (path, t.el <> "a")) tags);
                  let c = current_name () in
                  walk (k + 3)
                    (Printf.sprintf "{%% if %s == %s %%}%s%s</%s>{%% else %%}%s%s</a>{%% endif %%}"
                       c expr other text el link text
                    :: acc))
                else
                  let attrs =
                    List.mapi
                      (fun i a ->
                        let vals =
                          List.map (fun (p, _, t) -> (p, (List.nth (plain t) i).value)) tags
                        in
                        if List.for_all (fun (_, v) -> v = a.value) vals then a
                        else if
                          List.exists
                            (fun (_, v) -> Text.contains (Option.value ~default:"" v) "{{")
                            vals
                        then raise Apart
                        else
                          let n =
                            input a.name
                              (List.map
                                 (fun (p, v) -> (p, H.unescape (Option.value ~default:"" v)))
                                 vals)
                          in
                          { a with value = Some ("{{ " ^ n ^ " }}") })
                      (plain t0)
                  in
                  (* aria-current: on this link exactly on the page it leads to. *)
                  let marks =
                    List.map
                      (fun (_, path, (t : tag)) ->
                        (path, List.find_opt (fun a -> a.name = "aria-current") t.attrs))
                      tags
                  in
                  let mark =
                    if List.for_all (fun (_, m) -> m = None) marks then ""
                    else
                      let href =
                        match List.find_opt (fun a -> a.name = "href") attrs with
                        | Some { value = Some h; _ } when t0.el = "a" -> h
                        | _ -> raise Apart
                      in
                      let value =
                        match
                          List.sort_uniq compare
                            (List.filter_map (fun (_, m) -> Option.bind m (fun a -> a.value)) marks)
                        with
                        | [ v ] -> v
                        | _ -> raise Apart
                      in
                      let expr, l = target href pages in
                      check_marks l (List.map (fun (path, m) -> (path, m <> None)) marks);
                      Printf.sprintf " {%% if %s == %s %%}aria-current=\"%s\"{%% endif %%}"
                        (current_name ()) expr value
                  in
                  let printed = print_tag t0.el attrs t0.close in
                  walk (k + 1)
                    ((if mark = "" then printed
                      else
                        let cut = String.length printed - if t0.close then 2 else 1 in
                        String.sub printed 0 cut ^ mark
                        ^ String.sub printed cut (String.length printed - cut))
                    :: acc)
        in
        let out = walk 0 [] in
        (* Copies that differ, yet with nothing to pass, are not one component. *)
        if !inputs = [] && !current = None then raise Apart;
        let args =
          List.map
            (fun (p, _, _, _) ->
              ( p,
                (match !current with Some c -> [ (c, "page.path") ] | None -> [])
                @ List.rev (Option.value ~default:[] (Hashtbl.find_opt needs p))
                @ List.rev_map
                    (fun (n, values) -> (n, Jinja_tree.quote (List.assoc p values)))
                    !inputs ))
            copies
        in
        Some { template = String.concat "" out; args }
      with Apart | Not_found | Failure _ | Invalid_argument _ -> None)

(* [name(…)] calls in a template gain [args]. *)
let add_args name args html =
  if args = [] then html
  else
    let extra = String.concat ", " (List.map (fun (k, v) -> k ^ "=" ^ v) args) in
    let b = Buffer.create (String.length html + 64) in
    let last =
      List.fold_left
        (fun i (o, e) ->
          let inner = String.sub html o (e - o) in
          Buffer.add_string b (String.sub html i (o - i));
          Buffer.add_string b (if String.trim inner = "" then extra else inner ^ ", " ^ extra);
          e)
        0 (call_spans name html)
    in
    Buffer.add_string b (String.sub html last (String.length html - last));
    Buffer.contents b

(* Whether [html] calls [name]. *)
let calls name html = call_spans name html <> []

(* ── Tests ── *)

let%test "links resolve against the page; the rest stays as written" =
  resolve_path ~base:"/kits/a/" "../b/" = Some "/kits/b/"
  && resolve_path ~base:"/kits/a/" "../../#top" = Some "/#top"
  && resolve_path ~base:"/a/" "https://x.dev/" = None
  && resolve_path ~base:"/a/" "mailto:x@y.z" = None
  && resolve_path ~base:"/a/" "/abs/" = None
  && links ~resolve:(resolve_path ~base:"/kits/") {|<nav><a class="x" href="../shop/">S</a></nav>|}
     = {|<nav><a class="x" href="/shop/">S</a></nav>|}
  && links ~resolve:(fun _ -> None) "<p>x</p>" = "<p>x</p>"

let%test "aria-current on the calling page's link becomes a current input; other differences inputs"
    =
  let nav cur label =
    Printf.sprintf
      {|<nav><a href="/"%s>Home</a> <a href="/kits/"%s>Kits</a><span title="%s">%s</span></nav>|}
      (if cur = "/" then {| aria-current="page"|} else "")
      (if cur = "/kits/" then {| aria-current="page"|} else "")
      label label
  in
  match
    unify
      [
        ("a", "/", nav "/" "Start", []);
        ("b", "/kits/", nav "/kits/" "Kits &amp; more", []);
        ("c", "/about/", nav "/about/" "About", []);
      ]
  with
  | None -> false
  | Some r ->
      r.template
      = {|<nav><a href="/" {% if current == "/" %}aria-current="page"{% endif %}>Home</a> <a href="/kits/" {% if current == "/kits/" %}aria-current="page"{% endif %}>Kits</a><span title="{{ title }}">{{ text }}</span></nav>|}
      && List.assoc "b" r.args
         = [ ("current", "page.path"); ("title", {|"Kits & more"|}); ("text", {|"Kits & more"|}) ]
      && add_args "site_nav" (List.assoc "a" r.args) "{{ site_nav() }} {{ site_nav(x=1) }}"
         = {|{{ site_nav(current=page.path, title="Start", text="Start") }} {{ site_nav(x=1, current=page.path, title="Start", text="Start") }}|}

let%test "a link on most pages and a marked span on the page it leads to are one element by page" =
  let foot here =
    String.concat ""
      (List.map
         (fun (v, label, path) ->
           if path = here then Printf.sprintf {|<li><span aria-current="page">%s</span></li>|} label
           else Printf.sprintf {|<li><a href="{{ %s }}">%s</a></li>|} v label)
         [ ("p_a_url", "A", "/a/"); ("p_b_url", "B", "/b/") ])
  in
  let args here =
    List.filter_map
      (fun (v, path) -> if path = here then None else Some (v, Jinja_tree.quote path))
      [ ("p_a_url", "/a/"); ("p_b_url", "/b/") ]
  in
  match unify [ ("a", "/a/", foot "/a/", args "/a/"); ("b", "/b/", foot "/b/", args "/b/") ] with
  | None -> false
  | Some r ->
      r.template
      = {|<li>{% if current == p_a_url %}<span aria-current="page">A</span>{% else %}<a href="{{ p_a_url }}">A</a>{% endif %}</li><li>{% if current == p_b_url %}<span aria-current="page">B</span>{% else %}<a href="{{ p_b_url }}">B</a>{% endif %}</li>|}
      && List.assoc "a" r.args = [ ("current", "page.path"); ("p_a_url", {|"/a/"|}) ]
      && call_args "f" {|{{ f(x="a,b", y=g(1, 2)) }}|} = [ ("x", {|"a,b"|}); ("y", "g(1, 2)") ]

let%test "copies of another structure, a mark on the wrong link, or too many inputs stay apart" =
  unify [ ("a", "/", "<p>x</p>", []); ("b", "/b/", "<p>x</p><p>y</p>", []) ] = None
  && unify
       [
         ("a", "/", {|<a href="/b/" aria-current="page">B</a>|}, []);
         ("b", "/b/", {|<a href="/b/">B</a>|}, []);
       ]
     = None
  && unify
       [
         ("a", "/", {|<i a="1" b="1" c="1" d="1" e="1"></i>|}, []);
         ("b", "/b/", {|<i a="2" b="2" c="2" d="2" e="2"></i>|}, []);
       ]
     = None
