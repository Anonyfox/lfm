(* What assistive technology makes of a page, as far as markup decides it: roles, accessible names,
   labels, and which elements take keyboard focus. A focused static computation, not the full
   accessible-name algorithm: it covers what pages lfm builds and checks actually use. *)
open Lfm_base
module H = Lfm_html.Html

let ci = Text.equal_ci
let words = Text.words

let set l =
  let t = Hashtbl.create 64 in
  List.iter (fun w -> Hashtbl.replace t w ()) l;
  Hashtbl.mem t

(* ARIA 1.2 concrete roles and the newer document roles. Unknown tokens are skipped: the first
   known one is the element's role, as browsers fall back. *)
let known_role =
  set
    (words
       "alert alertdialog application article banner blockquote button caption cell checkbox code \
        columnheader combobox comment complementary contentinfo definition deletion dialog \
        directory document emphasis feed figure form generic grid gridcell group heading img \
        insertion link list listbox listitem log main marquee math menu menubar menuitem \
        menuitemcheckbox menuitemradio meter navigation none note option paragraph presentation \
        progressbar radio radiogroup region row rowgroup rowheader scrollbar search searchbox \
        separator slider spinbutton status strong subscript suggestion superscript switch tab \
        table tablist tabpanel term textbox time timer toolbar tooltip tree treegrid treeitem")

(* Roles named by their content, roles that need a name, roles a keyboard user operates alone. *)
let content_named =
  set
    (words
       "button cell checkbox columnheader heading link menuitem menuitemcheckbox menuitemradio \
        option radio row rowheader switch tab tooltip treeitem")

let needs_name =
  set
    (words
       "alertdialog button checkbox combobox dialog grid img link listbox menuitem \
        menuitemcheckbox menuitemradio meter option progressbar radio radiogroup scrollbar \
        searchbox slider spinbutton switch tab textbox tree treegrid treeitem")

let standalone =
  set (words "button checkbox combobox link radio searchbox slider spinbutton switch textbox")

let role d i =
  match Dom.attr d i "role" with
  | None -> ""
  | Some r -> ( match List.find_opt known_role (words r) with Some r -> r | None -> "")

(* HTML elements by interned tag: an integer compare, and a misspelt name fails at start-up. *)
let t_a = Tag.v "a"
let t_area = Tag.v "area"
let t_button = Tag.v "button"
let t_details = Tag.v "details"
let t_fieldset = Tag.v "fieldset"
let t_iframe = Tag.v "iframe"
let t_input = Tag.v "input"
let t_label = Tag.v "label"
let t_legend = Tag.v "legend"
let t_summary = Tag.v "summary"
let t_template = Tag.v "template"

let input_type d i =
  String.lowercase_ascii (String.trim (Option.value ~default:"" (Dom.attr d i "type")))

let labelable d i =
  (not (Dom.foreign d i))
  &&
  match Dom.name d i with
  | "input" -> input_type d i <> "hidden"
  | "button" | "meter" | "output" | "progress" | "select" | "textarea" -> true
  | _ -> false

(* The first summary child of a details: the one a closed details still shows. *)
let first_summary d i =
  let rec go k =
    if k < 0 then -1 else if Dom.is d k t_summary then k else go (Dom.next_sibling d k)
  in
  go (Dom.first_child d i)

let native_keyboard d i =
  if Dom.foreign d i then Dom.name d i = "a" && Dom.has d i "href"
  else
    match Dom.name d i with
    | "button" | "select" | "textarea" -> true
    | "input" -> input_type d i <> "hidden"
    | "a" | "area" -> Dom.has d i "href"
    | "summary" ->
        let p = Dom.parent d i in
        p >= 0 && Dom.is d p t_details && first_summary d p = i
    | _ -> false

(* Hidden from everyone, or from assistive technology. *)
let unexposed d i = Dom.hidden d i || Dom.aria_hidden d i

(* ── Facts: the page's IDs, its labels, the composites that manage their active descendant ── *)

let ids =
  Ctx.Fact.v "a11y.ids" (fun c ->
      let d = Ctx.dom c in
      let t = Hashtbl.create 64 in
      for i = 0 to Dom.length d - 1 do
        if not (Dom.in_template d i) then
          match Dom.attr d i "id" with
          | Some id when id <> "" && not (Hashtbl.mem t id) -> Hashtbl.replace t id i
          | _ -> ()
      done;
      t)

let target c id = Hashtbl.find_opt (Ctx.Fact.get c ids) id

(* The first labelable element inside a label, templates aside. *)
let first_labelable d i =
  let rec go k last =
    if k > last then -1
    else if Dom.is d k t_template then go (Dom.last d k + 1) last
    else if labelable d k then k
    else go (k + 1) last
  in
  go (i + 1) (Dom.last d i)

(* A label's control: its [for] target, else the first labelable element inside it. *)
let label_target c i =
  let d = Ctx.dom c in
  if Dom.has d i "for" then
    match target c (Option.value ~default:"" (Dom.attr d i "for")) with Some t -> t | None -> -1
  else first_labelable d i

let labels =
  Ctx.Fact.v "a11y.labels" (fun c ->
      let d = Ctx.dom c in
      let t = Hashtbl.create 16 in
      for i = 0 to Dom.length d - 1 do
        if Dom.is d i t_label && not (Dom.in_template d i) then
          let k = label_target c i in
          if k >= 0 && labelable d k then
            Hashtbl.replace t k (i :: Option.value ~default:[] (Hashtbl.find_opt t k))
      done;
      Hashtbl.filter_map_inplace (fun _ l -> Some (List.rev l)) t;
      t)

let managed =
  Ctx.Fact.v "a11y.managed" (fun c ->
      let d = Ctx.dom c in
      let t = Hashtbl.create 8 in
      for i = 0 to Dom.length d - 1 do
        if not (Dom.in_template d i) then
          match Dom.attr d i "aria-activedescendant" with
          | Some id when String.trim id <> "" ->
              let id = String.trim id in
              Hashtbl.replace t id (i :: Option.value ~default:[] (Hashtbl.find_opt t id))
          | _ -> ()
      done;
      t)

(* ── Names ── *)

(* The text a name is made of: text, images' alt; not scripts, styles, templates or fields, and
   not hidden content unless [hidden] (an explicitly referenced label may be hidden). *)
let name_text ?(hidden = false) nodes =
  match nodes with
  | [ H.Text t ] -> H.unescape t (* The common case: a link or button with plain text. *)
  | _ ->
      let b = Buffer.create 64 in
      let rec go = function
        | H.Text s -> Buffer.add_string b (H.unescape s)
        | H.Origin (_, kids) -> List.iter go kids
        | H.Element { name; attrs; children; _ } ->
            if
              (not hidden)
              && (H.Attr.mem attrs "hidden" || H.Attr.get attrs "aria-hidden" = Some "true")
              || name = "script" || name = "style" || name = "template"
            then ()
            else begin
              if name = "img" then
                Buffer.add_string b (Option.value ~default:"" (H.Attr.get attrs "alt"));
              if name <> "input" then List.iter go children
            end
        | _ -> ()
      in
      List.iter go nodes;
      Buffer.contents b

let visible_text d i = name_text (Dom.children d i)

let heading d i =
  match Dom.name d i with "h1" | "h2" | "h3" | "h4" | "h5" | "h6" -> true | _ -> false

let accessible_name c i =
  let d = Ctx.dom c in
  let attr k = Option.value ~default:"" (Dom.attr d i k) in
  let trimmed k = String.trim (attr k) in
  let labelled =
    match words (attr "aria-labelledby") with
    | [] -> ""
    | refs ->
        String.trim
          (String.concat " "
             (List.filter_map
                (fun id ->
                  Option.map
                    (fun t ->
                      let label =
                        String.trim (Option.value ~default:"" (Dom.attr d t "aria-label"))
                      in
                      if label <> "" then label
                      else
                        let kind = input_type d t in
                        if
                          Dom.is d t t_input
                          && List.mem kind [ ""; "text"; "search"; "email"; "tel"; "url"; "number" ]
                        then Option.value ~default:"" (Dom.attr d t "value")
                        else name_text ~hidden:(unexposed d t) (Dom.children d t))
                    (target c id))
                refs))
  in
  if labelled <> "" then labelled
  else if trimmed "aria-label" <> "" then trimmed "aria-label"
  else
    let r = role d i in
    let own =
      if Dom.is d i t_input then
        match input_type d i with
        | ("submit" | "reset") as k ->
            if Dom.has d i "value" then attr "value" else if k = "submit" then "Submit" else "Reset"
        | "button" -> attr "value"
        | "image" -> attr "alt"
        | _ -> ""
      else if Dom.name d i = "img" && r = "" then attr "alt"
      else if
        (Dom.is d i t_button || Dom.is d i t_a || Dom.is d i t_summary || heading d i
       || content_named r)
        && (r = "" || content_named r)
      then String.trim (visible_text d i)
      else ""
    in
    if String.trim own <> "" then own
    else if Dom.foreign d i && Dom.name d i = "svg" then
      let rec title k =
        if k < 0 then ""
        else if Dom.name d k = "title" then Dom.text d k
        else title (Dom.next_sibling d k)
      in
      let t = title (Dom.first_child d i) in
      if t <> "" then t else attr "title"
    else if Dom.is d i t_area && attr "alt" <> "" then attr "alt"
    else attr "title"

(* A control's name, falling back to its labels' names or text. *)
let compute_control_name c i =
  match String.trim (accessible_name c i) with
  | "" ->
      let d = Ctx.dom c in
      String.trim
        (String.concat " "
           (List.map
              (fun l ->
                match String.trim (accessible_name c l) with "" -> visible_text d l | n -> n)
              (Option.value ~default:[] (Hashtbl.find_opt (Ctx.Fact.get c labels) i))))
  | n -> n

(* Names are asked for by several checks: each element's is computed once per page. *)
let names = Ctx.Fact.v "a11y.names" (fun _ -> Hashtbl.create 64)

let control_name c i =
  let t = Ctx.Fact.get c names in
  match Hashtbl.find_opt t i with
  | Some n -> n
  | None ->
      let n = compute_control_name c i in
      Hashtbl.replace t i n;
      n

(* ── Focus ── *)

let tabindex d i =
  match Dom.attr d i "tabindex" with Some v -> int_of_string_opt (String.trim v) | None -> None

(* Disabled: the attribute on a form control, or a disabled fieldset around it (its first legend
   aside). *)
let disabled d i =
  if Dom.foreign d i then false
  else
    let name = Dom.name d i in
    let control = List.mem name [ "button"; "input"; "select"; "textarea" ] in
    if (control || List.mem name [ "fieldset"; "optgroup"; "option" ]) && Dom.has d i "disabled"
    then true
    else if not control then false
    else
      let rec up p =
        if p < 0 then false
        else if Dom.is d p t_fieldset && Dom.has d p "disabled" then
          let rec legend k =
            if k < 0 then -1 else if Dom.is d k t_legend then k else legend (Dom.next_sibling d k)
          in
          let l = legend (Dom.first_child d p) in
          if l < 0 || not (i > l && i <= Dom.last d l) then true else up (Dom.parent d p)
        else up (Dom.parent d p)
      in
      up (Dom.parent d i)

let editable d i =
  match Dom.attr d i "contenteditable" with
  | Some v -> v = "" || ci v "true" || ci v "plaintext-only"
  | None -> false

(* In the sequential (Tab) focus order as the page loads. *)
let tabbable d i =
  if Dom.inactive d i || disabled d i then false
  else
    match tabindex d i with
    | Some v -> v >= 0
    | None ->
        native_keyboard d i || Dom.is d i t_iframe
        || editable d i
           &&
           let rec up p = p < 0 || ((not (Dom.has d p "contenteditable")) && up (Dom.parent d p)) in
           up (Dom.parent d i)

(* The role an element has without a [role] attribute, as browsers map HTML to the accessibility
   tree (HTML-AAM), for the elements a page's reader meets; [""] for a generic one. *)
let implicit_role c i =
  let d = Ctx.dom c in
  let named () = accessible_name c i <> "" in
  let rec within names p =
    p >= 0 && (List.mem (Dom.name d p) names || within names (Dom.parent d p))
  in
  let sectioning = [ "article"; "aside"; "main"; "nav"; "section" ] in
  match Dom.name d i with
  | "a" | "area" -> if Dom.has d i "href" then "link" else ""
  | "button" -> "button"
  | "h1" | "h2" | "h3" | "h4" | "h5" | "h6" -> "heading"
  | "img" -> if Dom.attr d i "alt" = Some "" then "presentation" else "img"
  | "input" -> (
      match input_type d i with
      | "button" | "submit" | "reset" | "image" -> "button"
      | "checkbox" -> "checkbox"
      | "radio" -> "radio"
      | "range" -> "slider"
      | "number" -> "spinbutton"
      | ("" | "text" | "email" | "tel" | "url" | "search") when Dom.has d i "list" -> "combobox"
      | "search" -> "searchbox"
      | "" | "text" | "email" | "tel" | "url" -> "textbox"
      | _ -> "")
  | "select" ->
      if
        Dom.has d i "multiple"
        || Option.bind (Dom.attr d i "size") int_of_string_opt |> Option.value ~default:0 > 1
      then "listbox"
      else "combobox"
  | "textarea" -> "textbox"
  | "nav" -> "navigation"
  | "main" -> "main"
  | "aside" -> "complementary"
  | "search" -> "search"
  | "header" -> if within sectioning (Dom.parent d i) then "" else "banner"
  | "footer" -> if within sectioning (Dom.parent d i) then "" else "contentinfo"
  | "form" -> if named () then "form" else ""
  | "section" -> if named () then "region" else ""
  | "ul" | "ol" | "menu" -> "list"
  | "li" -> "listitem"
  | "table" -> "table"
  | "dialog" -> "dialog"
  | "details" | "fieldset" -> "group"
  | "article" -> "article"
  | "figure" -> "figure"
  | "blockquote" -> "blockquote"
  | "p" -> "paragraph"
  | "hr" -> "separator"
  | "progress" -> "progressbar"
  | "meter" -> "meter"
  | "option" -> "option"
  | "output" -> "status"
  | _ -> ""

let exposed_role c i = match role (Ctx.dom c) i with "" -> implicit_role c i | r -> r

let%test "roles as browsers expose them: implicit by element and context, explicit first" =
  match
    Lfm_native.Html5.parse
      [
        ( (),
          {
            Lfm_native.Html5.bytes =
              "<header><a \
               href=/>x</a><a>y</a></header><main><article><header>h</header></article><input \
               type=email><input type=email list=l><input type=search><select \
               multiple></select><select></select><img alt=\"\"><img \
               alt=a><section>s</section><section aria-label=S>t</section><div role=\"nonsense \
               tab\">z</div><h2>t</h2></main>";
            charset = Some "utf-8";
          } );
      ]
  with
  | Ok [ ((), Ok doc) ] ->
      let c = Ctx.make (Page.v ~file:"p.html" ~bytes:"" doc.nodes) in
      let d = Ctx.dom c in
      List.filter_map
        (fun i ->
          match Dom.name d i with
          | "html" | "head" | "body" -> None
          | n -> Some (n ^ ":" ^ exposed_role c i))
        (List.init (Dom.length d) Fun.id)
      = [
          "header:banner";
          "a:link";
          "a:";
          "main:main";
          "article:article";
          "header:";
          "input:textbox";
          "input:combobox";
          "input:searchbox";
          "select:listbox";
          "select:combobox";
          "img:presentation";
          "img:img";
          "section:";
          "section:region";
          "div:tab";
          "h2:heading";
        ]
  | _ -> false
