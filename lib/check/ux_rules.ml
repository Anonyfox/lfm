(* The ux family, as far as markup decides it: form buttons and number fields, disclosures and
   commands, autoplaying media. The rules that need the style model come with it. *)
open Lfm_base

let forms =
  Rule.define "ux.forms" ~severity:Severity.Warning
    "Form buttons say what they do, and number fields have valid bounds and starting values."
    ~help:
      "Warns for a button type browsers do not know, a button inside a form without a type (it \
       submits the form), and number or range fields whose min, max, step or value is not a plain \
       number, or whose value starts outside the bounds. A local action that submits the form \
       loses what the visitor typed; invalid bounds make a task impossible. Set type=\"button\" \
       for actions and type=\"submit\" for sending; write bounds as plain numbers."

let disclosures =
  Rule.define "ux.disclosures"
    "A details element's summary comes first and alone, and commands target the right element."
    ~help:
      "Errors for a details element with more than one summary or a summary that is not its first \
       element, and for a built-in command (show-modal, close, request-close, the popover \
       commands) aimed at an element that is not a dialog or a popover. Browsers then show their \
       own toggle or the button does nothing. Put one summary first; point commandfor at the right \
       kind of element."

let summary =
  Rule.define "ux.summary" ~severity:Severity.Warning "A details element has its own summary."
    ~help:
      "Warns for a details element without a summary: the browser shows a generic \"Details\" \
       toggle that says nothing about what opens. Add a <summary> that names the content, as the \
       first element."

let media =
  Rule.define "ux.media" ~severity:Severity.Warning "Autoplaying audio or video starts muted."
    ~help:
      "Warns for audio or video with autoplay and without muted. Browsers block unmuted autoplay, \
       and sound that starts on its own startles visitors and covers screen readers. Add muted, or \
       start playback on a gesture."

let rules = [ forms; disclosures; summary; media ]

(* HTML elements by interned tag: an integer compare, and a misspelt name fails at start-up. *)
let t_dialog = Tag.v "dialog"
let t_form = Tag.v "form"
let t_select = Tag.v "select"
let t_summary = Tag.v "summary"
let attr d i k = Option.value ~default:"" (Dom.attr d i k)
let lower_trim s = String.lowercase_ascii (String.trim s)

(* ── ux.forms ── *)

(* A valid floating-point number as HTML writes it: no plus sign, no hex, no infinity. *)
let html_number s =
  let n = String.length s in
  let i = ref 0 in
  let digits () =
    let start = !i in
    while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do
      incr i
    done;
    !i > start
  in
  if !i < n && s.[!i] = '-' then incr i;
  let whole = digits () in
  let frac =
    if !i < n && s.[!i] = '.' then (
      incr i;
      digits ())
    else true
  in
  let ok = (whole && frac) || ((not whole) && !i > 0 && s.[!i - 1] <> '.' && frac && n > 1) in
  let ok =
    ok
    && (!i = n
       || (s.[!i] = 'e' || s.[!i] = 'E')
          &&
          (incr i;
           if !i < n && (s.[!i] = '+' || s.[!i] = '-') then incr i;
           digits () && !i = n))
  in
  if ok then float_of_string_opt s else None

(* The form a control belongs to: its [form] target, else the nearest form around it. *)
let form_owner c i =
  let d = Ctx.dom c in
  if Dom.has d i "form" then
    match A11y.target c (attr d i "form") with Some t when Dom.is d t t_form -> t | _ -> -1
  else
    let rec up p = if p < 0 then -1 else if Dom.is d p t_form then p else up (Dom.parent d p) in
    up (Dom.parent d i)

let forms_check =
  Check.each "ux.forms"
    ~media:(Check.Screen "nothing on paper is interactive, focused or announced") [ forms ]
    ~tags:[ "button"; "input" ] (fun c i ->
      let d = Ctx.dom c in
      if not (Dom.in_template d i) then begin
        let report m fix = Ctx.report c forms ~el:i m ~fix in
        let kind = lower_trim (attr d i "type") in
        if Dom.name d i = "button" then
          begin if Dom.has d i "type" && not (List.mem kind [ "button"; "submit"; "reset" ]) then
            report
              (Printf.sprintf "The button type %s is not one browsers know."
                 (Text.quote (attr d i "type")))
              "Use type=\"button\" for actions, \"submit\" to send the form, \"reset\" to clear it."
          else if
            (not (Dom.has d i "type"))
            && (not (Dom.has d i "command" || Dom.has d i "commandfor"))
            && (let p = Dom.parent d i in
                not (p >= 0 && Dom.is d p t_select))
            && form_owner c i >= 0
          then
            report "This button submits its form, because it has no type."
              "Set type=\"button\" for a local action, or type=\"submit\" when it should send the \
               form."
          end
        else if kind = "number" || kind = "range" then begin
          let value k =
            match Dom.attr d i k with
            | None | Some "" -> None
            | Some v when k = "step" && Text.equal_ci v "any" -> None
            | Some v -> (
                match html_number v with
                | Some f when k <> "step" || f > 0. -> Some f
                | _ ->
                    report
                      (Printf.sprintf "%s=%s is not a valid %s." k (Text.quote v)
                         (if k = "step" then "positive step" else "HTML number"))
                      "Write plain numbers; step is positive or any. Keep units in the label.";
                    None)
          in
          let lo = value "min" and hi = value "max" in
          ignore (value "step");
          let v = value "value" in
          let lo = if kind = "range" && lo = None && attr d i "min" = "" then Some 0. else lo in
          let hi = if kind = "range" && hi = None && attr d i "max" = "" then Some 100. else hi in
          match (lo, hi, v) with
          | Some lo, Some hi, _ when lo > hi ->
              report "The field's minimum exceeds its maximum."
                "Fix the bounds and the starting value."
          | lo, hi, Some v
            when (match lo with Some lo -> v < lo | None -> false)
                 || match hi with Some hi -> v > hi | None -> false ->
              report "The field starts outside its bounds."
                "Choose a starting value between min and max, or correct them."
          | _ -> ()
        end
      end)

(* ── ux.disclosures and ux.summary ── *)

let details_check =
  Check.each "ux.disclosures details"
    ~media:(Check.Screen "nothing on paper is interactive, focused or announced")
    [ disclosures; summary ] ~tags:[ "details" ] (fun c i ->
      let d = Ctx.dom c in
      if not (Dom.in_template d i) then begin
        let rec summaries k acc =
          if k < 0 then List.rev acc
          else summaries (Dom.next_sibling d k) (if Dom.is d k t_summary then k :: acc else acc)
        in
        match summaries (Dom.first_child d i) [] with
        | [] ->
            Ctx.report c summary ~el:i "The details has no summary: browsers show a generic toggle."
              ~fix:"Add a <summary> that names what opens, as its first element."
        | first :: rest ->
            List.iter
              (fun k ->
                Ctx.report c disclosures ~el:k "The details has more than one summary."
                  ~fix:"Keep one summary, first; move the rest into the content.")
              rest;
            if first <> Dom.first_child d i then
              Ctx.report c disclosures ~el:first "The summary is not the details' first element."
                ~fix:"Move the summary before the content, so it is the toggle."
      end)

let commands_check =
  Check.each "ux.disclosures commands"
    ~media:(Check.Screen "nothing on paper is interactive, focused or announced") [ disclosures ]
    ~tags:[ "button" ] (fun c i ->
      let d = Ctx.dom c in
      if Dom.has d i "commandfor" && not (Dom.in_template d i) then
        match A11y.target c (attr d i "commandfor") with
        | None -> ()
        | Some t ->
            let command = String.lowercase_ascii (attr d i "command") in
            let want =
              if
                List.mem command [ "show-modal"; "close"; "request-close" ]
                && not (Dom.is d t t_dialog)
              then Some "a <dialog>"
              else if
                List.mem command [ "show-popover"; "hide-popover"; "toggle-popover" ]
                && not ((not (Dom.foreign d t)) && Dom.has d t "popover")
              then Some "an element with popover"
              else None
            in
            Option.iter
              (fun want ->
                Ctx.report c disclosures ~el:i
                  (Printf.sprintf "command=%s targets %s, which is not %s." (Text.quote command)
                     (Dom.label d t) want)
                  ~fix:(Printf.sprintf "Point commandfor at %s." want))
              want)

(* ── ux.media ── *)

let media_check =
  Check.each "ux.media"
    ~media:(Check.Screen "nothing on paper is interactive, focused or announced") [ media ]
    ~tags:[ "audio"; "video" ] (fun c i ->
      let d = Ctx.dom c in
      if Dom.has d i "autoplay" && (not (Dom.has d i "muted")) && not (Dom.in_template d i) then
        Ctx.report c media ~el:i
          (Printf.sprintf "%s plays on its own, with sound." (Dom.label d i))
          ~fix:"Add muted, or start playback when the visitor asks for it.")

let checks = [ forms_check; details_check; commands_check; media_check ]

(* ── Tests ── *)

let%fixture says s rule part = Probe.says checks s rule part
let%fixture quiet s rule = Probe.quiet checks s rule

let%test "HTML numbers: as the standard writes them" =
  List.for_all (fun s -> html_number s <> None) [ "0"; "-1"; "1.5"; ".5"; "1e3"; "-2.5E-2" ]
  && List.for_all
       (fun s -> html_number s = None)
       [ ""; "+1"; "1."; "."; "-"; "0x10"; "1e"; "inf"; "1,5"; " 1"; "1 000"; "-.5e" ]

let%test "forms: button types and implicit submits; number fields' bounds" =
  says "<button type=go>x</button>" "ux.forms" "\"go\" is not one browsers know"
  && says "<form><button>x</button></form>" "ux.forms" "submits its form"
  && says "<form id=f></form><button form=f>x</button>" "ux.forms" "submits its form"
  && says "<input type=number min=1,5>" "ux.forms" "min=\"1,5\" is not a valid HTML number"
  && says "<input type=range step=0>" "ux.forms" "positive step"
  && says "<input type=number min=5 max=1>" "ux.forms" "minimum exceeds"
  && says "<input type=range value=150>" "ux.forms" "starts outside"
  && quiet
       {|<form><button type=submit>s</button><button type=button>b</button><select><button>x</button></select>
<button commandfor=d command=show-modal>m</button></form><button>outside a form</button>
<input type=number step=any min=-1.5 max=1e2 value=0><input type=range value=50><input type=text min=x>|}
       "ux.forms"

let%test "disclosures: one summary, first; commands at the right kind of target" =
  says "<details><p>x</p></details>" "ux.summary" "no summary"
  && says "<details><summary>a</summary><summary>b</summary></details>" "ux.disclosures"
       "more than one summary"
  && says "<details><p>x</p><summary>a</summary></details>" "ux.disclosures"
       "not the details' first"
  && says "<button commandfor=x command=show-modal>m</button><div id=x></div>" "ux.disclosures"
       "not a <dialog>"
  && says "<button commandfor=x command=toggle-popover>m</button><dialog id=x></dialog>"
       "ux.disclosures" "popover"
  && quiet
       {|<details><summary>a</summary><p>x</p></details><button commandfor=x command=show-modal>m</button><dialog id=x></dialog>
<button commandfor=p command=toggle-popover>p</button><div id=p popover></div><button commandfor=x command=--custom>c</button>|}
       "ux.disclosures"

let%test "media: autoplay starts muted" =
  says "<video autoplay src=a.mp4></video>" "ux.media" "plays on its own"
  && quiet "<video autoplay muted src=a.mp4></video><audio controls src=a.mp3></audio>" "ux.media"
