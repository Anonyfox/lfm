(* What is wrong with a template's values, found before rendering by the checker or while rendering:
   one wording and one fix for each, so the two never drift apart. Kinds of values are named as
   Value.describe names them. *)

type t =
  | Unbound of { name : string; asset : bool }
  | Not_set of { path : string option; parent : string option; field : string; keys : string list }
  | Null_field of { parent : string option; field : string }
  | Not_a_map of { parent : string option; kind : string; field : string }
  | Index_list of string
  | Index_map of string
  | Not_indexable of string
  | Cannot_slice of string
  | Cannot_negate of string
  | Concat_types of string * string
  | Plus_strings
  | Arithmetic of string * string
  | Filter_needs of { filter : string; what : string; kind : string }
  | Filter_string of { filter : string; kind : string }
  | Join_unprintable of string
  | Item_without of string
  | No_component of string
  | Needs_call_block of string
  | No_slot of string
  | Unprintable of { kind : string; fields : string list }
  | Unprintable_in of { kind : string; where : string; fields : string list }
  | Markup_in_script
  | Map_loop
  | Loop_needs_list of string

let holder parent = Option.value ~default:"the value" parent

let describe = function
  | Unbound { name; asset } ->
      ( Tmpl_rules.bindings,
        Printf.sprintf "%s is not defined here." name,
        if asset then
          "A component's CSS and JS see only site. Pass per-call values through its HTML, such as \
           style=\"--accent: {{ accent }}\", and read var(--accent)."
        else if name = "page" then
          "Components see only their inputs and site: pass the value as an input, \
           card(title=page.title)."
        else "Use page or site, a loop variable, or a name set with {% set %}." )
  | Not_set { path; parent; field; keys } -> (
      let q = Lfm_base.Text.quote field in
      let guard =
        match path with
        | Some p -> Printf.sprintf ", or guard it with {%% if %s is defined %%}" p
        | None -> ""
      in
      ( Tmpl_rules.bindings,
        (match path with
        | Some p -> p ^ " is not set."
        | None -> Printf.sprintf "The value has no field %s." field),
        match (Lfm_base.Fuzzy.closest field keys, parent) with
        | Some k, Some p ->
            Printf.sprintf "Did you mean %s.%s? Otherwise add %s to the config%s." p k q guard
        | Some k, None -> Printf.sprintf "Did you mean the field %s? Otherwise add %s%s." k q guard
        | None, _ when keys = [] ->
            Printf.sprintf "%s has no fields; add %s to the config%s." (holder parent) q guard
        | None, _ ->
            Printf.sprintf "%s has %s. Add %s to the config%s." (holder parent)
              (String.concat ", " (List.filteri (fun i _ -> i < 8) keys))
              q guard ))
  | Null_field { parent; field } ->
      ( Tmpl_rules.bindings,
        Printf.sprintf "%s is null, so it has no field %s." (holder parent) field,
        match parent with
        | Some p ->
            Printf.sprintf "Guard it with {%% if %s %%}, or give it a value in the config." p
        | None -> "Give it a value in the config." )
  | Not_a_map { parent; kind; field } ->
      ( Tmpl_rules.render,
        Printf.sprintf "%s is %s, which has no field %s."
          (String.capitalize_ascii (holder parent))
          kind field,
        "Read fields of maps only." )
  | Index_list k ->
      ( Tmpl_rules.render,
        Printf.sprintf "A list is indexed with integers, not %s." k,
        "Index lists with numbers, maps with strings." )
  | Index_map k ->
      ( Tmpl_rules.render,
        Printf.sprintf "A map is indexed with strings, not %s." k,
        "Index lists with numbers, maps with strings." )
  | Not_indexable k ->
      ( Tmpl_rules.render,
        Printf.sprintf "%s cannot be indexed." (String.capitalize_ascii k),
        "Index lists with numbers, maps with strings." )
  | Cannot_slice k -> (Tmpl_rules.render, "Cannot slice " ^ k ^ ".", "Slice lists or strings.")
  | Cannot_negate k -> (Tmpl_rules.render, "Cannot negate " ^ k ^ ".", "Use a number.")
  | Concat_types (a, b) ->
      ( Tmpl_rules.render,
        Printf.sprintf "~ joins text and numbers, not %s and %s." a b,
        "Join a field of it, or loop over it." )
  | Plus_strings -> (Tmpl_rules.render, "+ does not join strings.", "Use ~ to join strings.")
  | Arithmetic (a, b) ->
      ( Tmpl_rules.render,
        Printf.sprintf "Arithmetic needs numbers, not %s and %s." a b,
        "Use numbers from config." )
  | Filter_needs { filter; what; kind } ->
      ( Tmpl_rules.render,
        Printf.sprintf "%s needs %s, not %s." filter what kind,
        "Check the value's type in config." )
  | Filter_string { filter; kind } ->
      ( Tmpl_rules.render,
        Printf.sprintf "%s takes a string here, not %s." filter kind,
        "Write " ^ Ast.filter_usage filter ^ "." )
  | Join_unprintable k ->
      (Tmpl_rules.render, "join cannot print " ^ k ^ ".", "Join strings and numbers only.")
  | Item_without a ->
      ( Tmpl_rules.bindings,
        Printf.sprintf "Not every item has %s." a,
        "Give every item the field, or filter the list first." )
  | No_component name ->
      ( Tmpl_rules.bindings,
        Printf.sprintf "No component named %s." name,
        Printf.sprintf "Add _shared/%s/%s.html, or check the name." name name )
  | Needs_call_block name ->
      ( Tmpl_rules.render,
        name ^ " places a slot with caller(), so it is called with {% call %}.",
        Printf.sprintf "Write {%% call %s(…) %%}…{%% endcall %%}." name )
  | No_slot name ->
      ( Tmpl_rules.render,
        name ^ " has no slot (it never uses caller()).",
        Printf.sprintf "Write {{ %s(…) }} without a body." name )
  | Unprintable { kind; fields } ->
      ( Tmpl_rules.value,
        Printf.sprintf "Printing %s is not allowed: only strings and numbers print." kind,
        match fields with
        | [] -> "Print a field of it, loop over it, or test it in {% if %}."
        | fs -> "Print one of its fields: " ^ String.concat ", " (List.map (( ^ ) ".") fs) ^ "." )
  | Unprintable_in { kind; where; fields } ->
      ( Tmpl_rules.value,
        Printf.sprintf "Printing %s into %s is not allowed: only strings and numbers print." kind
          where,
        match fields with
        | [] -> "Print a field of it."
        | fs -> "Print one of its fields: " ^ String.concat ", " (List.map (( ^ ) ".") fs) ^ "." )
  | Markup_in_script ->
      ( Tmpl_rules.value,
        "A component's HTML cannot go into a script.",
        "Call components in HTML; pass values to the script instead." )
  | Map_loop -> (Tmpl_rules.render, "A map is looped with | items.", "Write for k, v in m | items.")
  | Loop_needs_list k ->
      (Tmpl_rules.render, "for needs a list, not " ^ k ^ ".", "Loop over a list from config.")
