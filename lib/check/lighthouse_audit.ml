(* What Lighthouse's audits share: the audit record and its verdict, and the page as the audits
   read it, its elements, roles (A11y's, as axe reads them) and names, worked out once per page. *)

(* The audited categories; performance is scored from the metrics. *)
type category = Accessibility | Best_practices | Seo
type verdict = Na | Pass | Fail of (int option * string) list

type audit = {
  id : string;
  category : category;
  weight : float;
  title : string;  (** What passing means, as Lighthouse titles it. *)
  fix : string;
  judge : (Ctx.t -> verdict) option;
      (** [None] for what a build cannot see: the host's redirects and status codes, its robots.txt
          as served, the browser's deprecation reports and issues panel, cookies set by other sites.
          Lighthouse scores those passed for a page served as built, so they count into the score as
          passed and are no rule of lfm's. *)
}

(* ── The page ── *)

let lower s = String.lowercase_ascii (String.trim s)
let attr d i k = Option.value ~default:"" (Dom.attr d i k)
let has d i k = Dom.has d i k

(* The page's elements outside templates, in order, and by tag name: every audit walks them, so
   they are listed once per page. *)
let elements_fact =
  Ctx.Fact.v "lighthouse.elements" (fun c ->
      let d = Ctx.dom c in
      List.init (Dom.length d) Fun.id |> List.filter (fun i -> not (Dom.in_template d i)))

let by_name_fact =
  Ctx.Fact.v "lighthouse.by-name" (fun c ->
      let d = Ctx.dom c in
      let t = Hashtbl.create 64 in
      List.iter
        (fun i ->
          Hashtbl.replace t (Dom.name d i)
            (i :: Option.value ~default:[] (Hashtbl.find_opt t (Dom.name d i))))
        (List.rev (Ctx.Fact.get c elements_fact));
      t)

let elements c = Ctx.Fact.get c elements_fact
let named c n = Option.value ~default:[] (Hashtbl.find_opt (Ctx.Fact.get c by_name_fact) n)
let explicit = A11y.axe_explicit_role

(* Each element's role, worked out once per page: the audits ask for it again and again. *)
let roles_fact = Ctx.Fact.v "lighthouse.roles" (fun c -> Array.make (Dom.length (Ctx.dom c)) None)

let role c i =
  let known = Ctx.Fact.get c roles_fact in
  match known.(i) with
  | Some r -> r
  | None ->
      let d = Ctx.dom c in
      let r = match explicit d i with Some r -> r | None -> A11y.axe_implicit_role d i in
      known.(i) <- Some r;
      r

let shown d i = not (A11y.unexposed d i)

(* Each element's aria-* attributes, names lowercase, read once per page: four audits ask. *)
let aria_fact =
  Ctx.Fact.v "lighthouse.aria" (fun c ->
      let d = Ctx.dom c in
      Array.init (Dom.length d) (fun i ->
          List.filter_map
            (fun (k, v) ->
              if
                String.length k > 5 && String.starts_with ~prefix:"aria-" (String.lowercase_ascii k)
              then Some (String.lowercase_ascii k, Option.value ~default:"" v)
              else None)
            (Dom.attrs d i)))

let aria_attrs c i = (Ctx.Fact.get c aria_fact).(i)

let with_aria_fact =
  Ctx.Fact.v "lighthouse.with-aria" (fun c ->
      List.filter (fun i -> aria_attrs c i <> []) (Ctx.Fact.get c elements_fact))

let with_aria c = Ctx.Fact.get c with_aria_fact
let name c i = String.trim (A11y.accessible_name c i)
let control_name c i = String.trim (A11y.control_name c i)

(* Elements a role owns: element descendants, through those without a role of their own (generic,
   presentational), plus aria-owns. *)
let owned c d i =
  let rec down p =
    let rec kids k acc =
      if k < 0 then List.rev acc
      else
        let acc =
          match role c k with
          | "" | "generic" | "none" | "presentation" -> List.rev_append (down k) acc
          | _ -> k :: acc
        in
        kids (Dom.next_sibling d k) acc
    in
    kids (Dom.first_child d p) []
  in
  let owns =
    String.split_on_char ' ' (attr d i "aria-owns")
    |> List.filter_map (fun id -> if id = "" then None else A11y.target c id)
  in
  down i @ owns

let fails xs = match xs with [] -> Pass | xs -> Fail xs
let judge_each els f = match els with [] -> Na | els -> fails (List.filter_map f els)
let el i what = Some (Some i, what)

(* A valid language tag's primary subtag. *)
let valid_lang tag =
  let primary = Lfm_base.Lang_tag.primary tag in
  String.length primary >= 2
  && String.length primary <= 3
  && String.for_all (fun ch -> ch >= 'a' && ch <= 'z') primary
  || primary = "i" || primary = "x"

(* A form field a person types or picks into. *)
let field d i =
  match Dom.name d i with
  | "input" ->
      not
        (Lfm_base.Text.one_of
           (lower (attr d i "type"))
           [ "hidden"; "button"; "submit"; "reset"; "image" ])
  | "select" | "textarea" -> true
  | _ -> false
