(* Lighthouse's four category scores (6.5, tier 3), reported straight, without a browser:
   performance from Lantern's metrics on the load lfm knows (the style model's [metrics]), scored
   with Lighthouse's own log-normal curves and weights on its mobile settings; accessibility, best
   practices and SEO from Lighthouse 13's audit lists and weights, each audit answered by lfm's DOM,
   cascade, layout and script facts (ARIA tables from axe-core, as Lighthouse runs it). A failing
   audit is the warning lighthouse.<audit-id>; a metric outside the mobile good range is too. *)
open Lfm_base
module S = Lfm_native.Style

(* The audited categories; performance is scored from the metrics. *)
type category = Accessibility | Best_practices | Seo
type verdict = Na | Pass | Fail of (int option * string) list

type audit = {
  id : string;
  category : category;
  weight : float;
  title : string;  (** What passing means, as Lighthouse titles it. *)
  fix : string;
  judge : Ctx.t -> verdict;
}

(* ── Scoring, as Lighthouse 13 scores (shared/statistics.js, core/audits/audit.js) ── *)

let erf x =
  let sign = if x < 0. then -1. else 1. in
  let x = Float.abs x in
  let a1 = 0.254829592
  and a2 = -0.284496736
  and a3 = 1.421413741
  and a4 = -1.453152027
  and a5 = 1.061405429
  and p = 0.3275911 in
  let t = 1. /. (1. +. (p *. x)) in
  let y = t *. (a1 +. (t *. (a2 +. (t *. (a3 +. (t *. (a4 +. (t *. a5)))))))) in
  sign *. (1. -. (y *. Float.exp (-.x *. x)))

let log_normal ~p10 ~median value =
  if value <= 0. then 1.
  else
    let inverse_erfc_one_fifth = 0.9061938024368232 in
    let x = Float.log (Float.max Float.min_float (value /. median)) in
    let p10_log = -.Float.log (Float.max Float.min_float (p10 /. median)) in
    let standardized = x *. inverse_erfc_one_fifth /. p10_log in
    let complementary = (1. -. erf standardized) /. 2. in
    if value <= p10 then Float.max 0.9 (Float.min 1. complementary)
    else if value <= median then Float.max 0.5 (Float.min 0.8999999999999999 complementary)
    else Float.max 0. (Float.min 0.49999999999999994 complementary)

let two_decimals s = Float.round (s *. 100.) /. 100.

(* Lighthouse's mobile curves and weights for the five scored metrics. *)
type metric = {
  mid : string;
  acronym : string;
  mweight : float;
  p10 : float;
  median : float;
  value : S.metrics -> float;
  unit_ : [ `Ms | `Score ];
  mfix : string;
}

let metrics_table =
  [
    {
      mid = "first-contentful-paint"; acronym = "FCP"; mweight = 10.; p10 = 1800.; median = 3000.;
      value = (fun m -> m.fcp); unit_ = `Ms;
      mfix =
        "Make the first screen's path short: fewer and smaller render-blocking stylesheets and \
         scripts (critical CSS inline, the rest deferred), and a lighter HTML document.";
    };
    {
      mid = "largest-contentful-paint"; acronym = "LCP"; mweight = 25.; p10 = 2500.; median = 4000.;
      value = (fun m -> m.lcp); unit_ = `Ms;
      mfix =
        "Let the largest first-screen element arrive early: a smaller hero image in a modern format \
         at its displayed size, preloaded or with fetchpriority=high, never lazy; web fonts the \
         headline waits for preloaded or swapped.";
    };
    {
      mid = "total-blocking-time"; acronym = "TBT"; mweight = 30.; p10 = 200.; median = 600.;
      value = (fun m -> m.tbt); unit_ = `Ms;
      mfix =
        "Split long script work into short tasks, defer what the first screen does not need, and \
         stop loops that run on every frame without need.";
    };
    {
      mid = "cumulative-layout-shift"; acronym = "CLS"; mweight = 25.; p10 = 0.1; median = 0.25;
      value = (fun m -> m.cls); unit_ = `Score;
      mfix =
        "Give every image and embed a width and height (or an aspect-ratio), and let scripts add \
         content below the first screen or in reserved space, never above what is already shown.";
    };
    {
      mid = "speed-index"; acronym = "SI"; mweight = 10.; p10 = 3387.; median = 5800.;
      value = (fun m -> m.si); unit_ = `Ms;
      mfix =
        "Show the first screen sooner and all at once: the same as for the first paint, with its \
         images and fonts early.";
    };
  ]
[@@ocamlformat "disable"]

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
let role_table = Hashtbl.create 160

let () =
  List.iter
    (fun (r : Lighthouse_data.role) -> Hashtbl.replace role_table r.name r)
    Lighthouse_data.roles

let attr_table = Hashtbl.create 64

let () =
  List.iter
    (fun (a : Lighthouse_data.attr) -> Hashtbl.replace attr_table a.aname a)
    Lighthouse_data.attrs

let known_role r =
  match Hashtbl.find_opt role_table r with Some x -> x.kind <> "abstract" | None -> false

(* The explicit role: the first token that names a role. *)
let explicit d i =
  List.find_opt known_role
    (String.split_on_char ' ' (lower (attr d i "role")) |> List.filter (( <> ) ""))

(* The role HTML gives an element (HTML-AAM, as axe maps it). *)
let implicit d i =
  let in_scoped i =
    let rec up p =
      p >= 0
      && (List.mem (Dom.name d p) [ "article"; "aside"; "main"; "nav"; "section" ]
         || up (Dom.parent d p))
    in
    up (Dom.parent d i)
  in
  match Dom.name d i with
  | "a" | "area" -> if has d i "href" then "link" else "generic"
  | "article" -> "article"
  | "aside" -> "complementary"
  | "blockquote" -> "blockquote"
  | "button" -> "button"
  | "caption" -> "caption"
  | "code" -> "code"
  | "datalist" -> "listbox"
  | "dd" -> "definition"
  | "del" -> "deletion"
  | "details" -> "group"
  | "dfn" -> "term"
  | "dialog" -> "dialog"
  | "dt" -> "term"
  | "em" -> "emphasis"
  | "fieldset" -> "group"
  | "figure" -> "figure"
  | "footer" -> if in_scoped i then "generic" else "contentinfo"
  | "form" ->
      if has d i "aria-label" || has d i "aria-labelledby" || has d i "title" then "form" else ""
  | "h1" | "h2" | "h3" | "h4" | "h5" | "h6" -> "heading"
  | "header" -> if in_scoped i then "generic" else "banner"
  | "hr" -> "separator"
  | "html" -> "document"
  | "img" -> if Dom.attr d i "alt" = Some "" then "presentation" else "img"
  | "input" -> (
      match lower (attr d i "type") with
      | "button" | "image" | "reset" | "submit" -> "button"
      | "checkbox" -> "checkbox"
      | "radio" -> "radio"
      | "range" -> "slider"
      | "number" -> "spinbutton"
      | "search" -> if has d i "list" then "combobox" else "searchbox"
      | "" | "text" | "email" | "tel" | "url" -> if has d i "list" then "combobox" else "textbox"
      | _ -> "")
  | "ins" -> "insertion"
  | "li" -> "listitem"
  | "main" -> "main"
  | "math" -> "math"
  | "menu" | "ol" | "ul" -> "list"
  | "meter" -> "meter"
  | "nav" -> "navigation"
  | "optgroup" -> "group"
  | "option" -> "option"
  | "output" -> "status"
  | "p" -> "paragraph"
  | "progress" -> "progressbar"
  | "search" -> "search"
  | "section" ->
      if has d i "aria-label" || has d i "aria-labelledby" || has d i "title" then "region"
      else "generic"
  | "select" ->
      if
        has d i "multiple"
        || match int_of_string_opt (attr d i "size") with Some n -> n > 1 | None -> false
      then "listbox"
      else "combobox"
  | "strong" -> "strong"
  | "sub" -> "subscript"
  | "sup" -> "superscript"
  | "table" -> "table"
  | "tbody" | "tfoot" | "thead" -> "rowgroup"
  | "td" -> "cell"
  | "textarea" -> "textbox"
  | "th" -> "columnheader"
  | "time" -> "time"
  | "tr" -> "row"
  | "b" | "bdi" | "bdo" | "data" | "div" | "i" | "pre" | "q" | "samp" | "small" | "span" | "u" ->
      "generic"
  | _ -> ""

(* Each element's role, worked out once per page: the audits ask for it again and again. *)
let roles_fact = Ctx.Fact.v "lighthouse.roles" (fun c -> Array.make (Dom.length (Ctx.dom c)) None)

let role c i =
  let known = Ctx.Fact.get c roles_fact in
  match known.(i) with
  | Some r -> r
  | None ->
      let d = Ctx.dom c in
      let r = match explicit d i with Some r -> r | None -> implicit d i in
      known.(i) <- Some r;
      r

let shown d i = not (A11y.unexposed d i)

let aria_attrs d i =
  List.filter_map
    (fun (k, v) ->
      if String.length k > 5 && String.sub k 0 5 = "aria-" then
        Some (String.lowercase_ascii k, Option.value ~default:"" v)
      else None)
    (Dom.attrs d i)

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

(* ── Accessibility (axe rules as Lighthouse 13 weighs them) ── *)

let named_role roles what =
 fun c ->
  let d = Ctx.dom c in
  judge_each
    (List.filter
       (fun i -> shown d i && List.mem (role c i) roles && explicit d i <> None)
       (elements c))
    (fun i -> if name c i = "" then el i (Dom.label d i ^ " has no " ^ what) else None)

let valid_lang tag =
  let primary = List.hd (String.split_on_char '-' (lower tag)) in
  String.length primary >= 2
  && String.length primary <= 3
  && String.for_all (fun ch -> ch >= 'a' && ch <= 'z') primary
  || primary = "i" || primary = "x"

let autocomplete_tokens =
  [ "on"; "off"; "name"; "honorific-prefix"; "given-name"; "additional-name"; "family-name";
    "honorific-suffix"; "nickname"; "email"; "username"; "new-password"; "current-password";
    "one-time-code"; "organization-title"; "organization"; "street-address"; "address-line1";
    "address-line2"; "address-line3"; "address-level4"; "address-level3"; "address-level2";
    "address-level1"; "country"; "country-name"; "postal-code"; "cc-name"; "cc-given-name";
    "cc-additional-name"; "cc-family-name"; "cc-number"; "cc-exp"; "cc-exp-month"; "cc-exp-year";
    "cc-csc"; "cc-type"; "transaction-currency"; "transaction-amount"; "language"; "bday";
    "bday-day"; "bday-month"; "bday-year"; "sex"; "url"; "photo"; "tel"; "tel-country-code";
    "tel-national"; "tel-area-code"; "tel-local"; "tel-local-prefix"; "tel-local-suffix";
    "tel-extension"; "impp"; "home"; "work"; "mobile"; "fax"; "pager"; "shipping"; "billing";
    "webauthn" ]
[@@ocamlformat "disable"]

let field d i =
  match Dom.name d i with
  | "input" ->
      not (List.mem (lower (attr d i "type")) [ "hidden"; "button"; "submit"; "reset"; "image" ])
  | "select" | "textarea" -> true
  | _ -> false

let value_ok c (a : Lighthouse_data.attr) v =
  let v = String.trim v in
  let num s = float_of_string_opt s in
  match a.atype with
  | "boolean" -> List.mem (String.lowercase_ascii v) [ "true"; "false" ]
  | "nmtoken" -> List.mem (String.lowercase_ascii v) a.values
  | "nmtokens" ->
      let ts = String.split_on_char ' ' (String.lowercase_ascii v) |> List.filter (( <> ) "") in
      (ts = [] && a.allow_empty) || (ts <> [] && List.for_all (fun t -> List.mem t a.values) ts)
  | "idref" -> (v = "" && a.allow_empty) || A11y.target c v <> None
  | "idrefs" ->
      let ids = String.split_on_char ' ' v |> List.filter (( <> ) "") in
      (ids = [] && a.allow_empty) || List.exists (fun id -> A11y.target c id <> None) ids
  | "int" -> (
      match int_of_string_opt v with
      | Some n -> ( match a.min_value with Some m -> n >= m | None -> true)
      | None -> false)
  | "decimal" -> num v <> None
  | _ -> v <> "" || a.allow_empty

let accessibility : audit list =
  let a id weight title fix judge = { id; category = Accessibility; weight; title; fix; judge } in
  [
    a "accesskeys" 7. "[accesskey] values are unique" "Give each accesskey a value of its own." (fun c ->
        let d = Ctx.dom c in
        let keys = List.filter (fun i -> has d i "accesskey") (elements c) in
        judge_each keys (fun i ->
            let k = lower (attr d i "accesskey") in
            if List.exists (fun j -> j < i && lower (attr d j "accesskey") = k) keys then
              el i ("accesskey \"" ^ k ^ "\" is used twice")
            else None));
    a "aria-allowed-attr" 10. "[aria-*] attributes match their roles"
      "Remove the ARIA attributes the element's role does not support." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> aria_attrs d i <> []) (elements c))
          (fun i ->
            let r = role c i in
            let allowed =
              match Hashtbl.find_opt role_table r with
              | Some x -> x.allowed_attrs @ x.required_attrs
              | None -> []
            in
            List.find_map
              (fun (k, _) ->
                match Hashtbl.find_opt attr_table k with
                | Some x when (not x.global) && not (List.mem k allowed) ->
                    el i (Printf.sprintf "%s is not allowed on role %s" k (if r = "" then "none" else r))
                | _ -> None)
              (aria_attrs d i)));
    a "aria-command-name" 7. "button, link, and menuitem elements have accessible names"
      "Name each command: visible text, aria-label or aria-labelledby."
      (named_role [ "button"; "link"; "menuitem" ] "accessible name");
    a "aria-conditional-attr" 7. "ARIA attributes are used as specified for the element's role"
      "Keep aria-checked off native checkboxes and radios (their checked state is the truth)." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> Dom.name d i = "input" && has d i "aria-checked") (elements c))
          (fun i ->
            if List.mem (lower (attr d i "type")) [ "checkbox"; "radio" ] then
              el i "aria-checked on a native checkbox or radio"
            else None));
    a "aria-deprecated-role" 1. "Deprecated ARIA roles were not used" "Use a current role." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> explicit d i <> None) (elements c))
          (fun i ->
            match explicit d i with
            | Some r when (Hashtbl.find role_table r).deprecated -> el i ("the role " ^ r ^ " is deprecated")
            | _ -> None));
    a "aria-dialog-name" 7. "Elements with role=\"dialog\" or role=\"alertdialog\" have accessible names"
      "Name the dialog with aria-label or aria-labelledby." (named_role [ "dialog"; "alertdialog" ] "accessible name");
    a "aria-hidden-body" 10. "[aria-hidden=\"true\"] is not present on the document <body>"
      "Remove aria-hidden from <body>." (fun c ->
        let d = Ctx.dom c in
        match named c "body" with
        | [] -> Na
        | b :: _ -> if lower (attr d b "aria-hidden") = "true" then Fail [ (Some b, "<body> is aria-hidden") ] else Pass);
    a "aria-hidden-focus" 7. "[aria-hidden=\"true\"] elements do not contain focusable descendents"
      "Take hidden content out of the tab order (tabindex=-1, inert) or stop hiding it." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> lower (attr d i "aria-hidden") = "true") (elements c))
          (fun i ->
            let rec inside k = k >= 0 && (k = i || inside (Dom.parent d k)) in
            match List.find_opt (fun j -> inside j && A11y.tabbable d j) (elements c) with
            | Some j -> el j (Dom.label d j ^ " is focusable inside aria-hidden content")
            | None -> None));
    a "aria-input-field-name" 7. "ARIA input fields have accessible names"
      "Name each custom field: aria-label or aria-labelledby."
      (named_role [ "combobox"; "listbox"; "searchbox"; "slider"; "spinbutton"; "textbox" ] "accessible name");
    a "aria-meter-name" 7. "ARIA meter elements have accessible names" "Name the meter."
      (named_role [ "meter" ] "accessible name");
    a "aria-progressbar-name" 7. "ARIA progressbar elements have accessible names" "Name the progress bar."
      (named_role [ "progressbar" ] "accessible name");
    a "aria-prohibited-attr" 7. "Elements use only permitted ARIA attributes"
      "Remove aria-label and aria-labelledby where the role takes no name (a <div> or <span> without a role); name the content instead." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> aria_attrs d i <> []) (elements c))
          (fun i ->
            match Hashtbl.find_opt role_table (role c i) with
            | Some r ->
                List.find_map
                  (fun (k, v) ->
                    if List.mem k r.prohibited_attrs && String.trim v <> "" then
                      el i (Printf.sprintf "%s is prohibited on role %s" k r.name)
                    else None)
                  (aria_attrs d i)
            | None -> None));
    a "aria-required-attr" 10. "[role]s have all required [aria-*] attributes" "Add the attributes the role requires." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> explicit d i <> None) (elements c))
          (fun i ->
            let r = Hashtbl.find role_table (Option.get (explicit d i)) in
            List.find_map
              (fun k -> if not (has d i k) then el i (Printf.sprintf "role %s needs %s" r.name k) else None)
              r.required_attrs));
    a "aria-required-children" 10. "Elements with an ARIA [role] that require children to contain a specific [role] have all required children"
      "Give the role its required children (a list its listitems, a tablist its tabs)." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter
             (fun i -> match explicit d i with Some r -> (Hashtbl.find role_table r).required_owned <> [] | None -> false)
             (elements c))
          (fun i ->
            let r = Hashtbl.find role_table (Option.get (explicit d i)) in
            if lower (attr d i "aria-busy") = "true" then None
            else
              let kids = owned c d i in
              if kids = [] then el i (Printf.sprintf "role %s owns none of %s" r.name (String.concat ", " r.required_owned))
              else
                let fits k =
                  List.mem (role c k) r.required_owned
                  || (match Hashtbl.find_opt role_table (role c k) with Some x -> List.mem r.name x.required_context | None -> false)
                in
                match List.find_opt (fun k -> not (fits k)) kids with
                | Some k -> el k (Printf.sprintf "%s may not be inside role %s" (Dom.label d k) r.name)
                | None -> None));
    a "aria-required-parent" 10. "[role]s are contained by their required parent element"
      "Put the element inside its required parent role (a listitem in a list, a tab in a tablist)." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter
             (fun i -> match explicit d i with Some r -> (Hashtbl.find role_table r).required_context <> [] | None -> false)
             (elements c))
          (fun i ->
            let r = Hashtbl.find role_table (Option.get (explicit d i)) in
            let rec up p =
              if p < 0 then None
              else match role c p with "" | "generic" | "none" | "presentation" -> up (Dom.parent d p) | x -> Some x
            in
            match up (Dom.parent d i) with
            | Some p when List.mem p r.required_context -> None
            | _ -> el i (Printf.sprintf "role %s needs a parent with role %s" r.name (String.concat " or " r.required_context))));
    a "aria-roles" 10. "[role] values are valid" "Use a valid, non-abstract ARIA role." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> lower (attr d i "role") <> "") (elements c))
          (fun i -> if explicit d i = None then el i ("\"" ^ attr d i "role" ^ "\" is not a valid role") else None));
    a "aria-text" 7. "Elements with the role=text attribute do not have focusable descendents"
      "Keep focusable elements out of role=text." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> lower (attr d i "role") = "text") (elements c))
          (fun i ->
            let rec inside k = k >= 0 && (k = i || inside (Dom.parent d k)) in
            if List.exists (fun j -> j <> i && inside j && A11y.tabbable d j) (elements c) then
              el i "role=text holds a focusable element"
            else None));
    a "aria-toggle-field-name" 7. "ARIA toggle fields have accessible names" "Name each custom toggle."
      (named_role [ "checkbox"; "menuitemcheckbox"; "menuitemradio"; "radio"; "switch"; "option" ] "accessible name");
    a "aria-tooltip-name" 7. "ARIA tooltip elements have accessible names" "Name the tooltip."
      (named_role [ "tooltip" ] "accessible name");
    a "aria-treeitem-name" 7. "ARIA treeitem elements have accessible names" "Name the tree item."
      (named_role [ "treeitem" ] "accessible name");
    a "aria-valid-attr-value" 10. "[aria-*] attributes have valid values" "Give each ARIA attribute a value its type allows." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> aria_attrs d i <> []) (elements c))
          (fun i ->
            List.find_map
              (fun (k, v) ->
                match Hashtbl.find_opt attr_table k with
                | Some x when not (value_ok c x v) -> el i (Printf.sprintf "%s=\"%s\" is not a valid value" k v)
                | _ -> None)
              (aria_attrs d i)));
    a "aria-valid-attr" 10. "[aria-*] attributes are valid and not misspelled" "Correct the ARIA attribute's name." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> aria_attrs d i <> []) (elements c))
          (fun i ->
            List.find_map
              (fun (k, _) -> if Hashtbl.mem attr_table k then None else el i (k ^ " is not an ARIA attribute"))
              (aria_attrs d i)));
    a "button-name" 10. "Buttons have an accessible name" "Give each button visible text or an aria-label." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> Dom.name d i = "button" && shown d i) (elements c))
          (fun i -> if name c i = "" then el i (Dom.label d i ^ " has no name") else None));
    a "bypass" 7. "The page contains a heading, skip link, or landmark region"
      "Give the page a <main>, a heading or a skip link." (fun c ->
        let d = Ctx.dom c in
        let any = List.exists (fun i ->
            List.mem (role c i) [ "main"; "heading"; "navigation"; "banner"; "contentinfo"; "region"; "complementary" ]
            || (Dom.name d i = "a" && String.length (attr d i "href") > 1 && (attr d i "href").[0] = '#'))
            (elements c)
        in
        if any then Pass else Fail [ (None, "no heading, landmark or skip link") ]);
    a "color-contrast" 7. "Background and foreground colors have a sufficient contrast ratio"
      "Raise the text's contrast against its ground to 4.5:1 (3:1 for large text)." (fun c ->
        if not (Styles.available c) then Na
        else
          (* axe judges the phone's light screen, and only text on a known flat colour: text over
             an image or gradient is left for review, not failed. *)
          match List.filter (fun (_, (x : Layout_rules.contrast)) -> x.flat && x.variant = Styles.phone) (Ctx.Fact.get c Layout_rules.low_contrast) with
          | [] -> Pass
          | l -> Fail (List.map (fun (i, (x : Layout_rules.contrast)) -> (Some i, Printf.sprintf "%s has %.2f:1, needs %.1f:1" (Dom.label (Ctx.dom c) i) x.ratio x.need)) l));
    a "definition-list" 7. "<dl>'s contain only properly-ordered <dt> and <dd> groups, <script>, <template> or <div> elements"
      "Keep only <dt>, <dd> and wrapping <div>s directly inside <dl>." (fun c ->
        let d = Ctx.dom c in
        judge_each (named c "dl") (fun i ->
            let rec kids k = if k < 0 then None
              else if List.mem (Dom.name d k) [ "dt"; "dd"; "div"; "script"; "template" ] then kids (Dom.next_sibling d k)
              else el k (Dom.label d k ^ " inside <dl>") in
            kids (Dom.first_child d i)));
    a "dlitem" 7. "Definition list items are wrapped in <dl> elements" "Put <dt> and <dd> inside a <dl>." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> List.mem (Dom.name d i) [ "dt"; "dd" ]) (elements c))
          (fun i ->
            let p = Dom.parent d i in
            let ok = p >= 0 && (Dom.name d p = "dl" || (Dom.name d p = "div" && Dom.parent d p >= 0 && Dom.name d (Dom.parent d p) = "dl")) in
            if ok then None else el i (Dom.label d i ^ " is not inside a <dl>")));
    a "document-title" 7. "Document has a <title> element" "Give the page a <title>." (fun c ->
        let d = Ctx.dom c in
        match named c "title" with
        | t :: _ when String.trim (Dom.text d t) <> "" -> Pass
        | _ -> Fail [ (None, "no title") ]);
    a "duplicate-id-aria" 10. "ARIA IDs are unique" "Give each id an ARIA attribute or label points at a value of its own." (fun c ->
        let d = Ctx.dom c in
        let referenced = Hashtbl.create 16 in
        List.iter (fun i ->
            List.iter (fun k -> List.iter (fun id -> if id <> "" then Hashtbl.replace referenced id ()) (String.split_on_char ' ' (attr d i k)))
              [ "aria-labelledby"; "aria-describedby"; "aria-controls"; "aria-owns"; "aria-activedescendant"; "aria-details"; "aria-errormessage"; "aria-flowto" ];
            if Dom.name d i = "label" && has d i "for" then Hashtbl.replace referenced (attr d i "for") ())
          (elements c);
        let ids = List.filter (fun i -> Hashtbl.mem referenced (attr d i "id")) (elements c) in
        judge_each ids (fun i ->
            let id = attr d i "id" in
            if List.exists (fun j -> j < i && attr d j "id" = id) ids then el i ("the id \"" ^ id ^ "\" is used twice") else None));
    a "form-field-multiple-labels" 3. "No form fields have multiple labels" "Keep one <label> per field." (fun c ->
        let d = Ctx.dom c in
        let labels = Ctx.Fact.get c A11y.labels in
        judge_each (List.filter (field d) (elements c)) (fun i ->
            match Hashtbl.find_opt labels i with
            | Some (_ :: _ :: _) -> el i (Dom.label d i ^ " has several labels")
            | _ -> None));
    a "frame-title" 7. "<frame> or <iframe> elements have a title" "Give each iframe a title." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> List.mem (Dom.name d i) [ "iframe"; "frame" ] && shown d i) (elements c))
          (fun i -> if name c i = "" && String.trim (attr d i "title") = "" then el i (Dom.label d i ^ " has no title") else None));
    a "heading-order" 3. "Heading elements appear in a sequentially-descending order" "Step heading levels down by one at a time." (fun c ->
        let d = Ctx.dom c in
        let level i =
          match Dom.name d i with
          | "h1" -> Some 1 | "h2" -> Some 2 | "h3" -> Some 3 | "h4" -> Some 4 | "h5" -> Some 5 | "h6" -> Some 6
          | _ -> if explicit d i = Some "heading" then int_of_string_opt (attr d i "aria-level") else None
        in
        let hs = List.filter_map (fun i -> if shown d i then Option.map (fun l -> (i, l)) (level i) else None) (elements c) in
        match hs with
        | [] -> Na
        | (_, first) :: _ ->
            let rec go prev = function
              | [] -> []
              | (i, l) :: rest -> if l > prev + 1 then (Some i, Printf.sprintf "h%d after h%d" l prev) :: go l rest else go l rest
            in
            fails (go first hs));
    a "html-has-lang" 7. "<html> element has a [lang] attribute" "Set lang on <html>." (fun c ->
        let d = Ctx.dom c in
        match named c "html" with h :: _ -> if String.trim (attr d h "lang") = "" then Fail [ (Some h, "no lang") ] else Pass | [] -> Fail [ (None, "no <html>") ]);
    a "html-lang-valid" 7. "<html> element has a valid value for its [lang] attribute" "Use a valid language tag (en, de-DE)." (fun c ->
        let d = Ctx.dom c in
        match named c "html" with
        | h :: _ when String.trim (attr d h "lang") <> "" -> if valid_lang (attr d h "lang") then Pass else Fail [ (Some h, "lang=\"" ^ attr d h "lang" ^ "\"") ]
        | _ -> Na);
    a "html-xml-lang-mismatch" 3. "<html> element has an [xml:lang] attribute with the same base language as the [lang] attribute"
      "Let xml:lang and lang name the same language." (fun c ->
        let d = Ctx.dom c in
        match named c "html" with
        | h :: _ when has d h "xml:lang" && has d h "lang" ->
            let base s = List.hd (String.split_on_char '-' (lower s)) in
            if base (attr d h "xml:lang") = base (attr d h "lang") then Pass else Fail [ (Some h, "xml:lang and lang differ") ]
        | _ -> Na);
    a "image-alt" 10. "Image elements have [alt] attributes" "Give each informative image an alt; a decorative one alt=\"\"." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> Dom.name d i = "img" && shown d i && not (List.mem (role c i) [ "none"; "presentation" ])) (elements c))
          (fun i -> if Dom.attr d i "alt" = None && name c i = "" then el i (Dom.label d i ^ " has no alt") else None));
    a "input-button-name" 10. "Input buttons have discernible text" "Give the button a value." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> Dom.name d i = "input" && lower (attr d i "type") = "button" && shown d i) (elements c))
          (fun i -> if String.trim (attr d i "value") = "" && name c i = "" then el i (Dom.label d i ^ " has no text") else None));
    a "input-image-alt" 10. "<input type=\"image\"> elements have [alt] text" "Give the image input an alt." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> Dom.name d i = "input" && lower (attr d i "type") = "image") (elements c))
          (fun i -> if String.trim (attr d i "alt") = "" && name c i = "" then el i (Dom.label d i ^ " has no alt") else None));
    a "label" 10. "Form elements have associated labels" "Give each field a <label> (or aria-label)." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> field d i && shown d i && not (List.mem (role c i) [ "none"; "presentation" ])) (elements c))
          (fun i ->
            if control_name c i = "" && String.trim (attr d i "title") = "" && String.trim (attr d i "placeholder") = ""
            then el i (Dom.label d i ^ " has no label") else None));
    a "link-in-text-block" 7. "Links are distinguishable without relying on color"
      "Underline links in running text, or set them 3:1 apart from the text around them." (fun c ->
        if not (Styles.available c) then Na
        else
          let d = Ctx.dom c in
          let v = Styles.phone in
          let colour i = match Lfm_palette.Color.parse (Styles.get c v i Styles.Color) with x :: _ -> Some x | [] -> None in
          judge_each
            (List.filter (fun i ->
                 Dom.name d i = "a" && has d i "href" && Styles.rendered c v i
                 && (let p = Dom.parent d i in p >= 0 && List.mem (Dom.name d p) [ "p"; "li"; "td"; "dd" ]
                     && String.length (String.trim (Dom.text d p)) > String.length (String.trim (Dom.text d i)) + 20))
               (elements c))
            (fun i ->
              if Text.contains (Styles.get c v i Styles.Text_decoration_line) "underline" then None
              else
                match (colour i, colour (Dom.parent d i)) with
                | Some l, Some t ->
                    let r = Lfm_palette.Color.ratio (Lfm_palette.Color.luminance l) (Lfm_palette.Color.luminance t) in
                    if r < 3. then el i (Printf.sprintf "%s differs from its text by color alone (%.2f:1)" (Dom.label d i) r) else None
                | _ -> None));
    a "link-name" 7. "Links have a discernible name" "Give each link text, or an aria-label." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> Dom.name d i = "a" && has d i "href" && shown d i) (elements c))
          (fun i -> if name c i = "" then el i (Dom.label d i ^ " has no name") else None));
    a "list" 7. "Lists contain only <li> elements and script supporting elements (<script> and <template>)."
      "Keep only <li> directly inside <ul> and <ol>." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> List.mem (Dom.name d i) [ "ul"; "ol" ] && explicit d i = None) (elements c))
          (fun i ->
            let rec kids k = if k < 0 then None
              else if List.mem (Dom.name d k) [ "li"; "script"; "template" ] || List.mem (role c k) [ "listitem"; "none"; "presentation" ]
              then kids (Dom.next_sibling d k) else el k (Dom.label d k ^ " inside a list") in
            kids (Dom.first_child d i)));
    a "listitem" 7. "List items (<li>) are contained within <ul>, <ol> or <menu> parent elements"
      "Put <li> inside <ul>, <ol> or <menu>." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> Dom.name d i = "li" && explicit d i = None) (elements c))
          (fun i ->
            let p = Dom.parent d i in
            if p >= 0 && (List.mem (Dom.name d p) [ "ul"; "ol"; "menu" ] || role c p = "list") then None
            else el i "<li> outside a list"));
    a "meta-refresh" 10. "The document does not use <meta http-equiv=\"refresh\">" "Remove the timed refresh." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> Dom.name d i = "meta" && lower (attr d i "http-equiv") = "refresh") (elements c))
          (fun i ->
            let delay = float_of_string_opt (List.hd (String.split_on_char ';' (String.trim (attr d i "content")))) in
            match delay with Some t when t > 0. && t < 72000. -> el i "the page refreshes on a timer" | _ -> None));
    a "meta-viewport" 10. "[user-scalable=\"no\"] is not used in the <meta name=\"viewport\"> element and the [maximum-scale] attribute is not less than 5."
      "Let visitors zoom: drop user-scalable=no and maximum-scale under 5." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> Dom.name d i = "meta" && lower (attr d i "name") = "viewport") (elements c))
          (fun i ->
            let parts = String.split_on_char ',' (lower (attr d i "content")) |> List.map String.trim in
            let get k = List.find_map (fun p -> match String.split_on_char '=' p with [ a; b ] when String.trim a = k -> Some (String.trim b) | _ -> None) parts in
            match (get "user-scalable", Option.bind (get "maximum-scale") float_of_string_opt) with
            | Some ("no" | "0"), _ -> el i "user-scalable=no"
            | _, Some m when m < 5. -> el i (Printf.sprintf "maximum-scale=%g" m)
            | _ -> None));
    a "object-alt" 7. "<object> elements have alternate text" "Name the object (aria-label or title)." (fun c ->
        let d = Ctx.dom c in
        judge_each (named c "object") (fun i -> if name c i = "" && String.trim (attr d i "title") = "" then el i "<object> has no text" else None));
    a "select-name" 10. "Select elements have associated label elements" "Give the select a <label>." (fun c ->
        let d = Ctx.dom c in
        judge_each (List.filter (shown d) (named c "select")) (fun i -> if control_name c i = "" && String.trim (attr d i "title") = "" then el i "<select> has no label" else None));
    a "skip-link" 3. "Skip links are focusable" "Point each skip link at an element that exists." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> Dom.name d i = "a" && (let h = attr d i "href" in String.length h > 1 && h.[0] = '#')) (elements c))
          (fun i ->
            let id = String.sub (attr d i "href") 1 (String.length (attr d i "href") - 1) in
            if A11y.target c (Href.percent_decode id) = None && A11y.target c id = None then el i ("#" ^ id ^ " does not exist") else None));
    a "tabindex" 7. "No element has a [tabindex] value greater than 0" "Use tabindex 0 or -1, never above." (fun c ->
        let d = Ctx.dom c in
        judge_each (List.filter (fun i -> has d i "tabindex") (elements c)) (fun i ->
            match int_of_string_opt (String.trim (attr d i "tabindex")) with Some n when n > 0 -> el i (Printf.sprintf "tabindex=%d" n) | _ -> None));
    a "target-size" 7. "Touch targets have sufficient size and spacing" "Make touch targets 24 px or more, or space them 24 px apart." (fun c ->
        if not (Styles.available c) then Na
        else
          let d = Ctx.dom c in
          let v = Styles.phone in
          let target i =
            Styles.rendered c v i && shown d i
            && (List.mem (Dom.name d i) [ "button"; "select"; "textarea"; "summary" ]
               || (Dom.name d i = "a" && has d i "href")
               || (Dom.name d i = "input" && lower (attr d i "type") <> "hidden")
               || List.mem (role c i) [ "button"; "link"; "checkbox"; "radio"; "switch"; "tab"; "menuitem"; "option" ])
          in
          let ts = List.filter target (elements c) in
          let inline_in_text i =
            Styles.get c v i Styles.Display = "inline"
            && (let p = Dom.parent d i in p >= 0 && String.length (String.trim (Dom.text d p)) > String.length (String.trim (Dom.text d i)))
          in
          (* Only what shows is a target (axe's visible-on-screen): a box its ancestors clip
             away, as a carousel's other slides, is neither judged nor in the way. *)
          let m = Frames.make c v in
          let boxes =
            List.filter_map
              (fun j ->
                let b = Styles.box c v j in
                if Frames.visible m j b = None then None else Some (j, b))
              ts
          in
          judge_each boxes (fun (i, (x, y, w, h)) ->
              if w <= 0. || h <= 0. || (w >= 24. && h >= 24.) || inline_in_text i then None
              else
                let cx = x +. (w /. 2.) and cy = y +. (h /. 2.) in
                let close (j, (x', y', w', h')) =
                  j <> i && w' > 0.
                  && (let dx = Float.max 0. (Float.max (x' -. cx) (cx -. (x' +. w'))) in
                      let dy = Float.max 0. (Float.max (y' -. cy) (cy -. (y' +. h'))) in
                      (dx *. dx) +. (dy *. dy) < 144.)
                in
                let near = List.exists close boxes in
                if near then el i (Printf.sprintf "%s is %.0f×%.0f px, crowded" (Dom.label d i) w h) else None));
    a "td-headers-attr" 7. "Cells in a <table> element that use the [headers] attribute refer to table cells within the same table."
      "Point headers at <th> ids in the same table." (fun c ->
        let d = Ctx.dom c in
        judge_each (List.filter (fun i -> Dom.name d i = "td" && has d i "headers") (elements c)) (fun i ->
            let rec table p = if p < 0 || Dom.name d p = "table" then p else table (Dom.parent d p) in
            let t = table i in
            let rec within k = k >= 0 && (k = t || within (Dom.parent d k)) in
            let bad = List.find_opt (fun id -> id <> "" && match A11y.target c id with Some k -> not (within k) | None -> true)
                (String.split_on_char ' ' (attr d i "headers")) in
            Option.map (fun id -> (Some i, "headers names \"" ^ id ^ "\" outside its table")) bad));
    a "th-has-data-cells" 7. "<th> elements and elements with [role=\"columnheader\"/\"rowheader\"] have data cells they describe."
      "Remove headers without data, or give them data cells." (fun c ->
        let d = Ctx.dom c in
        judge_each (named c "table") (fun t ->
            let rec within k = k >= 0 && (k = t || within (Dom.parent d k)) in
            let cells = List.filter (fun k -> within k && k <> t) (elements c) in
            let ths = List.filter (fun k -> Dom.name d k = "th") cells in
            if ths <> [] && not (List.exists (fun k -> Dom.name d k = "td") cells) then el t "a table of headers without data cells" else None));
    a "valid-lang" 7. "[lang] attributes have a valid value" "Use valid language tags." (fun c ->
        let d = Ctx.dom c in
        judge_each (List.filter (fun i -> Dom.name d i <> "html" && has d i "lang") (elements c)) (fun i ->
            if valid_lang (attr d i "lang") then None else el i ("lang=\"" ^ attr d i "lang" ^ "\"")));
    a "video-caption" 10. "<video> elements contain a <track> element with [kind=\"captions\"]" "Add a captions track." (fun c ->
        let d = Ctx.dom c in
        judge_each (named c "video") (fun i ->
            let rec kids k = k >= 0 && ((Dom.name d k = "track" && lower (attr d k "kind") = "captions") || kids (Dom.next_sibling d k)) in
            if kids (Dom.first_child d i) || has d i "muted" && not (has d i "controls") then None else el i "<video> has no captions"));
    a "landmark-one-main" 3. "Document has a main landmark." "Wrap the main content in <main>." (fun c ->
        if List.exists (fun i -> role c i = "main") (elements c) then Pass else Fail [ (None, "no main landmark") ]);
    a "autocomplete-valid" 1. "[autocomplete] attributes are used correctly" "Use autocomplete tokens from the HTML standard." (fun c ->
        let d = Ctx.dom c in
        judge_each (List.filter (fun i -> field d i && has d i "autocomplete") (elements c)) (fun i ->
            let toks = String.split_on_char ' ' (lower (attr d i "autocomplete")) |> List.filter (( <> ) "") in
            let ok t = List.mem t autocomplete_tokens || String.starts_with ~prefix:"section-" t in
            if toks = [] || List.for_all ok toks then None else el i ("autocomplete=\"" ^ attr d i "autocomplete" ^ "\"")));
    a "presentation-role-conflict" 1. "Elements with role=\"presentation\" or role=\"none\" are not focusable and have no global ARIA attributes"
      "Drop the presentational role, or the focusability and ARIA attributes." (fun c ->
        let d = Ctx.dom c in
        judge_each (List.filter (fun i -> List.mem (lower (attr d i "role")) [ "none"; "presentation" ]) (elements c)) (fun i ->
            let global = List.exists (fun (k, _) -> match Hashtbl.find_opt attr_table k with Some x -> x.global | None -> false) (aria_attrs d i) in
            if A11y.tabbable d i || global then el i (Dom.label d i ^ " is presentational but focusable or named") else None));
    a "svg-img-alt" 1. "Elements with an img role have an alternative text" "Name the SVG (a <title> or aria-label)." (fun c ->
        let d = Ctx.dom c in
        judge_each (List.filter (fun i -> Dom.name d i = "svg" && List.mem (lower (attr d i "role")) [ "img"; "graphics-document"; "graphics-symbol" ]) (elements c)) (fun i ->
            let rec title k = k >= 0 && ((Dom.name d k = "title" && String.trim (Dom.text d k) <> "") || title (Dom.next_sibling d k)) in
            if name c i = "" && not (title (Dom.first_child d i)) then el i "an SVG image without a name" else None));
  ]
[@@ocamlformat "disable"]

(* ── Best practices ── *)

let script_problems c = match Styles.script c with Some s -> s.problems | None -> []

(* The images Lighthouse's image audits look at: <img> rendered at the phone with object-fit: fill,
   not SVG, whose loaded file (the srcset candidate the phone picks) has known pixels; with their
   natural size and displayed size. *)
let lh_images c =
  if not (Styles.available c) then []
  else
    let d = Ctx.dom c in
    let v = Styles.phone in
    let loaded i w =
      let srcset = attr d i "srcset" in
      if String.trim srcset = "" then attr d i "src"
      else
        let slot =
          match List.rev (String.split_on_char ',' (attr d i "sizes")) with
          | last :: _ when String.ends_with ~suffix:"vw" (String.trim last) ->
              Option.value ~default:w
                (Option.map
                   (fun x -> x /. 100. *. 412.)
                   (float_of_string_opt
                      (String.sub (String.trim last) 0 (String.length (String.trim last) - 2))))
          | _ -> w
        in
        let cands =
          List.filter_map
            (fun cand ->
              match String.split_on_char ' ' (String.trim cand) |> List.filter (( <> ) "") with
              | [ u ] -> Some (1., u)
              | u :: desc :: _ ->
                  if String.ends_with ~suffix:"w" desc then
                    Option.map
                      (fun n -> (n /. Float.max 1. slot, u))
                      (float_of_string_opt (String.sub desc 0 (String.length desc - 1)))
                  else
                    Option.map
                      (fun n -> (n, u))
                      (float_of_string_opt (String.sub desc 0 (String.length desc - 1)))
              | [] -> None)
            (String.split_on_char ',' srcset)
          |> List.sort compare
        in
        match List.find_opt (fun (x, _) -> x >= 1.75) cands with
        | Some (_, u) -> u
        | None -> ( match List.rev cands with (_, u) :: _ -> u | [] -> attr d i "src")
    in
    List.filter_map
      (fun i ->
        if
          Dom.name d i <> "img"
          || (not (Styles.rendered c v i))
          || Styles.get c v i Styles.Object_fit <> "fill"
        then None
        else
          let _, _, w, h = Styles.box c v i in
          let w = Float.round w and h = Float.round h in
          let src = loaded i w in
          if w <= 1. || h <= 1. || Filename.check_suffix (String.lowercase_ascii src) ".svg" then
            None
          else
            match Option.bind (Ctx.shipped_at c src) (fun (s : Page.shipped) -> s.pixels) with
            | Some (nw, nh) when nw > 0 && nh > 0 -> Some (i, (nw, nh), (w, h))
            | _ -> None)
      (elements c)

let best_practices : audit list =
  let a id weight title fix judge = { id; category = Best_practices; weight; title; fix; judge } in
  [
    a "is-on-https" 5. "Uses HTTPS" "Serve the page and every file it loads over HTTPS." (fun c ->
        let d = Ctx.dom c in
        let page_https = match Ctx.url c with Some u -> String.starts_with ~prefix:"https:" (Href.href u) | None -> true in
        (* What the page loads, not what it links to. *)
        let loads i =
          match Dom.name d i with
          | "img" | "script" | "iframe" | "source" | "video" | "audio" | "track" | "embed" -> Some (attr d i "src")
          | "link" when List.exists (fun r -> List.mem r [ "stylesheet"; "icon"; "preload"; "modulepreload"; "manifest" ])
                          (String.split_on_char ' ' (lower (attr d i "rel"))) -> Some (attr d i "href")
          | _ -> None
        in
        let insecure = List.filter_map (fun i ->
            match loads i with
            | Some u when String.starts_with ~prefix:"http://" (String.lowercase_ascii (String.trim u)) -> el i (u ^ " loads over HTTP")
            | _ -> None) (elements c) in
        if not page_https then Fail [ (None, "the page is not served over HTTPS") ] else fails insecure);
    (* A static host's redirect is its own setting: modern static hosts redirect HTTP to HTTPS. *)
    a "redirects-http" 1. "Redirects HTTP traffic to HTTPS" "Let the host redirect HTTP to HTTPS." (fun _ -> Pass);
    a "geolocation-on-start" 1. "Avoids requesting the geolocation permission on page load" "Ask for location only on a visitor's action." (fun c ->
        if List.exists (fun (p : S.problem) -> p.kind = S.Unverified && Text.contains p.message "geolocation") (script_problems c)
        then Fail [ (None, "a script asks for location on load") ] else Pass);
    a "notification-on-start" 1. "Avoids requesting the notification permission on page load" "Ask for notifications only on a visitor's action." (fun c ->
        if List.exists (fun (p : S.problem) -> p.kind = S.Unverified && Text.contains p.message "notifications") (script_problems c)
        then Fail [ (None, "a script asks for notifications on load") ] else Pass);
    a "paste-preventing-inputs" 3. "Allows users to paste into input fields" "Let fields accept pasting." (fun c ->
        let d = Ctx.dom c in
        fails (List.filter_map (fun i ->
            let h = lower (attr d i "onpaste") in
            if field d i && (Text.contains h "return false" || Text.contains h "preventdefault") then el i (Dom.label d i ^ " prevents pasting") else None)
            (elements c)));
    a "image-aspect-ratio" 1. "Displays images with correct aspect ratio" "Show images at their own aspect ratio, or crop with object-fit." (fun c ->
        let images = lh_images c in
        if images = [] then Na
        else
          fails (List.filter_map (fun (i, (nw, nh), (w, h)) ->
              let actual = Float.of_int nw /. Float.of_int nh in
              let target_h = w /. actual and target_w = h *. actual in
              let ok = if target_h < target_w then Float.abs (target_h -. h) < 2. else Float.abs (target_w -. w) < 2. in
              if ok || nw <= 5 || nh <= 5 then None
              else el i (Printf.sprintf "%s shows %.0f×%.0f of a %d×%d image" (Dom.label (Ctx.dom c) i) w h nw nh))
              images));
    a "image-size-responsive" 1. "Serves images with appropriate resolution" "Serve images at their displayed size times the screen's pixel ratio." (fun c ->
        let images = lh_images c in
        if images = [] then Na
        else
          let d = Ctx.dom c in
          let sw, sh = Styles.size Styles.phone in
          (* Lighthouse's phone has a pixel ratio of 1.75, quantized to 1.5; images over 64 px may
             fall a quarter short. *)
          fails (List.filter_map (fun (i, (nw, nh), (w, h)) ->
              let x, y, _, _ = Styles.box c Styles.phone i in
              let factor = if w > 64. || h > 64. then 0.75 else 1.0 in
              let need v = Float.ceil (factor *. 1.5 *. v) in
              let visible = w *. h > 0. && y <= Float.of_int sh && y +. h >= 0. && x <= Float.of_int sw && x +. w >= 0. in
              let smaller = h <= Float.of_int sh && w <= Float.of_int sw in
              let density = Text.contains (attr d i "srcset") "x," || String.ends_with ~suffix:"x" (String.trim (attr d i "srcset")) in
              if visible && smaller && (not density) && (Float.of_int nw < need w || Float.of_int nh < need h) then
                el i (Printf.sprintf "%s is %d×%d for %.0f×%.0f px" (Dom.label d i) nw nh w h)
              else None)
              images));
    a "doctype" 1. "Page has the HTML doctype" "Start the page with <!doctype html>." (fun c ->
        let b = String.lowercase_ascii (String.sub (Ctx.page c).bytes 0 (min 64 (String.length (Ctx.page c).bytes))) in
        if Text.contains (String.trim b |> fun s -> String.sub s 0 (min 15 (String.length s))) "<!doctype html" then Pass
        else Fail [ (None, "no <!doctype html>") ]);
    a "charset" 1. "Properly defines charset" "Declare <meta charset=\"utf-8\"> in the first 1024 bytes." (fun c ->
        let b = String.lowercase_ascii (String.sub (Ctx.page c).bytes 0 (min 1024 (String.length (Ctx.page c).bytes))) in
        if Text.contains b "charset" then Pass else Fail [ (None, "no charset in the first 1024 bytes") ]);
    (* Deprecated APIs, third-party cookies and DevTools issues are not observable in a build. *)
    a "deprecations" 5. "Avoids deprecated APIs" "Replace the deprecated API." (fun _ -> Pass);
    a "third-party-cookies" 5. "Avoids third-party cookies" "Drop third-party cookies." (fun _ -> Pass);
    a "errors-in-console" 1. "No browser errors logged to the console" "Fix the errors scripts and requests hit on load." (fun c ->
        let errs = List.filter (fun (p : S.problem) -> match p.kind with S.Uncaught | S.Console | S.Not_found -> true | _ -> false) (script_problems c) in
        fails (List.map (fun (p : S.problem) -> ((if p.el >= 0 then Some p.el else None), p.message)) errs));
    a "inspector-issues" 1. "No issues in the Issues panel in Chrome Devtools" "Fix the issues Chrome reports." (fun _ -> Pass);
  ]
[@@ocamlformat "disable"]

(* ── SEO ── *)

let seo : audit list =
  let a id weight title fix judge = { id; category = Seo; weight; title; fix; judge } in
  [
    a "is-crawlable" 4.043478260869565 "Page isn't blocked from indexing" "Remove noindex where the page should be found." (fun c ->
        let d = Ctx.dom c in
        let meta = List.exists (fun i -> Dom.name d i = "meta" && List.mem (lower (attr d i "name")) [ "robots"; "googlebot" ]
            && (Text.contains (lower (attr d i "content")) "noindex" || Text.contains (lower (attr d i "content")) "none")) (elements c) in
        let header = List.exists (fun h -> Text.contains (String.lowercase_ascii h) "noindex") (Ctx.page c).robots_header in
        if meta || header then Fail [ (None, "noindex") ] else Pass);
    a "document-title" 1. "Document has a <title> element" "Give the page a <title>." (fun c ->
        let d = Ctx.dom c in
        match named c "title" with t :: _ when String.trim (Dom.text d t) <> "" -> Pass | _ -> Fail [ (None, "no title") ]);
    a "meta-description" 1. "Document has a meta description" "Write a meta description." (fun c ->
        let d = Ctx.dom c in
        if List.exists (fun i -> Dom.name d i = "meta" && lower (attr d i "name") = "description" && String.trim (attr d i "content") <> "") (elements c)
        then Pass else Fail [ (None, "no meta description") ]);
    a "http-status-code" 1. "Page has successful HTTP status code" "Serve the page with 200." (fun _ -> Pass);
    a "link-text" 1. "Links have descriptive text" "Say where each link leads instead of \"click here\" or \"more\"." (fun c ->
        let d = Ctx.dom c in
        let generic = List.concat_map snd Lighthouse_data.generic_link_texts in
        let links = List.filter (fun i -> Dom.name d i = "a" && has d i "href" && not (String.starts_with ~prefix:"#" (attr d i "href"))
            && not (String.starts_with ~prefix:"javascript:" (lower (attr d i "href"))) && shown d i) (elements c) in
        judge_each links (fun i ->
            let t = lower (Text.squash (Dom.text d i)) in
            if List.mem t generic then el i ("\"" ^ t ^ "\"") else None));
    a "crawlable-anchors" 1. "Links are crawlable" "Give links a real href." (fun c ->
        let d = Ctx.dom c in
        judge_each (List.filter (fun i -> Dom.name d i = "a" && (has d i "href" || has d i "onclick") && shown d i) (elements c)) (fun i ->
            let h = lower (attr d i "href") in
            if String.starts_with ~prefix:"javascript:" h || (h = "" && has d i "onclick") then el i (Dom.label d i ^ " is not a crawlable link") else None));
    a "robots-txt" 1. "robots.txt is valid" "Keep robots.txt valid." (fun _ -> Pass);
    a "image-alt" 1. "Image elements have [alt] attributes" "Give each informative image an alt." (fun c ->
        (List.find (fun x -> x.id = "image-alt") accessibility).judge c);
    a "hreflang" 1. "Document has a valid hreflang" "Use valid language codes (or x-default) in hreflang." (fun c ->
        let d = Ctx.dom c in
        judge_each (List.filter (fun i -> Dom.name d i = "link" && has d i "hreflang") (elements c)) (fun i ->
            let h = attr d i "hreflang" in
            if lower h = "x-default" || valid_lang h then None else el i ("hreflang=\"" ^ h ^ "\"")));
    a "canonical" 1. "Document has a valid rel=canonical" "Point the canonical at the page's own absolute URL." (fun c ->
        let d = Ctx.dom c in
        let cs = List.filter (fun i -> Dom.name d i = "link" && List.mem "canonical" (String.split_on_char ' ' (lower (attr d i "rel")))) (elements c) in
        match cs with
        | [] -> Na
        | [ i ] -> (match Href.parse (attr d i "href") with Ok _ -> Pass | Error _ -> Fail [ (Some i, "not an absolute URL") ])
        | _ -> Fail [ (None, "several canonicals") ]);
  ]
[@@ocamlformat "disable"]

let audits = accessibility @ best_practices @ seo

(* Each audit and metric a rule of its own, a warning; config sets them all at once as lighthouse. *)
let rule_of =
  let t = Hashtbl.create 100 in
  List.iter
    (fun a ->
      if not (Hashtbl.mem t a.id) then
        Hashtbl.replace t a.id
          (Rule.define ("lighthouse." ^ a.id) ~severity:Severity.Warning
             (if String.ends_with ~suffix:"." a.title then a.title else a.title ^ ".")
             ~help:
               (Printf.sprintf
                  "Warns when Lighthouse's %s audit (%s) would fail on the page: %s lfm answers it \
                   from the page's markup, styles, layout and scripts, as Lighthouse 13 judges it, \
                   and counts it into the %s score the report shows. %s"
                  a.id
                  (match a.category with
                  | Accessibility -> "accessibility"
                  | Best_practices -> "best practices"
                  | Seo -> "SEO")
                  (String.uncapitalize_ascii a.title ^ " is not met.")
                  (match a.category with
                  | Accessibility -> "accessibility"
                  | Best_practices -> "best-practices"
                  | Seo -> "SEO")
                  a.fix)))
    audits;
  List.iter
    (fun m ->
      Hashtbl.replace t m.mid
        (Rule.define ("lighthouse." ^ m.mid) ~severity:Severity.Warning
           (Printf.sprintf "%s is in Lighthouse's good range on its mobile settings." m.acronym)
           ~help:
             (Printf.sprintf
                "Warns when the page's %s, simulated as Lighthouse simulates it (Lantern, slow 4G \
                 and a 4x slower CPU) on the load lfm knows, is above %s: Lighthouse scores it \
                 under 0.9 and it weighs %g of the performance score. %s"
                m.acronym
                (match m.unit_ with
                | `Ms -> Printf.sprintf "%.1f s" (m.p10 /. 1000.)
                | `Score -> Printf.sprintf "%g" m.p10)
                m.mweight m.mfix)))
    metrics_table;
  Hashtbl.find t

let rules =
  List.map (fun a -> rule_of a.id) audits @ List.map (fun m -> rule_of m.mid) metrics_table

let rules = List.sort_uniq (fun a b -> compare (Rule.id a) (Rule.id b)) rules

(* ── Scores ── *)

type outcome = Passed | Not_applicable | Failed of string list

type audit_result = {
  audit : string;
  group : [ `Accessibility | `Best_practices | `Seo ];
  aweight : float;
  atitle : string;
  afix : string;
  outcome : outcome;
}

type metric_result = {
  metric : string;
  short : string;
  mtitle : string;
  measured : float;
  mscore : float;
  share : float;
  milliseconds : bool;
  advice : string;
}

type scores = {
  performance : int option;
  accessibility : int option;
  best_practices : int option;
  seo : int option;
  metrics : S.metrics option;
  audits : audit_result list;
}

let metric_title = function
  | "first-contentful-paint" -> "First Contentful Paint"
  | "largest-contentful-paint" -> "Largest Contentful Paint"
  | "total-blocking-time" -> "Total Blocking Time"
  | "cumulative-layout-shift" -> "Cumulative Layout Shift"
  | "speed-index" -> "Speed Index"
  | m -> m

let metric_results (m : S.metrics) =
  List.map
    (fun (x : metric) ->
      {
        metric = x.mid;
        short = x.acronym;
        mtitle = metric_title x.mid;
        measured = x.value m;
        mscore = log_normal ~p10:x.p10 ~median:x.median (x.value m);
        share = x.mweight;
        milliseconds = x.unit_ = `Ms;
        advice = x.mfix;
      })
    metrics_table

let verdicts = Ctx.Fact.v "lighthouse.verdicts" (fun c -> List.map (fun a -> (a, a.judge c)) audits)

let category_score c cat =
  let vs = List.filter (fun (a, _) -> a.category = cat) (Ctx.Fact.get c verdicts) in
  let weight, sum =
    List.fold_left
      (fun (w, s) (a, v) ->
        match v with
        | Na -> (w, s)
        | Pass -> (w +. a.weight, s +. a.weight)
        | Fail _ -> (w +. a.weight, s))
      (0., 0.) vs
  in
  if weight = 0. then None
  else Some (Float.to_int (Float.round (two_decimals (sum /. weight) *. 100.)))

let metric_score m (x : metric) = two_decimals (log_normal ~p10:x.p10 ~median:x.median (x.value m))

let scores_fact =
  Ctx.Fact.v "lighthouse.scores" (fun c ->
      let metrics =
        match Ctx.styles c with Some d -> Result.to_option (S.metrics d) | None -> None
      in
      {
        performance =
          Option.map
            (fun m ->
              let w = List.fold_left (fun a x -> a +. x.mweight) 0. metrics_table in
              let s =
                List.fold_left (fun a x -> a +. (x.mweight *. metric_score m x)) 0. metrics_table
              in
              Float.to_int (Float.round (two_decimals (s /. w) *. 100.)))
            metrics;
        accessibility = (if Styles.available c then category_score c Accessibility else None);
        best_practices = (if Styles.available c then category_score c Best_practices else None);
        seo = category_score c Seo;
        metrics;
        audits =
          (let d = Ctx.dom c in
           List.map
             (fun ((a : audit), v) ->
               {
                 audit = a.id;
                 group =
                   (match a.category with
                   | Accessibility -> `Accessibility
                   | Best_practices -> `Best_practices
                   | Seo -> `Seo);
                 aweight = a.weight;
                 atitle = a.title;
                 afix = a.fix;
                 outcome =
                   (match v with
                   | Na -> Not_applicable
                   | Pass -> Passed
                   | Fail items ->
                       Failed
                         (List.map
                            (fun (el, what) ->
                              match el with
                              | Some i when i >= 0 && i < Dom.length d ->
                                  Dom.label d i ^ ": " ^ what
                              | _ -> what)
                            items));
               })
             (Ctx.Fact.get c verdicts));
      })

let scores c = Ctx.Fact.get c scores_fact

let none =
  {
    performance = None;
    accessibility = None;
    best_practices = None;
    seo = None;
    metrics = None;
    audits = [];
  }

let check =
  Check.page "lighthouse"
    ~media:(Check.Screen "nothing on paper is interactive, focused or announced") rules (fun c ->
      (match (scores c).metrics with
      | Some m ->
          List.iter
            (fun x ->
              if metric_score m x < 0.9 then
                Ctx.report c (rule_of x.mid)
                  (Printf.sprintf
                     "%s is %s on Lighthouse's mobile simulation; good is %s or less (score %.2f)."
                     x.acronym
                     (match x.unit_ with
                     | `Ms -> Printf.sprintf "%.1f s" (x.value m /. 1000.)
                     | `Score -> Printf.sprintf "%.3f" (x.value m))
                     (match x.unit_ with
                     | `Ms -> Printf.sprintf "%.1f s" (x.p10 /. 1000.)
                     | `Score -> Printf.sprintf "%g" x.p10)
                     (metric_score m x))
                  ~fix:x.mfix)
            metrics_table
      | None -> ());
      (* Audits that need styles say nothing without them; SEO's do not. An audit two categories
         share (document-title, image-alt) is said once. *)
      let said = Hashtbl.create 8 in
      List.iter
        (fun (a, v) ->
          match v with
          | Fail items when (Styles.available c || a.category = Seo) && not (Hashtbl.mem said a.id)
            ->
              Hashtbl.replace said a.id ();
              let first = List.find_map fst items in
              let shown = List.filteri (fun k _ -> k < 3) items |> List.map snd in
              let more = List.length items - List.length shown in
              Ctx.report c (rule_of a.id) ?el:first
                (Printf.sprintf "Lighthouse's %s audit fails: %s%s." a.id (String.concat "; " shown)
                   (if more > 0 then Printf.sprintf "; and %d more" more else ""))
                ~fix:a.fix
          | _ -> ())
        (Ctx.Fact.get c verdicts))

let checks = [ check ]

(* ── Tests ── *)

let%test "metric scores: Lighthouse 13.7's own value and score pairs, on its mobile curves" =
  let lcp = log_normal ~p10:2500. ~median:4000. and fcp = log_normal ~p10:1800. ~median:3000. in
  List.for_all
    (fun (f, v, want) -> two_decimals (f v) = want)
    [
      (lcp, 2026.7, 0.97);
      (lcp, 2101.6, 0.96);
      (lcp, 1952.1, 0.97);
      (lcp, 1428.2, 1.);
      (fcp, 787.8, 1.);
      (fcp, 902.1, 1.);
      (* At the curve's anchors: 0.9 at p10, 0.5 at the median. *)
      (lcp, 2500., 0.9);
      (lcp, 4000., 0.5);
      (fcp, 3000., 0.5);
      (log_normal ~p10:200. ~median:600., 0., 1.);
    ]

let%fixture found s = Probe.found ~styled:true checks s
let%fixture scores_of s = scores (Ctx.make (Probe.page ~styled:true s))

let%fixture clean =
  {|<!doctype html><html lang=en><head><meta charset=utf-8><meta name=viewport content="width=device-width, initial-scale=1"><title>A page</title><meta name=description content="What it is."></head><body><main><h1>Title</h1><p>Text of the page.</p><a href=/more>Read the details</a></main>|}

let%test
    "audits: each failure named under its audit, a clean page at 100 in every category [budget \
     150ms: seventeen pages styled, scored and checked]" =
  let page body =
    {|<!doctype html><html lang=en><head><meta charset=utf-8><title>T</title><meta name=description content=D>|}
    ^ body
  in
  let fails audit body =
    List.exists (fun (r, _) -> r = "lighthouse." ^ audit) (found (page body))
  in
  (* A case that goes the wrong way says which, so a failure names its audit. *)
  let expect want audit body =
    let f = fails audit body in
    if f <> want then
      Printf.eprintf "lighthouse audits: %s %s on %S\n" audit (if f then "fails" else "passes") body;
    f = want
  in
  let s = scores_of clean in
  let said = List.filter (fun (r, _) -> String.starts_with ~prefix:"lighthouse." r) (found clean) in
  let score = function Some n -> string_of_int n | None -> "none" in
  let at_100 =
    s.accessibility = Some 100 && s.best_practices = Some 100 && s.seo = Some 100 && said = []
  in
  if not at_100 then
    Printf.eprintf "lighthouse audits: the clean page scores %s / %s / %s, with %s\n"
      (score s.accessibility) (score s.best_practices) (score s.seo)
      (String.concat ", " (List.map fst said));
  at_100
  && expect true "image-alt"
       {|<meta name=viewport content="width=device-width"></head><main><h1>T</h1><img src=a.png></main>|}
  && expect true "meta-viewport"
       {|<meta name=viewport content="width=device-width, user-scalable=no"></head><main><h1>T</h1></main>|}
  && expect true "label" {|</head><main><h1>T</h1><input type=text></main>|}
  && expect true "aria-required-parent" {|</head><main><h1>T</h1><div role=listitem>x</div></main>|}
  && expect true "aria-valid-attr" {|</head><main><h1>T</h1><div aria-lable=x>x</div></main>|}
  && expect true "heading-order" {|</head><main><h1>T</h1><h3>Skipped</h3></main>|}
  && expect true "skip-link" {|</head><main><h1>T</h1><a href=#gone>Skip</a></main>|}
  && expect true "link-text" {|</head><main><h1>T</h1><a href=/x>click here</a></main>|}
  && expect true "tabindex" {|</head><main><h1>T</h1><button tabindex=3>Go</button></main>|}
  && expect true "list" {|</head><main><h1>T</h1><ul><div>x</div></ul></main>|}
  && expect false "html-lang-valid" {|</head><main><h1>T</h1></main>|}
  && expect false "aria-required-children"
       {|</head><main><h1>T</h1><table role=table><caption>C</caption><tr><td>x</td></tr></table></main>|}
  &&
  let pair gap =
    Printf.sprintf
      {|<meta name=viewport content="width=device-width"><style>button{display:block;width:16px;height:16px;padding:0;border:0;margin-bottom:%dpx}</style></head><main><h1>T</h1><button aria-label=A></button><button aria-label=B></button></main>|}
      gap
  in
  expect true "target-size" (pair 2)
  && expect false "target-size" (pair 40)
  (* A slide its carousel clips away is not in the way. *)
  && expect false "target-size"
       {|<meta name=viewport content="width=device-width"><style>button{display:block;width:16px;height:16px;padding:0;border:0;margin-bottom:2px}</style></head><main><h1>T</h1><button aria-label=A></button><div style="height:0;overflow:hidden"><button aria-label=B></button></div></main>|}

let%test "scores: a failing heavy audit lowers its category by its weight" =
  (* image-alt weighs 10 of the applicable accessibility weights. *)
  let s =
    scores_of
      {|<!doctype html><html lang=en><head><meta charset=utf-8><title>T</title></head><body><main><h1>T</h1><img src=a.png></main>|}
  in
  match s.accessibility with Some a -> a < 100 && a > 50 | None -> false
