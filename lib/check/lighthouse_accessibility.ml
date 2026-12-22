(* Lighthouse's accessibility category: axe's rules as Lighthouse 13 weighs them, each answered
   by lfm's DOM, cascade and layout facts. *)
open Lfm_base
open Lighthouse_audit

let named_role roles what =
 fun c ->
  let d = Ctx.dom c in
  judge_each
    (List.filter
       (fun i -> shown d i && Strings.mem (role c i) roles && explicit d i <> None)
       (elements c))
    (fun i -> if name c i = "" then el i (Dom.label d i ^ " has no " ^ what) else None)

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

let value_ok c (a : Lighthouse_data.attr) v =
  let v = String.trim v in
  let num s = float_of_string_opt s in
  match a.atype with
  | "boolean" -> Text.one_of (String.lowercase_ascii v) [ "true"; "false" ]
  | "nmtoken" -> Strings.mem (String.lowercase_ascii v) a.values
  | "nmtokens" ->
      let ts = String.split_on_char ' ' (String.lowercase_ascii v) |> List.filter (( <> ) "") in
      (ts = [] && a.allow_empty) || (ts <> [] && List.for_all (fun t -> Strings.mem t a.values) ts)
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

let audits : audit list =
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
        judge_each
          (with_aria c)
          (fun i ->
            let r = role c i in
            let allowed =
              match A11y.role_spec r with
              | Some x -> x.allowed_attrs @ x.required_attrs
              | None -> []
            in
            List.find_map
              (fun (k, _) ->
                match A11y.attr_spec k with
                | Some x when (not x.global) && not (Strings.mem k allowed) ->
                    el i (Printf.sprintf "%s is not allowed on role %s" k (if r = "" then "none" else r))
                | _ -> None)
              (aria_attrs c i)));
    a "aria-command-name" 7. "button, link, and menuitem elements have accessible names"
      "Name each command: visible text, aria-label or aria-labelledby."
      (named_role [ "button"; "link"; "menuitem" ] "accessible name");
    a "aria-conditional-attr" 7. "ARIA attributes are used as specified for the element's role"
      "Keep aria-checked off native checkboxes and radios (their checked state is the truth)." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> has d i "aria-checked") (named c "input"))
          (fun i ->
            if Text.one_of (lower (attr d i "type")) [ "checkbox"; "radio" ] then
              el i "aria-checked on a native checkbox or radio"
            else None));
    a "aria-deprecated-role" 1. "Deprecated ARIA roles were not used" "Use a current role." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> explicit d i <> None) (elements c))
          (fun i ->
            match explicit d i with
            | Some r when (Option.get (A11y.role_spec r)).deprecated -> el i ("the role " ^ r ^ " is deprecated")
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
        judge_each
          (with_aria c)
          (fun i ->
            match A11y.role_spec (role c i) with
            | Some r ->
                List.find_map
                  (fun (k, v) ->
                    if Strings.mem k r.prohibited_attrs && String.trim v <> "" then
                      el i (Printf.sprintf "%s is prohibited on role %s" k r.name)
                    else None)
                  (aria_attrs c i)
            | None -> None));
    a "aria-required-attr" 10. "[role]s have all required [aria-*] attributes" "Add the attributes the role requires." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> explicit d i <> None) (elements c))
          (fun i ->
            let r = Option.get (A11y.role_spec (Option.get (explicit d i))) in
            List.find_map
              (fun k -> if not (has d i k) then el i (Printf.sprintf "role %s needs %s" r.name k) else None)
              r.required_attrs));
    a "aria-required-children" 10. "Elements with an ARIA [role] that require children to contain a specific [role] have all required children"
      "Give the role its required children (a list its listitems, a tablist its tabs)." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter
             (fun i -> match explicit d i with Some r -> (Option.get (A11y.role_spec r)).required_owned <> [] | None -> false)
             (elements c))
          (fun i ->
            let r = Option.get (A11y.role_spec (Option.get (explicit d i))) in
            if lower (attr d i "aria-busy") = "true" then None
            else
              let kids = owned c d i in
              if kids = [] then el i (Printf.sprintf "role %s owns none of %s" r.name (String.concat ", " r.required_owned))
              else
                let fits k =
                  Strings.mem (role c k) r.required_owned
                  || (match A11y.role_spec (role c k) with Some x -> Strings.mem r.name x.required_context | None -> false)
                in
                match List.find_opt (fun k -> not (fits k)) kids with
                | Some k -> el k (Printf.sprintf "%s may not be inside role %s" (Dom.label d k) r.name)
                | None -> None));
    a "aria-required-parent" 10. "[role]s are contained by their required parent element"
      "Put the element inside its required parent role (a listitem in a list, a tab in a tablist)." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter
             (fun i -> match explicit d i with Some r -> (Option.get (A11y.role_spec r)).required_context <> [] | None -> false)
             (elements c))
          (fun i ->
            let r = Option.get (A11y.role_spec (Option.get (explicit d i))) in
            let rec up p =
              if p < 0 then None
              else match role c p with "" | "generic" | "none" | "presentation" -> up (Dom.parent d p) | x -> Some x
            in
            match up (Dom.parent d i) with
            | Some p when Strings.mem p r.required_context -> None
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
        judge_each
          (with_aria c)
          (fun i ->
            List.find_map
              (fun (k, v) ->
                match A11y.attr_spec k with
                | Some x when not (value_ok c x v) -> el i (Printf.sprintf "%s=\"%s\" is not a valid value" k v)
                | _ -> None)
              (aria_attrs c i)));
    a "aria-valid-attr" 10. "[aria-*] attributes are valid and not misspelled" "Correct the ARIA attribute's name." (fun c ->
        judge_each
          (with_aria c)
          (fun i ->
            List.find_map
              (fun (k, _) -> if A11y.attr_spec k <> None then None else el i (k ^ " is not an ARIA attribute"))
              (aria_attrs c i)));
    a "button-name" 10. "Buttons have an accessible name" "Give each button visible text or an aria-label." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> shown d i) (named c "button"))
          (fun i -> if name c i = "" then el i (Dom.label d i ^ " has no name") else None));
    a "bypass" 7. "The page contains a heading, skip link, or landmark region"
      "Give the page a <main>, a heading or a skip link." (fun c ->
        let d = Ctx.dom c in
        let any = List.exists (fun i ->
            Text.one_of (role c i) [ "main"; "heading"; "navigation"; "banner"; "contentinfo"; "region"; "complementary" ]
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
              else if Text.one_of (Dom.name d k) [ "dt"; "dd"; "div"; "script"; "template" ] then kids (Dom.next_sibling d k)
              else el k (Dom.label d k ^ " inside <dl>") in
            kids (Dom.first_child d i)));
    a "dlitem" 7. "Definition list items are wrapped in <dl> elements" "Put <dt> and <dd> inside a <dl>." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> Text.one_of (Dom.name d i) [ "dt"; "dd" ]) (elements c))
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
          (List.filter (fun i -> Text.one_of (Dom.name d i) [ "iframe"; "frame" ] && shown d i) (elements c))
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
            let base = Lfm_base.Lang_tag.primary in
            if base (attr d h "xml:lang") = base (attr d h "lang") then Pass else Fail [ (Some h, "xml:lang and lang differ") ]
        | _ -> Na);
    a "image-alt" 10. "Image elements have [alt] attributes" "Give each informative image an alt; a decorative one alt=\"\"." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> shown d i && not (Text.one_of (role c i) [ "none"; "presentation" ])) (named c "img"))
          (fun i -> if Dom.attr d i "alt" = None && name c i = "" then el i (Dom.label d i ^ " has no alt") else None));
    a "input-button-name" 10. "Input buttons have discernible text" "Give the button a value." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> lower (attr d i "type") = "button" && shown d i) (named c "input"))
          (fun i -> if String.trim (attr d i "value") = "" && name c i = "" then el i (Dom.label d i ^ " has no text") else None));
    a "input-image-alt" 10. "<input type=\"image\"> elements have [alt] text" "Give the image input an alt." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> lower (attr d i "type") = "image") (named c "input"))
          (fun i -> if String.trim (attr d i "alt") = "" && name c i = "" then el i (Dom.label d i ^ " has no alt") else None));
    a "label" 10. "Form elements have associated labels" "Give each field a <label> (or aria-label)." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> field d i && shown d i && not (Text.one_of (role c i) [ "none"; "presentation" ])) (elements c))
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
                 && (let p = Dom.parent d i in p >= 0 && Text.one_of (Dom.name d p) [ "p"; "li"; "td"; "dd" ]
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
          (List.filter (fun i -> has d i "href" && shown d i) (named c "a"))
          (fun i -> if name c i = "" then el i (Dom.label d i ^ " has no name") else None));
    a "list" 7. "Lists contain only <li> elements and script supporting elements (<script> and <template>)."
      "Keep only <li> directly inside <ul> and <ol>." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> Text.one_of (Dom.name d i) [ "ul"; "ol" ] && explicit d i = None) (elements c))
          (fun i ->
            let rec kids k = if k < 0 then None
              else if Text.one_of (Dom.name d k) [ "li"; "script"; "template" ] || Text.one_of (role c k) [ "listitem"; "none"; "presentation" ]
              then kids (Dom.next_sibling d k) else el k (Dom.label d k ^ " inside a list") in
            kids (Dom.first_child d i)));
    a "listitem" 7. "List items (<li>) are contained within <ul>, <ol> or <menu> parent elements"
      "Put <li> inside <ul>, <ol> or <menu>." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> explicit d i = None) (named c "li"))
          (fun i ->
            let p = Dom.parent d i in
            if p >= 0 && (Text.one_of (Dom.name d p) [ "ul"; "ol"; "menu" ] || role c p = "list") then None
            else el i "<li> outside a list"));
    a "meta-refresh" 10. "The document does not use <meta http-equiv=\"refresh\">" "Remove the timed refresh." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> lower (attr d i "http-equiv") = "refresh") (named c "meta"))
          (fun i ->
            let delay = float_of_string_opt (List.hd (String.split_on_char ';' (String.trim (attr d i "content")))) in
            match delay with Some t when t > 0. && t < 72000. -> el i "the page refreshes on a timer" | _ -> None));
    a "meta-viewport" 10. "[user-scalable=\"no\"] is not used in the <meta name=\"viewport\"> element and the [maximum-scale] attribute is not less than 5."
      "Let visitors zoom: drop user-scalable=no and maximum-scale under 5." (fun c ->
        let d = Ctx.dom c in
        judge_each
          (List.filter (fun i -> lower (attr d i "name") = "viewport") (named c "meta"))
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
          (List.filter (fun i -> (let h = attr d i "href" in String.length h > 1 && h.[0] = '#')) (named c "a"))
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
            && (Text.one_of (Dom.name d i) [ "button"; "select"; "textarea"; "summary" ]
               || (Dom.name d i = "a" && has d i "href")
               || (Dom.name d i = "input" && lower (attr d i "type") <> "hidden")
               || Text.one_of (role c i) [ "button"; "link"; "checkbox"; "radio"; "switch"; "tab"; "menuitem"; "option" ])
          in
          let ts = List.filter target (elements c) in
          (* A parent's text is measured once, however many links it holds. *)
          let lengths = Ints.Tbl.create 16 in
          let text_length i =
            match Ints.Tbl.find_opt lengths i with
            | Some n -> n
            | None -> let n = String.length (String.trim (Dom.text d i)) in Ints.Tbl.replace lengths i n; n
          in
          let inline_in_text i =
            Styles.get c v i Styles.Display = "inline"
            && (let p = Dom.parent d i in p >= 0 && text_length p > text_length i)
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
          (* The boxes by the 48 px cells they cover, so a target meets only its neighbours; a box
             over many cells is kept aside and met by every target. *)
          let cell = 48. in
          let grid = Ints.Tbl.create 64 and wide = ref [] in
          List.iter
            (fun ((_, (x, y, w, h)) as b) ->
              if w > 0. then
                let c0 = int_of_float (Float.floor (x /. cell)) and c1 = int_of_float (Float.floor ((x +. w) /. cell))
                and r0 = int_of_float (Float.floor (y /. cell)) and r1 = int_of_float (Float.floor ((y +. h) /. cell)) in
                if (c1 - c0 + 1) * (r1 - r0 + 1) > 64 then wide := b :: !wide
                else
                  for r = r0 to r1 do
                    for c = c0 to c1 do
                      Ints.Tbl.replace grid (Ints.pair c r) (b :: Option.value ~default:[] (Ints.Tbl.find_opt grid (Ints.pair c r)))
                    done
                  done)
            boxes;
          judge_each boxes (fun (i, (x, y, w, h)) ->
              if w <= 0. || h <= 0. || (w >= 24. && h >= 24.) then None
              else
                let cx = x +. (w /. 2.) and cy = y +. (h /. 2.) in
                let close (j, (x', y', w', h')) =
                  j <> i && w' > 0.
                  && (let dx = Float.max 0. (Float.max (x' -. cx) (cx -. (x' +. w'))) in
                      let dy = Float.max 0. (Float.max (y' -. cy) (cy -. (y' +. h'))) in
                      Float.fma dy dy (dx *. dx) < 144.)
                in
                (* Anything within 12 px of the centre is in a cell the square around it touches. *)
                let near =
                  List.exists close !wide
                  ||
                  let c0 = int_of_float (Float.floor ((cx -. 12.) /. cell)) and c1 = int_of_float (Float.floor ((cx +. 12.) /. cell))
                  and r0 = int_of_float (Float.floor ((cy -. 12.) /. cell)) and r1 = int_of_float (Float.floor ((cy +. 12.) /. cell)) in
                  let rec any r c =
                    if r > r1 then false
                    else if c > c1 then any (r + 1) c0
                    else List.exists close (Option.value ~default:[] (Ints.Tbl.find_opt grid (Ints.pair c r))) || any r (c + 1)
                  in
                  any r0 c0
                in
                if near && not (inline_in_text i) then el i (Printf.sprintf "%s is %.0f×%.0f px, crowded" (Dom.label d i) w h) else None));
    a "td-headers-attr" 7. "Cells in a <table> element that use the [headers] attribute refer to table cells within the same table."
      "Point headers at <th> ids in the same table." (fun c ->
        let d = Ctx.dom c in
        judge_each (List.filter (fun i -> has d i "headers") (named c "td")) (fun i ->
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
            let ok t = Strings.mem t autocomplete_tokens || String.starts_with ~prefix:"section-" t in
            if toks = [] || List.for_all ok toks then None else el i ("autocomplete=\"" ^ attr d i "autocomplete" ^ "\"")));
    a "presentation-role-conflict" 1. "Elements with role=\"presentation\" or role=\"none\" are not focusable and have no global ARIA attributes"
      "Drop the presentational role, or the focusability and ARIA attributes." (fun c ->
        let d = Ctx.dom c in
        judge_each (List.filter (fun i -> Text.one_of (lower (attr d i "role")) [ "none"; "presentation" ]) (elements c)) (fun i ->
            let global = List.exists (fun (k, _) -> match A11y.attr_spec k with Some x -> x.global | None -> false) (aria_attrs c i) in
            if A11y.tabbable d i || global then el i (Dom.label d i ^ " is presentational but focusable or named") else None));
    a "svg-img-alt" 1. "Elements with an img role have an alternative text" "Name the SVG (a <title> or aria-label)." (fun c ->
        let d = Ctx.dom c in
        judge_each (List.filter (fun i -> Text.one_of (lower (attr d i "role")) [ "img"; "graphics-document"; "graphics-symbol" ]) (named c "svg")) (fun i ->
            let rec title k = k >= 0 && ((Dom.name d k = "title" && String.trim (Dom.text d k) <> "") || title (Dom.next_sibling d k)) in
            if name c i = "" && not (title (Dom.first_child d i)) then el i "an SVG image without a name" else None));
  ]
[@@ocamlformat "disable"]
