(* design.machine (section 13): whether a page looks like what site generators make by default,
   from Design_features under the fitted model; and design.cross-page, sections that look the same
   on different pages, from perceptual hashes of the painted page. *)
open Lfm_base

let machine =
  Rule.define "design.machine" "The page does not look generated."
    ~help:
      "Errors when the page's look shares the measurable defaults of pages site generators and \
       language models build: an estimate from about thirty features of the page painted at the \
       desktop and of its styles (the colours it spends and where, gradients and soft blobs, flat \
       surfaces and empty stretches, centred heroes with two buttons, rows of identical cards, \
       sections repeating one layout, display type, faces, corners, shadows and glass), calibrated \
       so that about 1 % of human-made pages it never saw are flagged. Visitors recognise the \
       generated look and discount what it sells. Change the signals it names, as the concept \
       decides them: palette, type, form and layout from the subject. A flag is an estimate, not \
       proof."

let cross_page =
  Rule.define "design.cross-page" ~severity:Severity.Warning
    "Pages show their own sections, not the same ones."
    ~help:
      "Warns when a content section on one page looks the same as one on another page, painted at \
       the desktop and compared by a perceptual hash. Sections that look alike across pages read \
       as a template filled in, and visitors stop telling the pages apart. Give each page the \
       sections its subject needs; put what is truly shared in a component (_shared/), which is \
       left out."

type score = { logit : float; signals : string list }

(* The page's log-odds against the threshold, and the signals that weigh most, worded. *)
let score (m : Design_machine_model.t) x =
  let z = Array.mapi (fun k v -> (v -. m.mean.(k)) /. Float.max 1e-9 m.scale.(k)) x in
  let contrib = Array.mapi (fun k w -> (k, w *. z.(k))) m.weights in
  let logit = Array.fold_left (fun s (_, c) -> s +. c) m.bias contrib -. m.threshold in
  let top =
    Array.to_list contrib
    |> List.filter (fun (_, c) -> c > 0.25)
    |> List.sort (fun (_, a) (_, b) -> Float.compare b a)
    |> List.filteri (fun i _ -> i < 3)
    |> List.map (fun (k, _) ->
        let up, down = Design_features.words.(k) in
        if x.(k) >= m.human.(k) then up else down)
  in
  { logit; signals = top }

let check_page c =
  match Design_machine_model.fitted with
  | Some m when m.features = Design_features.names -> (
      match Design_features.of_page c with
      | None -> ()
      | Some x ->
          let s = score m x in
          if s.logit > 0. then
            Ctx.report c machine
              (Printf.sprintf "The page looks generated (%.0f of 100)%s."
                 (100. /. (1. +. Float.exp (-.s.logit)))
                 (match s.signals with [] -> "" | l -> ": " ^ String.concat ", " l))
              ~fix:
                "Change what it names as the concept decides: palette, type, form and layout from \
                 the subject, not the generator's defaults.")
  | _ -> ()

let checks =
  [
    Check.page "design.machine" ~media:(Check.Screen "the look is judged as a screen paints it")
      [ machine ] (fun c -> if Styles.available c then check_page c);
  ]

(* Each content section's hash, painted at the desktop: what design.cross-page compares. Sections
   from shared components and short ones are left out. *)
let looks c =
  match Ctx.styles c with
  | None -> []
  | Some st -> (
      match Lfm_native.Style.painted st with
      | None -> []
      | Some (w, h, rgb) ->
          let px = Pixels.v ~width:w ~height:h rgb in
          let secs : Sections.t = Ctx.Fact.get c Sections.fact in
          let regs = Shape.registers c in
          List.filter_map Fun.id
            (Array.to_list
               (Array.mapi
                  (fun k (r : Shape.registers) ->
                    let at = Ctx.location c (Some secs.list.(k).el) in
                    let shared =
                      Text.contains at.file "/_shared/"
                      || String.starts_with ~prefix:"_shared/" at.file
                    in
                    let f = r.frame in
                    let y = int_of_float (f.y *. 0.25) and hh = int_of_float (f.h *. 0.25) in
                    if shared || f.h < 160. || y + hh > h then None
                    else
                      Some
                        ( Pixels.phash px
                            ~x:(int_of_float (f.x *. 0.25))
                            ~y
                            ~w:(int_of_float (f.w *. 0.25))
                            ~h:hh,
                          secs.list.(k).heading,
                          at ))
                  regs)))

(* ── Tests ── *)

let%fixture model () =
  let n = Array.length Design_features.names in
  {
    Design_machine_model.features = Design_features.names;
    mean = Array.make n 0.;
    scale = Array.make n 1.;
    human = Array.make n 0.;
    weights = Array.init n (fun k -> if k = 0 then 2. else 0.);
    bias = 0.;
    threshold = 1.;
  }

let%test "a page above the threshold is named by the signals that weigh, in their direction" =
  let n = Array.length Design_features.names in
  let above = score (model ()) (Array.init n (fun k -> if k = 0 then 3. else 0.)) in
  let below = score (model ()) (Array.make n 0.) in
  above.logit = 5.
  && above.signals = [ fst Design_features.words.(0) ]
  && below.logit = -1. && below.signals = []

let%test "the fitted model reads the features lfm counts, in their order" =
  match Design_machine_model.fitted with
  | Some m -> m.features = Design_features.names && Array.length m.weights = Array.length m.features
  | None -> false

let%test "painted sections start at 160 px and exclude only shared sources" =
  let page =
    Probe.page ~styled:true
      {|<!doctype html><html><head><style>
        body,h2 {margin:0} section {height:160px;background:#ccd}
        section:first-child {height:159px}
      </style></head><body><main>
      <section><h2>Short</h2></section><section><h2>Limit</h2></section>
      </main></body></html>|}
  in
  let context file =
    let at _ = { Lfm_html.Html.file; line = 7 } in
    Ctx.make { page with at = Some at }
  in
  let local = context "about/page.html" in
  let heights =
    Array.to_list (Array.map (fun (r : Shape.registers) -> r.frame.h) (Shape.registers local))
  in
  heights = [ 159.; 160. ]
  && (match looks local with
    | [ (_, "Limit", at) ] -> at = Diagnostic.file ~line:7 "about/page.html"
    | _ -> false)
  && looks (context "_shared/banner/banner.html") = []
  && looks (context "site/_shared/banner/banner.html") = []
  && List.length (looks (context "site/not_shared/banner.html")) = 1
