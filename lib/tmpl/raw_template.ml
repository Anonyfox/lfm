module A = Ast

type part = Lit of string | Hole of A.expr

let rec expr_is_markup (e : A.expr) =
  match e.e with
  | A.Call _ | A.Caller -> true
  | A.Cond { then_; else_; _ } -> expr_is_markup then_ || expr_is_markup else_
  | _ -> false

(* ── JS and CSS files as templates (5.5) ── *)

let build_raw ~lang (t : A.template) =
  let parts = ref [] and st = Lit.create ~lang () in
  let js = lang = Lit.Js in
  let language = if js then "JS" else "CSS" in
  match
    List.iter
      (function
        | A.Text (s, _) | A.Verbatim (s, _) ->
            Lit.feed st s;
            parts := Lit s :: !parts
        | A.Print e ->
            Placement.literal ~lang e (Lit.where st);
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

(* A config string that is a template (the strings of jsonld, 5.7): text and values, no blocks. *)
let build_text (t : A.template) =
  match
    List.map
      (function
        | A.Text (s, _) | A.Verbatim (s, _) -> Lit s
        | A.Print e ->
            if expr_is_markup e then
              raise
                (A.Problem
                   ( e.loc,
                     "A component's HTML cannot go into structured data.",
                     "Pass the value itself." ));
            Hole e
        | A.If { loc; _ } | A.For { loc; _ } | A.Set { loc; _ } | A.Call_block { loc; _ } ->
            raise
              (A.Problem
                 ( loc,
                   "A jsonld string only prints values; blocks are for HTML.",
                   "Print one value per string, or choose the value in the page's config." )))
      t.nodes
  with
  | parts -> Ok parts
  | exception A.Problem (l, what, fix) ->
      Error (Lfm_base.Rule.at Tmpl_rules.structure t.file ~line:l.line ~column:l.column what ~fix)
