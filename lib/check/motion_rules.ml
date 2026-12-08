(* The ux family's motion rules, read from the style model: a main heading that starts invisible,
   and movement that does not stop when the visitor asks for reduced motion. *)
open Lfm_base

let hidden_start =
  Rule.define "ux.hidden-start" ~severity:Severity.Warning
    "The main heading is visible without waiting for scripts or animation."
    ~help:
      "Warns when the first visible h1, or an element around it, computes to opacity 0 or \
       visibility hidden, or runs an animation whose first frame is invisible. Such headings wait \
       for a script or an animation, so slow phones, crawlers and visitors without JavaScript see \
       an empty first screen, and the largest paint comes late. Render the heading in its final \
       state, and animate without hiding it."

let reduced_motion =
  Rule.define "ux.reduced-motion" ~severity:Severity.Warning
    "What moves stops moving when the visitor asks for reduced motion."
    ~help:
      "Warns when an element still moves with prefers-reduced-motion: reduce: a keyframe animation \
       that changes a position or transform, a transform or position transition of 400 ms or more, \
       or smooth scrolling. Opacity and colour changes do not count. Visitors with vestibular \
       disorders set this preference because movement makes them ill. Add @media \
       (prefers-reduced-motion: reduce) with the reduced state the concept defines. A page whose \
       script checks the preference itself is trusted until scripts run in the checks."

let rules = [ hidden_start; reduced_motion ]

let names s =
  List.filter (fun n -> n <> "" && n <> "none") (List.map String.trim (String.split_on_char ',' s))

(* A computed time: "0.5s", "200ms". *)
let ms s =
  let s = String.trim s in
  let num t f = Option.map f (float_of_string_opt t) in
  if String.ends_with ~suffix:"ms" s then num (String.sub s 0 (String.length s - 2)) Fun.id
  else if String.ends_with ~suffix:"s" s then
    num (String.sub s 0 (String.length s - 1)) (fun x -> x *. 1000.)
  else None

(* The [i]-th of a computed list, repeating as CSS repeats lists. *)
let nth l i = match l with [] -> None | l -> Some (List.nth l (i mod List.length l))

let motion_props =
  [ "transform"; "translate"; "rotate"; "scale"; "offset"; "offset-path"; "offset-distance"; "top";
    "left"; "right"; "bottom"; "inset"; "inset-inline"; "inset-block"; "margin"; "margin-top";
    "margin-left"; "margin-right"; "margin-bottom"; "background-position" ]
[@@ocamlformat "disable"]

(* How an element moves in a variant, if it does. *)
let moves c v i =
  let get = Styles.get c v i in
  let d = Ctx.dom c in
  let durations p = List.map String.trim (String.split_on_char ',' (get p)) in
  let anim =
    let ds = durations Styles.Animation_duration in
    List.find_map
      (fun (k, n) ->
        match Styles.animation c n with
        | Some a
          when a.moves && match Option.bind (nth ds k) ms with Some t -> t > 0. | None -> true ->
            Some (Printf.sprintf "the animation %s" n)
        | _ -> None)
      (List.mapi (fun k n -> (k, n)) (names (get Styles.Animation_name)))
  in
  let transition () =
    let ds = durations Styles.Transition_duration in
    List.find_map
      (fun (k, p) ->
        if List.mem p motion_props then
          match Option.bind (nth ds k) ms with
          | Some t when t >= 400. -> Some (Printf.sprintf "a %g ms %s transition" t p)
          | _ -> None
        else None)
      (List.mapi
         (fun k p -> (k, p))
         (List.map String.trim (String.split_on_char ',' (get Styles.Transition_property))))
  in
  match anim with
  | Some _ -> anim
  | None -> (
      match transition () with
      | Some _ as t -> t
      | None ->
          if Dom.name d i = "html" && get Styles.Scroll_behavior = "smooth" then
            Some "smooth scrolling"
          else None)

(* Every script the page runs, inline or loaded. *)
let t_script = Tag.v "script"

let scripts c =
  let d = Ctx.dom c in
  List.concat_map
    (fun i ->
      if not (Dom.is d i t_script) then []
      else
        match Dom.attr d i "src" with
        | Some src -> Option.to_list (Ctx.asset_at c src)
        | None -> [ Dom.raw d i ])
    (List.init (Dom.length d) Fun.id)

let reduced_check =
  Check.page "ux.reduced-motion" [ reduced_motion ] (fun c ->
      let d = Ctx.dom c in
      if
        Styles.available c
        && not (List.exists (fun s -> Text.contains s "prefers-reduced-motion") (scripts c))
      then begin
        let still =
          List.filter_map
            (fun i ->
              if Styles.rendered c Styles.reduced i && not (Dom.in_template d i) then
                Option.map (fun what -> (i, what)) (moves c Styles.reduced i)
              else None)
            (List.init (Dom.length d) Fun.id)
        in
        match still with
        | [] -> ()
        | (first, _) :: _ ->
            let shown = List.filteri (fun k _ -> k < 3) still in
            let more = List.length still - List.length shown in
            Ctx.report c reduced_motion ~el:first
              (Printf.sprintf "With reduced motion asked for, the page still moves things: %s%s."
                 (String.concat "; "
                    (List.map
                       (fun (i, what) -> Printf.sprintf "%s on %s" what (Dom.label d i))
                       shown))
                 (if more > 0 then Printf.sprintf "; %d more" more else ""))
              ~fix:
                "Add @media (prefers-reduced-motion: reduce) { … } that stops or shortens the \
                 movement and keeps the content and state changes."
      end)

let hidden_check =
  Check.page ~explains:Layout_rules.headless "ux.hidden-start" [ hidden_start ] (fun c ->
      let d = Ctx.dom c in
      if Styles.available c then
        let rec first i =
          if i >= Dom.length d then None
          else if
            Dom.name d i = "h1"
            && (not (Dom.foreign d i))
            && (not (Dom.in_template d i))
            && Styles.rendered c Styles.phone i
          then Some i
          else first (i + 1)
        in
        match first 0 with
        | None -> ()
        | Some h1 ->
            let rec up n =
              if n < 0 || List.mem (Dom.name d n) [ "body"; "html" ] then ()
              else if Dom.reasoned d n then ()
              else
                let get = Styles.get c Styles.phone n in
                (* The animation first: Stylo applies its first frame, so the opacity it sets
                   shows too, and the animation is the cause to name. *)
                let cause =
                  match
                    List.find_map
                      (fun name ->
                        match Styles.animation c name with
                        | Some a when a.starts_hidden ->
                            Some ("the animation " ^ name ^ " starts invisible")
                        | _ -> None)
                      (names (get Styles.Animation_name))
                  with
                  | Some _ as a -> a
                  | None ->
                      if float_of_string_opt (get Styles.Opacity) = Some 0. then Some "opacity: 0"
                      else if get Styles.Visibility = "hidden" then Some "visibility: hidden"
                      else None
                in
                match cause with
                | Some cause ->
                    Ctx.report c hidden_start ~el:h1
                      (Printf.sprintf
                         "%s starts invisible (%s) and appears only when a script or animation \
                          runs."
                         (if n = h1 then "The main heading"
                          else "The main heading's container " ^ Dom.label d n)
                         cause)
                      ~fix:
                        "Render it in its final state; animate without hiding it, or start from a \
                         visible state."
                | None -> up (Dom.parent d n)
            in
            up h1)

let checks = [ hidden_check; reduced_check ]

(* ── Tests: through the real parser and style engine ── *)

let%fixture says s rule part = Probe.says ~styled:true checks s rule part
let%fixture quiet s rule = Probe.quiet ~styled:true checks s rule

let%test "hidden start: opacity, visibility or an invisible first frame, on the h1 or around it" =
  says "<style>h1{opacity:0}</style><h1>T</h1>" "ux.hidden-start"
    "The main heading starts invisible (opacity: 0)"
  && says "<style>.hero{visibility:hidden}</style><div class=hero><h1>T</h1></div>"
       "ux.hidden-start" "(visibility: hidden)"
  && says "<style>.hero{opacity:0}</style><div class=hero><h1>T</h1></div>" "ux.hidden-start"
       "container <div.hero>"
  && says "<style>@keyframes up{from{opacity:0}to{opacity:1}} h1{animation:up 1s}</style><h1>T</h1>"
       "ux.hidden-start" "the animation up starts invisible"
  && quiet
       "<style>@keyframes up{from{transform:translateY(4px)}to{transform:none}} h1{animation:up \
        1s}</style><h1>T</h1>"
       "ux.hidden-start"
  && quiet
       "<style>h1{opacity:0}</style><h1 data-reason=\"R12: the hero fades in on purpose\">T</h1>"
       "ux.hidden-start"
  && quiet "<h1>T</h1>" "ux.hidden-start"

let%test "a heading that starts hidden is one finding: the first screen's missing heading folds in"
    =
  let ids s = List.map fst (Probe.found ~styled:true (checks @ Layout_rules.checks) s) in
  let hidden = ids "<style>h1{opacity:0}</style><h1>T</h1><a href=/x>x</a>" in
  List.mem "ux.hidden-start" hidden
  && (not (List.mem "layout.first-screen" hidden))
  && List.mem "layout.first-screen"
       (ids "<div style=\"height:2000px\"></div><h1>T</h1><a href=/x>x</a>")

let%test "reduced motion: moving animations, slow transform transitions and smooth scrolling" =
  let moving =
    "<style>@keyframes slide{from{transform:translateX(-20px)}to{transform:none}} \
     .a{animation:slide 2s infinite}</style><div class=a>x</div>"
  in
  says moving "ux.reduced-motion" "the animation slide on <div.a>"
  && says "<style>.b{transition:transform .6s}</style><p class=b>x</p>" "ux.reduced-motion"
       "600 ms transform transition"
  && says "<style>html{scroll-behavior:smooth}</style><p>x" "ux.reduced-motion" "smooth scrolling"
  && quiet
       (moving ^ "<style>@media (prefers-reduced-motion: reduce){.a{animation:none}}</style>")
       "ux.reduced-motion"
  && quiet
       "<style>@media (prefers-reduced-motion: \
        no-preference){html{scroll-behavior:smooth}}</style><p>x"
       "ux.reduced-motion"
  && quiet "<style>.c{transition:opacity 1s, transform .2s}</style><p class=c>x</p>"
       "ux.reduced-motion"
  && quiet
       (moving
      ^ "<script>if (matchMedia('(prefers-reduced-motion: reduce)').matches) stop()</script>")
       "ux.reduced-motion"
