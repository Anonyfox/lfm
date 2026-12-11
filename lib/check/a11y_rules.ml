(* The a11y family: alt text, names, relationships, ARIA states, focus, link purpose. *)
open Lfm_base

let ci = Text.equal_ci

let images =
  Rule.define "a11y.images" ~severity:Severity.Warning
    "Images, image maps and image inputs have alt text that describes them."
    ~help:
      "Warns for an image without an alt attribute, alt text that names a file or just says \
       \"image\", and different images sharing one alt text. Screen readers read the alt; without \
       it they read the file name, and a repeated description hides what differs. Describe what a \
       visitor would miss without the image; write alt=\"\" for a decorative one."

let controls =
  Rule.define "a11y.controls" ~severity:Severity.Warning
    "Buttons, links, fields, dialogs and informative roles have an accessible name."
    ~help:
      "Warns when a control or a role that needs a name has none: no text, no label, no aria-label \
       or aria-labelledby. Screen readers then announce \"button\" or \"link\" and nothing else. \
       Give it visible text, a native <label>, aria-label or aria-labelledby; a placeholder or the \
       current value is not a name."

let relationships =
  Rule.define "a11y.relationships"
    "Labels, form owners, datalists, popovers and table headers point at the right kind of element."
    ~help:
      "Errors when a label points at an element that cannot be labelled or wraps a second control, \
       when form names an element that is not a form, list one that is not a datalist, \
       popovertarget one without popover, or headers a cell that is not a th in the same table. \
       The relationship then does nothing, so fields go unlabelled and controls unwired. Point \
       each attribute at the element kind it expects."

let aria =
  Rule.define "a11y.aria" ~severity:Severity.Warning
    "ARIA states use valid tokens and numbers, and custom widgets expose their state."
    ~help:
      "Warns for ARIA states with tokens they do not take, non-numeric or out-of-range values, and \
       custom checkboxes, radios, switches, sliders or comboboxes that do not expose their \
       checked, current or expanded state. Assistive technology then announces nothing or the \
       wrong state. Use the native control, or keep the state attribute current."

let focus =
  Rule.define "a11y.focus" ~severity:Severity.Warning
    "Keyboard focus order, autofocus and focusability match what is visible and clickable."
    ~help:
      "Warns for invalid or positive tabindex, several autofocus targets in one scope, focusable \
       elements inside aria-hidden content, custom controls a keyboard cannot reach, and click \
       handlers on elements that are not controls. Keyboard users then cannot reach or operate \
       what a mouse can. Use native buttons and links, tabindex 0 or -1 only, and one autofocus \
       per dialog."

let link_purpose =
  Rule.define "a11y.link-purpose" ~severity:Severity.Warning
    "Links with the same name lead to the same place."
    ~help:
      "Warns when links with the same accessible name lead to different destinations. People who \
       list a page's links (screen reader users do) cannot tell them apart. Name each link by \
       where it goes or what it does; a short visible label can carry the full name in aria-label."

let rules = [ images; controls; relationships; aria; focus; link_purpose ]

(* HTML elements by interned tag: an integer compare, and a misspelt name fails at start-up. *)
let t_datalist = Tag.v "datalist"
let t_dialog = Tag.v "dialog"
let t_form = Tag.v "form"
let t_img = Tag.v "img"
let t_input = Tag.v "input"
let t_label = Tag.v "label"
let t_select = Tag.v "select"
let t_table = Tag.v "table"
let t_template = Tag.v "template"
let t_th = Tag.v "th"
let lower_trim s = String.lowercase_ascii (String.trim s)
let attr d i k = Option.value ~default:"" (Dom.attr d i k)
let input_type d i = lower_trim (attr d i "type")

(* ── a11y.images ── *)

let generic_alt =
  [
    "image";
    "picture";
    "photo";
    "photograph";
    "graphic";
    "img";
    "icon";
    "illustration";
    "placeholder";
    "untitled";
    "bild";
    "foto";
    "grafik";
    "abbildung";
  ]

(* A file name ("hero.jpg") or a camera's ("IMG_2041", "DSC 0042"). *)
let file_like alt =
  let l = String.lowercase_ascii alt in
  let ext =
    match String.rindex_opt l '.' with
    | Some k when k > 0 && not (String.exists (fun ch -> ch = ' ') l) ->
        List.mem
          (String.sub l (k + 1) (String.length l - k - 1))
          [ "jpg"; "jpeg"; "png"; "webp"; "avif"; "gif"; "svg"; "heic" ]
    | _ -> false
  in
  ext
  || List.exists
       (fun p ->
         String.starts_with ~prefix:p l
         &&
         let k = String.length p in
         let k =
           if k < String.length l && (l.[k] = '_' || l.[k] = ' ' || l.[k] = '-') then k + 1 else k
         in
         k < String.length l && l.[k] >= '0' && l.[k] <= '9')
       [ "img"; "dsc"; "dscn"; "pxl"; "screenshot" ]

let images_check =
  Check.elements "a11y.images"
    ~media:(Check.Screen "the PDF does not tag images with their alt text yet") [ images ]
    ~tags:[ "img"; "area"; "input" ] (fun c ->
      let d = Ctx.dom c in
      let by_alt = Hashtbl.create 16 and order = ref [] in
      let visit i =
        if (not (Dom.in_template d i)) && not (Dom.is d i t_input && input_type d i <> "image") then
          match Dom.attr d i "alt" with
          | None ->
              Ctx.report c images ~el:i
                (Printf.sprintf "%s has no alt attribute." (Dom.label d i))
                ~fix:"Describe what it shows; write alt=\"\" when it is purely decorative."
          | Some alt -> (
              let alt = Text.squash alt in
              let bare =
                String.lowercase_ascii
                  (String.concat ""
                     (String.split_on_char '!' (String.concat "" (String.split_on_char '.' alt))))
              in
              if alt = "" then ()
              else if file_like alt || List.mem bare generic_alt then
                Ctx.report c images ~el:i
                  (Printf.sprintf "The alt text %s says nothing about what the image shows."
                     (Text.quote alt))
                  ~fix:
                    "Describe what a visitor would miss without it, in a short phrase; alt=\"\" \
                     for a decorative image."
              else
                match Dom.attr d i "src" with
                | Some src when Dom.is d i t_img && src <> "" ->
                    let srcs =
                      match Hashtbl.find_opt by_alt alt with
                      | Some s -> s
                      | None ->
                          order := alt :: !order;
                          let s = Hashtbl.create 2 in
                          Hashtbl.replace by_alt alt s;
                          s
                    in
                    if not (Hashtbl.mem srcs src) then Hashtbl.replace srcs src i
                | _ -> ())
      in
      let finish () =
        List.iter
          (fun alt ->
            let srcs = Hashtbl.find by_alt alt in
            if Hashtbl.length srcs >= 2 then
              let first = Hashtbl.fold (fun _ i acc -> min i acc) srcs max_int in
              Ctx.report c images ~el:first
                (Printf.sprintf "%d different images share the alt text %s." (Hashtbl.length srcs)
                   (Text.quote alt))
                ~fix:"Describe what each image shows; a repeated description hides what differs.")
          (List.rev !order)
      in
      { visit; finish })

(* ── a11y.controls ── *)

(* The elements that are controls, dialogs or informative by their tag. *)
let control_tags =
  let a = Array.make Tag.count false in
  List.iter
    (fun n -> a.(Tag.to_int (Tag.v n)) <- true)
    [
      "a";
      "area";
      "button";
      "input";
      "select";
      "textarea";
      "summary";
      "dialog";
      "iframe";
      "progress";
      "meter";
    ];
  a

let named_by_tag = [ "dialog"; "iframe"; "progress"; "meter" ]

let controls_check =
  Check.each "a11y.controls"
    ~media:(Check.Screen "nothing on paper is interactive, focused or announced") [ controls ]
    (fun c i ->
      let d = Ctx.dom c in
      (* Cheap tests first: most elements are neither controls nor have a role. *)
      let by_tag = control_tags.(Tag.to_int (Dom.tag d i)) in
      if (by_tag || Dom.has d i "role") && not (Dom.in_template d i || A11y.unexposed d i) then begin
        let name = Dom.name d i in
        let link = name = "a" || name = "area" in
        let role = A11y.role d i in
        let native = A11y.native_keyboard d i in
        let candidate = if link && by_tag then Dom.has d i "href" || role <> "" else true in
        let skip =
          (not candidate)
          || (Dom.foreign d i && role = "" && not native)
          || (not native)
             && (not (by_tag && List.mem name named_by_tag))
             && not (A11y.needs_name role)
          || (by_tag && name = "input" && input_type d i = "hidden")
        in
        if (not skip) && A11y.control_name c i = "" then
          Ctx.report c controls ~el:i
            (Printf.sprintf "%s has no accessible name." (Dom.label d i))
            ~fix:
              "Give it visible text, a <label>, aria-label or aria-labelledby; a placeholder is \
               not a name."
      end)

(* ── a11y.relationships ── *)

let nearest_table d i =
  let rec up p = if p < 0 then -1 else if Dom.is d p t_table then p else up (Dom.parent d p) in
  up (Dom.parent d i)

let relationships_check =
  Check.each "a11y.relationships"
    ~media:(Check.Screen "nothing on paper is interactive, focused or announced") [ relationships ]
    (fun c i ->
      let d = Ctx.dom c in
      if (not (Dom.foreign d i)) && not (Dom.in_template d i) then begin
        if Dom.is d i t_label then begin
          let t = A11y.label_target c i in
          if t >= 0 && (not (A11y.labelable d t)) && not (String.contains (Dom.name d t) '-') then
            Ctx.report c relationships ~el:i
              (Printf.sprintf "The label points at %s, which cannot be labelled." (Dom.label d t))
              ~fix:
                "Point for at the input, select, textarea or another labelable control; use \
                 aria-labelledby for custom roles.";
          (* Every other control inside the label. *)
          let k = ref (i + 1) in
          while !k <= Dom.last d i do
            if Dom.is d !k t_template then k := Dom.last d !k + 1
            else begin
              if A11y.labelable d !k && !k <> t then
                Ctx.report c relationships ~el:!k
                  (Printf.sprintf "%s sits in a label that belongs to another control."
                     (Dom.label d !k))
                  ~fix:
                    "Give each control its own label: match for and id, or wrap only its own \
                     control.";
              incr k
            end
          done
        end;
        List.iter
          (fun key ->
            match Dom.attr d i key with
            | Some v when Html_rules.applies d i key ->
                let refs = if key = "headers" then Text.words v else [ v ] in
                List.iter
                  (fun id ->
                    match A11y.target c id with
                    | None -> () (* html.references reports a missing target. *)
                    | Some t ->
                        let bad, want =
                          match key with
                          | "form" -> (not (Dom.is d t t_form), "a <form>")
                          | "list" -> (not (Dom.is d t t_datalist), "a <datalist>")
                          | "popovertarget" ->
                              ( Dom.foreign d t || not (Dom.has d t "popover"),
                                "an element with popover" )
                          | _ ->
                              ( (not (Dom.is d t t_th)) || nearest_table d t <> nearest_table d i,
                                "a <th> in the same table" )
                        in
                        if bad then
                          Ctx.report c relationships ~el:i
                            (Printf.sprintf "%s names %s, which is not %s." key (Dom.label d t) want)
                            ~fix:(Printf.sprintf "Point %s at the id of %s." key want))
                  refs
            | _ -> ())
          [ "form"; "list"; "popovertarget"; "headers" ]
      end)

(* ── a11y.aria ── *)

let tokens = function
  | "aria-atomic" | "aria-busy" | "aria-disabled" | "aria-modal" | "aria-multiline"
  | "aria-multiselectable" | "aria-readonly" | "aria-required" ->
      Some [ "true"; "false" ]
  | "aria-hidden" | "aria-expanded" | "aria-selected" -> Some [ "true"; "false"; "undefined" ]
  | "aria-checked" | "aria-pressed" -> Some [ "true"; "false"; "mixed"; "undefined" ]
  | "aria-live" -> Some [ "off"; "polite"; "assertive" ]
  | "aria-orientation" -> Some [ "horizontal"; "vertical"; "undefined" ]
  | "aria-haspopup" -> Some [ "false"; "true"; "menu"; "listbox"; "tree"; "grid"; "dialog" ]
  | "aria-autocomplete" -> Some [ "none"; "inline"; "list"; "both" ]
  | _ -> None

(* A finite decimal: no hex, exponents in p, underscores, infinities. *)
let number s =
  let s = String.trim s in
  if s = "" || String.exists (fun c -> c = 'x' || c = 'X' || c = 'p' || c = 'P' || c = '_') s then
    None
  else match float_of_string_opt s with Some f when Float.is_finite f -> Some f | _ -> None

let is_aria k = String.length k > 5 && String.starts_with ~prefix:"aria-" k

let aria_check =
  Check.each "a11y.aria"
    ~media:(Check.Screen "nothing on paper is interactive, focused or announced") [ aria ]
    (fun c i ->
      let d = Ctx.dom c in
      let attrs = Dom.attrs d i in
      (* Only elements with an ARIA attribute or a role have anything to check. *)
      let any_aria = List.exists (fun (k, _) -> is_aria k) attrs in
      let role = if Dom.has d i "role" then A11y.role d i else "" in
      if (any_aria || role <> "") && not (Dom.in_template d i) then begin
        let report m fix = Ctx.report c aria ~el:i m ~fix in
        List.iter
          (fun (k, v) ->
            match v with
            | Some v when is_aria k ->
                let v = String.trim (Lfm_html.Html.unescape v) in
                if v <> "" then begin
                  (match tokens k with
                  | Some allowed when not (List.mem (String.lowercase_ascii v) allowed) ->
                      report
                        (Printf.sprintf "%s=%s is not one of its tokens." k (Text.quote v))
                        (Printf.sprintf "Use one of: %s; or leave the state out."
                           (String.concat ", " allowed))
                  | _ -> ());
                  if k = "aria-activedescendant" && List.length (Text.words v) <> 1 then
                    report "aria-activedescendant must name one element."
                      "Name one id and manage the composite's focus.";
                  if
                    (k = "aria-valuemin" || k = "aria-valuemax" || k = "aria-valuenow")
                    && number v = None
                  then
                    report
                      (Printf.sprintf "%s=%s is not a plain number." k (Text.quote v))
                      "Use an unformatted number; put units or a description in aria-valuetext."
                end
            | _ -> ())
          attrs;
        if role <> "" then begin
          let checked = lower_trim (attr d i "aria-checked") in
          if List.mem role [ "checkbox"; "radio"; "switch"; "menuitemcheckbox"; "menuitemradio" ]
          then begin
            let native = Dom.is d i t_input && List.mem (input_type d i) [ "checkbox"; "radio" ] in
            if (not native) && (checked = "" || checked = "undefined") then
              report
                (Printf.sprintf "The custom %s does not expose whether it is checked." role)
                "Use a native checkbox or radio, or keep aria-checked true or false.";
            if checked = "mixed" && List.mem role [ "radio"; "switch"; "menuitemradio" ] then
              report
                (Printf.sprintf "A %s cannot be mixed." role)
                "Use true or false; a checkbox role can be mixed."
          end;
          if
            role = "slider"
            && (not (Dom.is d i t_input && input_type d i = "range"))
            && String.trim (attr d i "aria-valuenow") = ""
          then
            report "The custom slider has no current value."
              "Use a native range input, or keep aria-valuenow current.";
          if role = "combobox" && not (Dom.is d i t_select) then begin
            let expanded = lower_trim (attr d i "aria-expanded") in
            if expanded = "" || expanded = "undefined" then
              report "The custom combobox does not expose whether it is expanded."
                "Keep aria-expanded true or false.";
            if expanded = "true" && String.trim (attr d i "aria-controls") = "" then
              report "The expanded combobox names no popup." "Set aria-controls to the popup's id."
          end
        end;
        let ranged = List.mem role [ "slider"; "scrollbar"; "progressbar" ] in
        if ranged || any_aria then begin
          let bound k default =
            if ranged && String.trim (attr d i k) = "" then Some default else number (attr d i k)
          in
          match
            (bound "aria-valuemin" 0., bound "aria-valuemax" 100., number (attr d i "aria-valuenow"))
          with
          | Some lo, Some hi, _ when lo > hi ->
              report "The ARIA minimum exceeds the maximum."
                "Fix the range, and the current value with it."
          | lo, hi, Some now
            when (match lo with Some lo -> now < lo | None -> false)
                 || match hi with Some hi -> now > hi | None -> false ->
              report "The ARIA current value is outside its range."
                "Keep aria-valuenow between aria-valuemin and aria-valuemax."
          | _ -> ()
        end
      end)

(* ── a11y.focus ── *)

let has_control d i =
  let rec go k =
    k <= Dom.last d i
    &&
    if Dom.is d k t_template then go (Dom.last d k + 1)
    else A11y.native_keyboard d k || A11y.needs_name (A11y.role d k) || go (k + 1)
  in
  go (i + 1)

let not_controls = [ "a"; "area"; "label"; "details"; "option"; "body"; "html"; "form" ]

let focus_check =
  Check.elements "a11y.focus"
    ~media:(Check.Screen "nothing on paper is interactive, focused or announced") [ focus ]
    (fun c ->
      let d = Ctx.dom c in
      let autofocus = Hashtbl.create 4 in
      let visit i =
        if not (Dom.in_template d i) then begin
          let report m fix = Ctx.report c focus ~el:i m ~fix in
          (if Dom.has d i "tabindex" then
             match A11y.tabindex d i with
             | None ->
                 report "tabindex is not a whole number."
                   "Use 0 for the normal order, -1 for focus by script."
             | Some v when v > 0 ->
                 report "A positive tabindex overrides the page's focus order."
                   "Use the document order with tabindex 0 or -1."
             | _ -> ());
          if Dom.has d i "autofocus" then begin
            let rec scope p =
              if p < 0 then -1
              else if Dom.is d p t_dialog || ((not (Dom.foreign d p)) && Dom.has d p "popover") then
                p
              else scope (Dom.parent d p)
            in
            let s = scope i in
            if Hashtbl.mem autofocus s then
              report "Several elements take autofocus in one page, dialog or popover."
                "Keep one initial focus target per scope."
            else Hashtbl.replace autofocus s i
          end;
          (* The flag first: few elements are inside aria-hidden content. *)
          if Dom.aria_hidden d i && A11y.tabbable d i then
            report "A focusable element sits inside aria-hidden content."
              "aria-hidden does not stop focus: remove it, or make the hidden part inert or hidden.";
          let has_role = Dom.has d i "role" and onclick = Dom.has d i "onclick" in
          if (has_role || onclick) && not (Dom.inactive d i || A11y.disabled d i) then begin
            let role = if has_role then A11y.role d i else "" in
            let native = A11y.native_keyboard d i in
            if A11y.standalone role && (not native) && not (ci (attr d i "aria-disabled") "true")
            then begin
              let managed () =
                match Dom.attr d i "id" with
                | Some id when id <> "" ->
                    List.exists
                      (fun owner ->
                        (i > owner && i <= Dom.last d owner)
                        || List.mem id (Text.words (attr d owner "aria-owns")))
                      (Option.value ~default:[] (Hashtbl.find_opt (Ctx.Fact.get c A11y.managed) id))
                | _ -> false
              in
              if A11y.tabindex d i = None && not (managed ()) then
                report
                  (Printf.sprintf "The custom %s cannot be reached with the keyboard." role)
                  "Use the native control, or give it tabindex=\"0\" and keyboard handling."
            end;
            if
              onclick
              && (not (Dom.foreign d i))
              && List.mem role [ ""; "none"; "presentation" ]
              && (not native)
              && (not (List.mem (Dom.name d i) not_controls))
              && (not (String.contains (Dom.name d i) '-'))
              && not (has_control d i)
            then
              report
                (Printf.sprintf "%s has a click handler but is not a control." (Dom.label d i))
                "Use a <button> for actions or an <a href> for navigation."
          end
        end
      in
      { visit; finish = ignore })

(* ── a11y.link-purpose ── *)

(* Links with one name: the first, how many, and where they lead (one destination needs no table). *)
type group = {
  first : int;
  mutable count : int;
  one : string;
  mutable more : (string, unit) Hashtbl.t option;
}

let lower s =
  if String.exists (fun c -> c >= 'A' && c <= 'Z') s then String.lowercase_ascii s else s

let link_purpose_check =
  Check.elements "a11y.link-purpose"
    ~media:(Check.Screen "nothing on paper is interactive, focused or announced") [ link_purpose ]
    ~tags:[ "a"; "area" ] (fun c ->
      let d = Ctx.dom c in
      let groups = Hashtbl.create 16 and order = ref [] in
      let visit i =
        if Dom.has d i "href" && (not (Dom.in_template d i)) && not (A11y.unexposed d i) then
          let name = Text.squash (A11y.control_name c i) in
          if name <> "" then begin
            let key = lower name in
            let href = String.trim (attr d i "href") in
            match Hashtbl.find_opt groups key with
            | None ->
                order := key :: !order;
                Hashtbl.replace groups key { first = i; count = 1; one = href; more = None }
            | Some g -> (
                g.count <- g.count + 1;
                match g.more with
                | Some t -> Hashtbl.replace t href ()
                | None ->
                    if href <> g.one then begin
                      let t = Hashtbl.create 4 in
                      Hashtbl.replace t g.one ();
                      Hashtbl.replace t href ();
                      g.more <- Some t
                    end)
          end
      in
      let finish () =
        List.iter
          (fun key ->
            let g = Hashtbl.find groups key in
            match g.more with
            | Some t ->
                Ctx.report c link_purpose ~el:g.first
                  (Printf.sprintf "%d links named %s lead to %d different places." g.count
                     (Text.quote (Text.squash (A11y.control_name c g.first)))
                     (Hashtbl.length t))
                  ~fix:
                    "Name each link by where it goes or what it does; aria-label can carry a \
                     longer name."
            | None -> ())
          (List.rev !order)
      in
      { visit; finish })

let checks =
  [ images_check; controls_check; relationships_check; aria_check; focus_check; link_purpose_check ]

(* ── Tests ── *)

let%fixture says s rule part = Probe.says checks s rule part
let%fixture quiet s rule = Probe.quiet checks s rule

let%test "images: no alt, a file name or a generic word, one alt for different images" =
  says "<img src=a.png>" "a11y.images" "<img> has no alt"
  && says "<img src=a.png alt=hero.JPG>" "a11y.images" "says nothing"
  && says "<img src=a.png alt='IMG_2041'>" "a11y.images" "says nothing"
  && says "<img src=a.png alt='Photo.'>" "a11y.images" "says nothing"
  && says "<img src=a.png alt='A red bike'><img src=b.png alt='A red  bike'>" "a11y.images"
       "2 different images"
  && quiet
       "<img src=a.png alt=''><img src=a.png alt='A bike'><img src=a.png alt='A bike'><input \
        type=text><template><img></template>"
       "a11y.images"
  && says "<input type=image src=x.png>" "a11y.images" "has no alt"

let%test "controls: a name from text, labels, aria-label, aria-labelledby, value, alt or title" =
  says "<button></button>" "a11y.controls" "<button> has no accessible name"
  && says "<a href=/x><img src=a.png alt=''></a>" "a11y.controls" "<a> has no"
  && says "<input id=e>" "a11y.controls" "<input#e>"
  && says "<div role=button></div>" "a11y.controls" "no accessible name"
  && quiet
       {|<button>Buy</button><a href=/x><img src=a.png alt="Home"></a><label>Mail <input></label>
<label for=n>Name</label><input id=n><input aria-label=Search><span id=l>Size</span><select aria-labelledby=l></select>
<input type=submit><input type=hidden><button aria-hidden=true></button><div hidden><button></button></div>
<svg role=img><title>Logo</title></svg><a href=/y title="Profile"></a><div role=region></div>|}
       "a11y.controls"

let%test "relationships: labels point at labelable controls; references at the right kind" =
  says "<label for=d>x</label><div id=d></div>" "a11y.relationships" "cannot be labelled"
  && says "<label>a <input> <select></select></label>" "a11y.relationships"
       "<select> sits in a label"
  && says "<input form=f><div id=f></div>" "a11y.relationships" "not a <form>"
  && says "<input list=l><ul id=l></ul>" "a11y.relationships" "not a <datalist>"
  && says "<button popovertarget=p>p</button><div id=p></div>" "a11y.relationships" "popover"
  && says "<table><tr><td id=h>h</td><td headers=h>1</td></tr></table>" "a11y.relationships" "<th>"
  && says "<table><tr><th id=h>h</th></tr></table><table><tr><td headers=h>1</td></tr></table>"
       "a11y.relationships" "same table"
  && quiet
       {|<label for=i>x</label><input id=i><label for=c>c</label><my-input id=c></my-input><form id=f></form><input form=f>
<input list=l><datalist id=l></datalist><button popovertarget=p>p</button><div id=p popover></div>
<table><tr><th id=h>h</th><td headers="h">1</td></tr></table><label for=missing>m</label>|}
       "a11y.relationships"

let%test "aria: tokens, numbers, exposed state of custom widgets, ranges" =
  says "<div aria-hidden=yes></div>" "a11y.aria" "is not one of its tokens"
  && says "<div role=slider aria-valuenow=0x10></div>" "a11y.aria" "not a plain number"
  && says "<div role=checkbox tabindex=0>x</div>" "a11y.aria"
       "does not expose whether it is checked"
  && says "<div role=switch aria-checked=mixed>x</div>" "a11y.aria" "cannot be mixed"
  && says "<div role=slider aria-valuemin=5 aria-valuemax=1 aria-valuenow=3></div>" "a11y.aria"
       "minimum exceeds"
  && says "<div role=progressbar aria-valuenow=150></div>" "a11y.aria" "outside its range"
  && says "<div role=combobox aria-expanded=true></div>" "a11y.aria" "names no popup"
  && says "<div aria-activedescendant='a b'></div>" "a11y.aria" "must name one"
  && quiet
       {|<input type=checkbox role=switch><div role=checkbox aria-checked=MIXED></div><div aria-live=polite></div>
<div role=slider aria-valuenow=50></div><select role=combobox></select><div aria-hidden=""></div>|}
       "a11y.aria"

let%test "focus: tabindex, autofocus scopes, aria-hidden focus, keyboard reach, click handlers" =
  says "<div tabindex=x></div>" "a11y.focus" "not a whole number"
  && says "<a href=/ tabindex=2>a</a>" "a11y.focus" "positive tabindex"
  && says "<input autofocus><input autofocus>" "a11y.focus" "Several elements take autofocus"
  && says "<div aria-hidden=true><a href=/x>x</a></div>" "a11y.focus" "inside aria-hidden"
  && says "<div role=button>b</div>" "a11y.focus" "cannot be reached"
  && says "<div onclick=go()>go</div>" "a11y.focus" "click handler"
  && quiet
       {|<input autofocus><dialog open><input autofocus></dialog><div aria-hidden=true><a href=/x tabindex=-1>x</a></div>
<div role=button tabindex=0>b</div><div role=listbox aria-activedescendant=o1><div role=option id=o1>o</div></div>
<div role=checkbox aria-disabled=true aria-checked=false>c</div><div onclick=go()><button>b</button></div>
<my-widget onclick=go()></my-widget><div hidden role=button>x</div>|}
       "a11y.focus"

let%test "link purpose: one name, one destination" =
  says "<a href=/a>More</a><a href=/b>more</a>" "a11y.link-purpose"
    "2 links named \"More\" lead to 2"
  && quiet "<a href=/a>More</a><a href=/a>More</a><a href=/b aria-label='More plans'>More</a>"
       "a11y.link-purpose"
