open Ast
open Expression_tokens
include Expression_parser

(* ── Statements ── *)

(* A statement's keyword and the rest, split at the first whitespace of any kind, with the location
   where the rest starts: every expression is located exactly. *)
let split_first (loc : loc) body =
  let n = String.length body in
  let rec skip i = if i < n && Lfm_base.Text.is_space body.[i] then skip (i + 1) else i in
  let rec word i = if i < n && not (Lfm_base.Text.is_space body.[i]) then word (i + 1) else i in
  let i = skip 0 in
  let j = word i in
  let k = skip j in
  let rec back e = if e > k && Lfm_base.Text.is_space body.[e - 1] then back (e - 1) else e in
  (String.sub body i (j - i), String.sub body k (back n - k), Ast.locator loc body k)

let banned =
  [
    ("macro", "Make it a component: a folder in _shared/ that templates call by its name.");
    ("include", "Make it a component and call it.");
    ("import", "Components are in scope everywhere; remove the import.");
    ("from", "Components are in scope everywhere; remove the import.");
    ("extends", "Use components for shared parts; a page is one template.");
    ("block", "Use components for shared parts; a page is one template.");
    ("with", "Use {% set %}.");
    ("filter", "Apply the filter to the value: {{ x | upper }}.");
    ("do", "Templates have no side effects; remove it.");
    ("break", "Filter the list first with selectattr.");
    ("continue", "Filter the list first with selectattr.");
  ]

let dialect_printable file = Filename.basename file = "printable.html"

let parse ~file src =
  let printable = dialect_printable file in
  let src = Lfm_base.Text.strip_bom src in
  let to_diag (l : loc) what fix =
    Lfm_base.Rule.at Tmpl_rules.syntax file ~line:l.line ~column:l.column what ~fix
  in
  match Lexer.tokens src with
  | exception Problem (l, w, f) -> Error (to_diag l w f)
  | toks -> (
      let toks = ref toks in
      let next () =
        match !toks with
        | t :: r ->
            toks := r;
            Some t
        | [] -> None
      in
      (* Parse nodes until one of [stops] (a statement keyword) or the end. Returns nodes and the stop. *)
      let depth = ref 0 and opened = ref { line = 1; column = 1 } in
      let rec nodes stops =
        (* Blocks nest as deep as any page needs, not as deep as the stack allows. *)
        if !depth > max_depth then
          raise
            (Problem
               ( !opened,
                 Printf.sprintf "Blocks are nested more than %d deep." max_depth,
                 "Use a component for the repeated part." ));
        incr depth;
        let r = nodes_in stops in
        decr depth;
        r
      and nodes_in stops =
        let acc = ref [] in
        let rec loop () =
          match next () with
          | None -> (List.rev !acc, None)
          | Some (Lexer.Text (s, l)) ->
              acc := Text (s, l) :: !acc;
              loop ()
          | Some (Lexer.Verbatim (s, l)) ->
              acc := Verbatim (s, l) :: !acc;
              loop ()
          | Some (Lexer.Tag { kind = Print; body; body_loc; _ }) ->
              acc := Print (parse_expr ~printable ~cond:false body_loc body) :: !acc;
              loop ()
          | Some (Lexer.Tag { kind = Stmt; body; loc; body_loc }) -> (
              let kw, rest, rest_loc = split_first body_loc body in
              if List.mem kw stops then (
                (* else and the end tags take nothing: {% else if x %} is not an elif. *)
                if kw <> "elif" && rest <> "" then
                  raise
                    (Problem
                       ( rest_loc,
                         Printf.sprintf "{%% %s %%} takes nothing after %s." kw kw,
                         if kw = "else" then
                           "Write {% elif condition %} for another branch, or {% else %} alone."
                         else Printf.sprintf "Write {%% %s %%} alone." kw ));
                (List.rev !acc, Some (kw, rest, loc, rest_loc)))
              else
                match (kw, List.assoc_opt kw banned) with
                | _, Some fix ->
                    raise (Problem (loc, Printf.sprintf "{%% %s %%} is not in the subset." kw, fix))
                | kw, None -> (
                    match kw with
                    | "if" ->
                        acc := if_ loc rest_loc rest :: !acc;
                        loop ()
                    | "for" ->
                        acc := for_ loc rest_loc rest :: !acc;
                        loop ()
                    | "set" ->
                        acc := set_ loc rest_loc rest :: !acc;
                        loop ()
                    | "call" ->
                        acc := call_ loc rest_loc rest :: !acc;
                        loop ()
                    | "elif" | "else" | "endif" | "endfor" | "endcall" ->
                        raise
                          (Problem
                             ( loc,
                               Printf.sprintf "{%% %s %%} without its opening tag." kw,
                               "Remove it, or open the block it closes." ))
                    | _ ->
                        raise
                          (Problem
                             ( loc,
                               Printf.sprintf "Unknown statement %s." (Lfm_base.Text.quote kw),
                               "Use if, for, set or call." ))))
        in
        loop ()
      and if_ loc cond_loc cond =
        opened := loc;
        let branches = ref [] and else_ = ref None in
        let rec go cond_loc cond =
          let c = parse_expr ~printable ~cond:true cond_loc cond in
          let body, stop = nodes [ "elif"; "else"; "endif" ] in
          branches := (c, body) :: !branches;
          match stop with
          | Some ("elif", rest, _, rest_loc) -> go rest_loc rest
          | Some ("else", _, _, _) -> (
              let body, stop = nodes [ "endif" ] in
              else_ := Some body;
              match stop with
              | Some _ -> ()
              | None -> raise (Problem (loc, "{% if %} is never closed.", "Add {% endif %}.")))
          | Some _ -> ()
          | None -> raise (Problem (loc, "{% if %} is never closed.", "Add {% endif %}."))
        in
        go cond_loc cond;
        If { branches = List.rev !branches; else_ = !else_; loc }
      and for_ loc rest_loc rest =
        opened := loc;
        (* The names and the iterable come from one token stream: the iterable is never rebuilt from
           words, so its strings and its positions stay exactly as written. *)
        let p = { toks = lex_expr rest_loc rest; k = 0; depth = 0; printable } in
        let needs () =
          raise
            (Problem (loc, "A for loop needs: for x in list.", "Write {% for x in page.items %}."))
        in
        let rec names acc =
          match peek p with
          | Name x when x <> "in" ->
              if not (bindable ~printable x) then refuse_name (ploc p) x;
              if not (snake_case x) then
                raise
                  (Problem
                     ( ploc p,
                       Printf.sprintf "%s is not a name to bind." (Lfm_base.Text.quote x),
                       "Use a snake_case name: {% for item in … %}." ));
              if List.mem x acc then
                raise (Problem (ploc p, Printf.sprintf "%s is bound twice." x, "Use two names."));
              bump p;
              if eat p Op.Comma then names (x :: acc)
              else if is_kw p "in" then List.rev (x :: acc)
              else needs ()
          | _ -> needs ()
        in
        let names = names [] in
        if not (is_kw p "in") then needs ();
        bump p;
        let targets =
          match names with
          | [ x ] -> One x
          | [ k; v ] -> Pair (k, v)
          | _ ->
              raise
                (Problem
                   ( loc,
                     "A for loop binds one name, or two for k, v.",
                     "Write for x in … or for k, v in … | items." ))
        in
        (* The iterable has no inline if, so a trailing `if` is recognised as `for … if`. *)
        let it = or_ p in
        if is_kw p "if" then
          raise
            (Problem
               ( ploc p,
                 "for … if is not in the subset.",
                 "Filter the list with selectattr, which keeps loop.last and the counts right." ));
        if peek p <> Eof then fail p "Unexpected text after the list." "Remove it.";
        check_values ~cond:false it;
        let body, stop = nodes [ "else"; "endfor" ] in
        match stop with
        | Some ("else", _, _, _) -> (
            let empty, stop = nodes [ "endfor" ] in
            match stop with
            | Some _ -> For { targets; iter = it; body; empty = Some empty; loc }
            | None -> raise (Problem (loc, "{% for %} is never closed.", "Add {% endfor %}.")))
        | Some _ -> For { targets; iter = it; body; empty = None; loc }
        | None -> raise (Problem (loc, "{% for %} is never closed.", "Add {% endfor %}."))
      and set_ loc rest_loc rest =
        match String.index_opt rest '=' with
        | None ->
            raise (Problem (loc, "Block set is not in the subset.", "Write {% set x = value %}."))
        | Some i ->
            let name = String.trim (String.sub rest 0 i) in
            if name <> "" && not (bindable ~printable name) then refuse_name loc name;
            if not (snake_case name) then
              raise
                (Problem
                   ( loc,
                     Printf.sprintf "%s is not a name to set." (Lfm_base.Text.quote name),
                     "Use a snake_case name: {% set total_price = … %}." ));
            Set
              {
                name;
                value =
                  parse_expr ~printable ~cond:false
                    (Ast.locator rest_loc rest (i + 1))
                    (String.sub rest (i + 1) (String.length rest - i - 1));
                loc;
              }
      and call_ loc rest_loc rest =
        opened := loc;
        let e = parse_expr ~printable ~cond:false rest_loc rest in
        match e.e with
        | Call { name; kwargs } -> (
            let body, stop = nodes [ "endcall" ] in
            match stop with
            | Some _ -> Call_block { name; kwargs; body; loc }
            | None -> raise (Problem (loc, "{% call %} is never closed.", "Add {% endcall %}.")))
        | _ ->
            raise
              (Problem
                 ( loc,
                   "{% call %} needs a component call.",
                   "Write {% call card(title=…) %}…{% endcall %}." ))
      in
      (* At the top there are no stops: a stray end tag is refused inside. *)
      match fst (nodes []) with
      | ns -> Ok { file; nodes = ns }
      | exception Problem (l, w, f) -> Error (to_diag l w f))

(* ── Tests ── *)

let%fixture ok s = match parse ~file:"t.html" s with Ok t -> Some t.nodes | Error _ -> None
let%fixture err s = match parse ~file:"t.html" s with Error d -> Some d | Ok _ -> None

let%test "precedence: filters bind tight, ~ below +, comparisons below" =
  match ok "{{ a ~ b | upper }}{% if x + 1 == 2 and not y %}z{% endif %}" with
  | Some
      [
        Print { e = Binop (Concat, { e = Var "a"; _ }, { e = Filter { filter = Upper; _ }; _ }); _ };
        If
          {
            branches =
              [
                ( {
                    e =
                      Binop
                        ( And,
                          { e = Binop (Eq, { e = Binop (Add, _, _); _ }, _); _ },
                          { e = Not _; _ } );
                    _;
                  },
                  [ Text ("z", _) ] );
              ];
            _;
          };
      ] ->
      true
  | _ -> false

let%test "components with named arguments, call blocks and caller" =
  match
    ok
      {|{{ card(title=page.title, n=1) }}{% call card(title="x") %}<p>{{ caller() }}</p>{% endcall %}|}
  with
  | Some
      [
        Print { e = Call { name = "card"; kwargs = [ ("title", _); ("n", _) ] }; _ };
        Call_block
          {
            name = "card";
            body = [ Text ("<p>", _); Print { e = Caller; _ }; Text ("</p>", _) ];
            _;
          };
      ] ->
      true
  | _ -> false

let%test "for with else, two targets, slices and maps" =
  match
    ok "{% for k, v in m | items %}{{ k }}{% else %}-{% endfor %}{{ xs[:3] }}{{ {\"a\": 1} }}"
  with
  | Some
      [
        For { targets = Pair ("k", "v"); empty = Some [ Text ("-", _) ]; _ };
        Print { e = Slice (_, None, Some _); _ };
        Print { e = Map [ ("a", _) ]; _ };
      ] ->
      true
  | _ -> false

let%test "everything outside the subset is an error with a fix" =
  List.for_all
    (fun (src, fix) -> match err src with Some d -> d.fix = fix | None -> false)
    [
      ( "{{ x | default('a') }}",
        "There are no defaults: every value is set in config, or guarded with is defined." );
      ("{{ a or b }}", "Write x if cond else y.");
      ("{{ a / 2 }}", "Pages do not divide; put the computed value in config.");
      ("{{ page.title.upper() }}", "Use the filter: x | upper.");
      ("{{ card('x') }}", "Write name=value: card(title=page.title).");
      ("{% include 'x' %}", "Make it a component and call it.");
      ( "{% for x in xs if x %}{% endfor %}",
        "Filter the list with selectattr, which keeps loop.last and the counts right." );
      ("{{ None }}", "Write none; lfm fmt lowercases it.");
      ("{% if x %}", "Add {% endif %}.");
      ("{{ a if b }}", "Write: a if cond else b.");
    ]

let%test "errors carry the location of the offending token" =
  match err "line one\n  {{ page.title | shout }}" with
  | Some { location = Some { at = Some { line = 2; column = 19 }; _ }; _ } -> true
  | _ -> false

let%prop "never raises on any input [budget 200ms: 100 random inputs]" =
 fun (s : string) ->
  ignore (parse ~file:"f" s);
  true

let%prop "never raises on template-like input [budget 300ms: 500 generated templates]" =
  Fennec_hunt_prop.forall ~count:500 Lfm_testkit.template_gen (fun s ->
      ignore (parse ~file:"f" s);
      true)

let%test "statements split at any whitespace; for keeps its iterable as written" =
  (match
     ok "{% if\tx %}a{% elif\n y %}b{% endif %}{% for\nx in\n['a  b'] %}{{ x }}{% endfor %}"
   with
    | Some
        [
          If { branches = [ _; _ ]; _ };
          For { targets = One "x"; iter = { e = List [ { e = Str "a  b"; _ } ]; _ }; _ };
        ] ->
        true
    | _ -> false)
  && (match ok "{% for k , v in m | items %}{% endfor %}" with
    | Some [ For { targets = Pair ("k", "v"); _ } ] -> true
    | _ -> false)
  && err "{% for in xs %}{% endfor %}" <> None

let%test "an error in an elif is located in the elif, not the if" =
  match err "{% if a %}\n\n{% elif b | bogus %}{% endif %}" with
  | Some { location = Some { at = Some { line = 3; column = c }; _ }; _ } -> c > 10
  | _ -> false

let%test "else and the end tags take nothing after them; set names start with a letter" =
  let refused s = err s <> None in
  refused "{% if a %}x{% else if b %}y{% endif %}"
  && refused "{% for x in xs %}{{ x }}{% endfor junk %}"
  && refused "{% if a %}x{% endif a %}"
  && refused "{% set 1x = 2 %}"
  && ok "{% if a %}x{% elif b %}y{% else %}z{% endif %}{% set _x = 1 %}" <> None

let%test "string escapes use the common subset" =
  let str src = match ok src with Some [ Ast.Print { e = Ast.Str v; _ } ] -> Some v | _ -> None in
  str {|{{ "a\rb" }}|} = Some "a\rb"
  && str {|{{ "caf\u00e9" }}|} = Some "caf\xc3\xa9"
  && err {|{{ "\x41\U0001F600" }}|} <> None
  && str {|{{ "\x41😀" }}|} = Some "A\xf0\x9f\x98\x80"
  && str {|{{ 'it\'s' }}|} = Some "it's"
  && err {|{{ "\q" }}|} <> None
  && err {|{{ "\ud800" }}|} <> None
  && err {|{{ "\x_1" }}|} <> None

let%test "a non-ASCII character is named, and typographic quotes get their fix" =
  (match err "{{ \xe2\x80\x9cx\xe2\x80\x9d }}" with
    | Some d -> d.fix = "Use straight quotes, \" or ', around strings."
    | None -> false)
  &&
  match err "{{ caf\xc3\xa9 }}" with
  | Some d -> d.message = "\xc3\xa9 (U+00E9) is not part of a template expression."
  | None -> false

let%test "an argument or a map key given twice is an error" =
  err "{{ card(a=1, a=2) }}" <> None
  && err {|{{ {"k": 1, "k": 2} }}|} <> None
  && ok {|{{ card(a=1, b={"k": 1, "j": 2}) }}|} <> None

let%test "set and for bind fresh names only, each once; filter arguments may end with a comma" =
  err "{% set page = 1 %}" <> None
  && err "{% set none = 1 %}" <> None
  && err "{% for not in xs %}{% endfor %}" <> None
  && err "{% for loop in xs %}{% endfor %}" <> None
  && err "{% for x, x in m | items %}{% endfor %}" <> None
  && err "{% for x, in xs %}{% endfor %}" <> None
  && ok {|{{ t | replace("a", "b",) }}{% for k, v in m | items %}{% endfor %}|} <> None

let%test "deep nesting is a finding, not a stack overflow" =
  err ("{{ " ^ String.make 10_000 '(' ^ "1" ^ String.make 10_000 ')' ^ " }}") <> None
  && ok ("{{ " ^ String.make 50 '(' ^ "1" ^ String.make 50 ')' ^ " }}") <> None

let%test "deeply nested blocks are a finding" =
  let n = 1000 in
  let src =
    String.concat "" (List.init n (fun _ -> "{% if a %}"))
    ^ String.concat "" (List.init n (fun _ -> "{% endif %}"))
  in
  err src <> None

let%test "comparisons do not chain; minus binds before filters; deep not and minus are findings" =
  err "{{ a == b == c }}" <> None
  && err "{{ 1 < 2 < 3 }}" <> None
  && (match ok "{{ -x | length }}" with
    | Some [ Ast.Print { e = Filter { arg = { e = Neg _; _ }; _ }; _ } ] -> true
    | _ -> false)
  && err ("{{ " ^ String.concat "" (List.init 10_000 (fun _ -> "not ")) ^ "x }}") <> None
  && err ("{{ " ^ String.make 10_000 '-' ^ "1 }}") <> None

let%test "for and set bind names of one shape: snake_case" =
  (match err "{% for Item in page.xs %}{% endfor %}" with
    | Some d -> d.message = "\"Item\" is not a name to bind."
    | None -> false)
  && err "{% for k, V in page.m | items %}{% endfor %}" <> None
  && ok "{% for item_2, _v in page.m | items %}{% endfor %}" <> None
  && err "{% set Total = 1 %}" <> None

let%test "a long chain counts against the nesting limit, as nesting does" =
  let chain link n = "{{ x" ^ String.concat "" (List.init n (fun _ -> link)) ^ " }}" in
  List.for_all
    (fun link -> err (chain link 2_000) <> None && ok (chain link 100) <> None)
    [ ".a"; "[0]"; " | upper"; " ~ y"; " + 1"; " * 2" ]
  && List.for_all
       (fun op ->
         let cond n = "{% if a" ^ String.concat "" (List.init n (fun _ -> op)) ^ " %}{% endif %}" in
         err (cond 2_000) <> None && ok (cond 100) <> None)
       [ " or a"; " and a" ]

let%test "filter calls are checked against the filter's signature" =
  let msg s = match err s with Some d -> d.message | None -> "" in
  msg {|{{ page.posts | sort("t") }}|} = "sort takes no positional arguments."
  && msg {|{{ page.title | replace("a") }}|} = "replace takes 2 positional arguments, not 1."
  && msg {|{{ page.title | upper(1) }}|} = "upper takes no positional arguments."
  && msg {|{{ page.posts | map(attribute="t", attribute="t") }}|} = "attribute is given twice."
  && msg {|{{ page.posts | map }}|} = "map needs attribute=…."
  && msg {|{{ page.posts | sort(by="t") }}|} = "sort has no argument by."
  && msg {|{{ page.posts | selectattr("t", "eqq", "a") }}|}
     = {|selectattr tests with "eq" and a value, "defined" or "none".|}
  && (match err {|{{ page.posts | join(1, 2) }}|} with
    | Some d -> d.rule = Lfm_base.Rule.id Tmpl_rules.syntax && d.fix = {|Write join(", ").|}
    | None -> false)
  && ok {|{{ page.tags | sort(reverse=true, attribute="a") | join(", ") }}|} <> None
  && ok {|{{ xs | selectattr("a", "eq", 1) | rejectattr("b", "none") | map(attribute="c") }}|}
     <> None
