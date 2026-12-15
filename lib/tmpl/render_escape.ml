open Lfm_base
open Render_error
module V = Value

(* A map's keys whose values print, for the fix of printing the map itself. *)
let printable_keys = function
  | V.Map m ->
      List.filter_map
        (fun (k, v) -> match v with V.Str _ | V.Int _ | V.Float _ -> Some k | _ -> None)
        m
  | _ -> []

(* JSON that stays inert wherever lfm prints it (5.5): in HTML no character ends a tag or an
   attribute ("<", ">", "&", "'"); in a script "<" never closes it early and U+2028/9 are not line
   breaks in older JS. "/", "`" and "$" are escaped too, a second fence behind Structure, which keeps
   every value in code: a regex, a single-quoted string or a template literal could not be left
   even if it were wrong. A double-quoted string could ('"' has no other JSON spelling), which is
   why Structure's reading of the code is what keeps values in place. *)
let inert_json ?(embedded = true) s =
  let n = String.length s in
  let b = Buffer.create (n + 8) in
  let rec go i =
    if i < n then
      match s.[i] with
      | '<' ->
          Buffer.add_string b "\\u003c";
          go (i + 1)
      | '>' ->
          Buffer.add_string b "\\u003e";
          go (i + 1)
      | '&' ->
          Buffer.add_string b "\\u0026";
          go (i + 1)
      | '\'' ->
          Buffer.add_string b "\\u0027";
          go (i + 1)
      | '/' when embedded ->
          Buffer.add_string b "\\u002f";
          go (i + 1)
      | '`' when embedded ->
          Buffer.add_string b "\\u0060";
          go (i + 1)
      | '$' when embedded ->
          Buffer.add_string b "\\u0024";
          go (i + 1)
      | '\xe2'
        when embedded
             && i + 2 < n
             && s.[i + 1] = '\x80'
             && (s.[i + 2] = '\xa8' || s.[i + 2] = '\xa9') ->
          Buffer.add_string b (if s.[i + 2] = '\xa8' then "\\u2028" else "\\u2029");
          go (i + 3)
      | c ->
          Buffer.add_char b c;
          go (i + 1)
  in
  go 0;
  Buffer.contents b

(* Whether the value's ( and [ close in order, each within it: an open one would swallow the rest of
   the stylesheet into the declaration (url( with no ")"), a stray closer would end the one around it. *)
let balanced s =
  let n = String.length s in
  let rec go i open_ =
    if i = n then open_ = []
    else
      match (s.[i], open_) with
      | (('(' | '[') as c), _ -> go (i + 1) (c :: open_)
      | ')', '(' :: rest | ']', '[' :: rest -> go (i + 1) rest
      | (')' | ']'), _ -> false
      | _ -> go (i + 1) open_
  in
  go 0 []

(* A printed value's "&" in the text a URL's scheme is read from: it is escaped, so it starts no
   reference, and it is no character a scheme has either. *)
let value_amp = '\000'

(* A value in HTML text: strings are escaped, numbers printed, component HTML spliced. *)
let text_of ~html loc acc = function
  | V.Str s -> (if html then Html.escaped s else Html.source_text s) :: acc
  | V.Markup l -> List.rev_append l acc
  | V.Int i -> Html.escaped (string_of_int i) :: acc
  | V.Float f -> Html.escaped (V.float_text f) :: acc
  | v -> refuse loc (Unprintable { kind = V.kind v; fields = printable_keys v })

(* A value inside an attribute or CSS: the plain text, unescaped. *)
let scalar loc ~where = function
  | V.Str s -> s
  | V.Int i -> string_of_int i
  | V.Float f -> V.float_text f
  | V.Markup _ ->
      fail Tmpl_rules.value loc
        ("A component's HTML cannot go into " ^ where ^ ".")
        "Pass the value itself."
  | v -> refuse loc (Unprintable_in { kind = V.kind v; where; fields = printable_keys v })

let css_check loc s =
  (* A comment opener would swallow the rest of the stylesheet: "/*" and "*/" are refused too, and
     a value starting with "*" or ending with "/", which could make one with the text around it
     (calc(1px /{{ v }}) with v = "*x"). *)
  let n = String.length s in
  if
    (n > 0 && (s.[0] = '*' || s.[n - 1] = '/'))
    || String.exists
         (function
           (* & too, a second fence wherever a character reference could be decoded first; and the
           form feed, which CSS reads as a line break. *)
           | ';' | '{' | '}' | '"' | '\'' | '\\' | '<' | '>' | '\n' | '\r' | '&' | '\012' -> true
           | _ -> false)
         s
    || Lfm_base.Text.contains s "/*" || Lfm_base.Text.contains s "*/"
    || not (balanced s)
  then
    fail Tmpl_rules.render loc
      (Printf.sprintf "The value %s could break out of its CSS declaration." (Lfm_base.Text.quote s))
      "Keep CSS values plain (a colour, a length, a URL path); pass anything else as a custom \
       property's simple value."
  else s

(* Allowed URL schemes in attributes (5.5): relative, #, http(s), mailto, tel. [v] is the value as
   the browser reads it: the author's text as written, where "&" starts a character reference, and
   each printed value unescaped, its "&" marked as [value_amp] (escaping makes it a plain "&"). *)
let url_check loc attr v =
  let shown = String.map (fun c -> if c = value_amp then '&' else c) v in
  let candidates =
    if attr = "srcset" then
      List.map
        (fun c -> match String.split_on_char ' ' (String.trim c) with u :: _ -> u | [] -> "")
        (String.split_on_char ',' v)
    else [ String.trim v ]
  in
  List.iter
    (fun u ->
      (* What decides the scheme is read after the browser decodes character references:
         "&#106;avascript:" and "javascript&colon;" are javascript:. A reference the author wrote
         there is refused; past the first / ? or # it is part of a path or query, which no scheme
         reads. *)
      let rec cut i =
        if i = String.length u || u.[i] = '/' || u.[i] = '?' || u.[i] = '#' then i else cut (i + 1)
      in
      let head = String.sub u 0 (cut 0) in
      if String.contains head '&' then
        fail Tmpl_rules.render loc
          (Printf.sprintf "%s=%s holds a character reference where its scheme is read." attr
             (Lfm_base.Text.quote shown))
          "Write the URL's start without & references: a path, #fragment, or https://…";
      match String.index_opt u ':' with
      | Some i when not (String.exists (fun c -> c = '/' || c = '?' || c = '#') (String.sub u 0 i))
        ->
          let scheme = String.lowercase_ascii (String.sub u 0 i) in
          (* Schemes that open a page or hand an address to an app, never run code. *)
          if not (List.mem scheme [ "http"; "https"; "mailto"; "tel"; "sms"; "webcal" ]) then
            fail Tmpl_rules.render loc
              (Printf.sprintf "%s=%s uses the scheme %s:, which a page link must not." attr
                 (Lfm_base.Text.quote shown)
                 (String.map (fun c -> if c = value_amp then '&' else c) scheme))
              "Use a relative path, #fragment, http(s), mailto, tel, sms or webcal."
      | _ -> ())
    candidates

let json_literal loc v =
  match V.to_json v with
  | Some j -> inert_json (Json.to_string j)
  | None -> refuse loc Markup_in_script
