(* The style model as checks read it: Blitz's answer, aligned with the page's Dom. *)

type prop =
  | Display
  | Visibility
  | Opacity
  | Position
  | Z_index
  | Color
  | Background_color
  | Background_image
  | Background_clip
  | Background_size
  | Background_repeat
  | Font_family
  | Font_size
  | Font_weight
  | Font_style
  | Letter_spacing
  | Text_transform
  | Text_align
  | Text_shadow
  | Box_shadow
  | Border_radius_top_left
  | Border_radius_bottom_right
  | Border_left_width
  | Border_left_style
  | Border_left_color
  | Border_top_width
  | Border_right_width
  | Border_bottom_width
  | Backdrop_filter
  | Filter
  | Transform
  | Clip_path
  | Overflow_x
  | Overflow_y
  | Animation_name
  | Animation_duration
  | Animation_iteration_count
  | Transition_property
  | Transition_duration
  | Text_fill_color
  | Mask_image
  | Scroll_behavior
  | Fill
  | Stroke
  | Padding_left
  | Mask_size
  | Mask_repeat
  | Content
  | Top
  | Bottom
  | Mix_blend_mode
  | Padding_top
  | Padding_bottom
  | Color_scheme
  | Grid_template_columns
  | Grid_template_rows
  | Text_decoration_line
  | Object_fit
  | Will_change

(* The engine's property index of each prop: its position in [names]. *)
let index = function
  | Display -> 0
  | Visibility -> 1
  | Opacity -> 2
  | Position -> 3
  | Z_index -> 4
  | Color -> 5
  | Background_color -> 6
  | Background_image -> 7
  | Background_clip -> 8
  | Background_size -> 9
  | Background_repeat -> 10
  | Font_family -> 11
  | Font_size -> 12
  | Font_weight -> 13
  | Font_style -> 14
  | Letter_spacing -> 15
  | Text_transform -> 16
  | Text_align -> 17
  | Text_shadow -> 18
  | Box_shadow -> 19
  | Border_radius_top_left -> 20
  | Border_radius_bottom_right -> 21
  | Border_left_width -> 22
  | Border_left_style -> 23
  | Border_left_color -> 24
  | Border_top_width -> 25
  | Border_right_width -> 26
  | Border_bottom_width -> 27
  | Backdrop_filter -> 28
  | Filter -> 29
  | Transform -> 30
  | Clip_path -> 31
  | Overflow_x -> 32
  | Overflow_y -> 33
  | Animation_name -> 34
  | Animation_duration -> 35
  | Animation_iteration_count -> 36
  | Transition_property -> 37
  | Transition_duration -> 38
  | Text_fill_color -> 39
  | Mask_image -> 40
  | Scroll_behavior -> 41
  | Fill -> 42
  | Stroke -> 43
  | Padding_left -> 44
  | Mask_size -> 45
  | Mask_repeat -> 46
  | Content -> 47
  | Top -> 48
  | Bottom -> 49
  | Mix_blend_mode -> 50
  | Padding_top -> 51
  | Padding_bottom -> 52
  | Color_scheme -> 53
  | Grid_template_columns -> 54
  | Grid_template_rows -> 55
  | Text_decoration_line -> 56
  | Object_fit -> 57
  | Will_change -> 58

(* Each prop's CSS name. *)
let name = function
  | Display -> "display"
  | Visibility -> "visibility"
  | Opacity -> "opacity"
  | Position -> "position"
  | Z_index -> "z-index"
  | Color -> "color"
  | Background_color -> "background-color"
  | Background_image -> "background-image"
  | Background_clip -> "background-clip"
  | Background_size -> "background-size"
  | Background_repeat -> "background-repeat"
  | Font_family -> "font-family"
  | Font_size -> "font-size"
  | Font_weight -> "font-weight"
  | Font_style -> "font-style"
  | Letter_spacing -> "letter-spacing"
  | Text_transform -> "text-transform"
  | Text_align -> "text-align"
  | Text_shadow -> "text-shadow"
  | Box_shadow -> "box-shadow"
  | Border_radius_top_left -> "border-top-left-radius"
  | Border_radius_bottom_right -> "border-bottom-right-radius"
  | Border_left_width -> "border-left-width"
  | Border_left_style -> "border-left-style"
  | Border_left_color -> "border-left-color"
  | Border_top_width -> "border-top-width"
  | Border_right_width -> "border-right-width"
  | Border_bottom_width -> "border-bottom-width"
  | Backdrop_filter -> "backdrop-filter"
  | Filter -> "filter"
  | Transform -> "transform"
  | Clip_path -> "clip-path"
  | Overflow_x -> "overflow-x"
  | Overflow_y -> "overflow-y"
  | Animation_name -> "animation-name"
  | Animation_duration -> "animation-duration"
  | Animation_iteration_count -> "animation-iteration-count"
  | Transition_property -> "transition-property"
  | Transition_duration -> "transition-duration"
  | Text_fill_color -> "-webkit-text-fill-color"
  | Mask_image -> "mask-image"
  | Scroll_behavior -> "scroll-behavior"
  | Fill -> "fill"
  | Stroke -> "stroke"
  | Padding_left -> "padding-left"
  | Mask_size -> "mask-size"
  | Mask_repeat -> "mask-repeat"
  | Content -> "content"
  | Top -> "top"
  | Bottom -> "bottom"
  | Mix_blend_mode -> "mix-blend-mode"
  | Padding_top -> "padding-top"
  | Padding_bottom -> "padding-bottom"
  | Color_scheme -> "color-scheme"
  | Grid_template_columns -> "grid-template-columns"
  | Grid_template_rows -> "grid-template-rows"
  | Text_decoration_line -> "text-decoration-line"
  | Object_fit -> "object-fit"
  | Will_change -> "will-change"

(* Every prop, in the engine's order. *)
let props =
  [
    Display;
    Visibility;
    Opacity;
    Position;
    Z_index;
    Color;
    Background_color;
    Background_image;
    Background_clip;
    Background_size;
    Background_repeat;
    Font_family;
    Font_size;
    Font_weight;
    Font_style;
    Letter_spacing;
    Text_transform;
    Text_align;
    Text_shadow;
    Box_shadow;
    Border_radius_top_left;
    Border_radius_bottom_right;
    Border_left_width;
    Border_left_style;
    Border_left_color;
    Border_top_width;
    Border_right_width;
    Border_bottom_width;
    Backdrop_filter;
    Filter;
    Transform;
    Clip_path;
    Overflow_x;
    Overflow_y;
    Animation_name;
    Animation_duration;
    Animation_iteration_count;
    Transition_property;
    Transition_duration;
    Text_fill_color;
    Mask_image;
    Scroll_behavior;
    Fill;
    Stroke;
    Padding_left;
    Mask_size;
    Mask_repeat;
    Content;
    Top;
    Bottom;
    Mix_blend_mode;
    Padding_top;
    Padding_bottom;
    Color_scheme;
    Grid_template_columns;
    Grid_template_rows;
    Text_decoration_line;
    Object_fit;
    Will_change;
  ]

let names = List.map name props

type viewport = Phone | Tablet | Desktop
type variant = Screen of { viewport : viewport; dark : bool } | Reduced

let all =
  List.concat_map
    (fun dark -> List.map (fun viewport -> Screen { viewport; dark }) [ Phone; Tablet; Desktop ])
    [ false; true ]

let phone = Screen { viewport = Phone; dark = false }
let reduced = Reduced
let dark = function Screen { dark; _ } -> dark | Reduced -> false
let screen = function Screen { viewport; _ } -> viewport | Reduced -> Phone

let size v =
  match
    List.nth_opt Lfm_native.Style.viewports
      (match screen v with Phone -> 0 | Tablet -> 1 | Desktop -> 2)
  with
  | Some wh -> wh
  | None -> (390, 844)

(* The engine's variant index: each viewport in light (0 to 2), then in dark (3 to 5), then the
   phone in light with reduced motion (6). *)
let variant = function
  | Reduced -> 6
  | Screen { viewport; dark } -> (
      (if dark then 3 else 0) + match viewport with Phone -> 0 | Tablet -> 1 | Desktop -> 2)

let variant_index = variant

module S = Lfm_native.Style

let layout c v =
  match Ctx.styles c with Some d -> S.layout d ~variant:(variant v) | None -> variant v

let variants c =
  List.fold_left
    (fun kept v -> if List.exists (fun k -> layout c k = layout c v) kept then kept else v :: kept)
    []
    (if Ctx.paper c <> None then [ phone ] else all)
  |> List.rev

let available c = Ctx.styles c <> None
let script c = Option.bind (Ctx.styles c) S.script
let animation c name = Option.bind (Ctx.styles c) (fun d -> S.animation d name)

let get c v i p =
  match Ctx.styles c with Some d -> S.value d ~variant:(variant v) i (index p) | None -> ""

let row c v i = match Ctx.styles c with Some d -> S.row d ~variant:(variant v) i | None -> -1

let by_row c rows v i f =
  let r = row c v i in
  r >= 0
  &&
  match Lfm_base.Ints.Tbl.find_opt rows r with
  | Some x -> x
  | None ->
      let x = f () in
      Lfm_base.Ints.Tbl.add rows r x;
      x

let rendered c v i =
  match Ctx.styles c with Some d -> S.rendered d ~variant:(variant v) i | None -> true

let faces c = match Ctx.styles c with Some d -> S.faces d | None -> []
let base c = Option.map S.base (Ctx.styles c)
let custom c = match Ctx.styles c with Some d -> S.custom d | None -> []

let box c v i =
  match Ctx.styles c with Some d -> S.box d ~variant:(variant v) i | None -> (0., 0., 0., 0.)

let box_y c v i =
  match Ctx.styles c with Some d -> S.box_at d ~variant:(variant v) i 1 | None -> 0.

let box_h c v i =
  match Ctx.styles c with Some d -> S.box_at d ~variant:(variant v) i 3 | None -> 0.

let covers c v i x y =
  match Ctx.styles c with
  | Some d -> S.covers d ~variant:(variant v) i x y
  | None -> x = 0. && y = 0.

let paint c v i = match Ctx.styles c with Some d -> S.paint d ~variant:(variant v) i | None -> -1
let texts c v = match Ctx.styles c with Some d -> S.texts d ~variant:(variant v) | None -> [||]
let scale c v i = match Ctx.styles c with Some d -> S.scale d ~variant:(variant v) i | None -> 1.
let hover_lifted c = match Ctx.styles c with Some d -> S.hover_lifted d | None -> (0, None)

type pseudo = S.pseudo = Before | After

let pseudo_get c v i k p =
  match Ctx.styles c with
  | Some d -> S.pseudo_value d ~variant:(variant v) i k (index p)
  | None -> ""

let pseudo_rendered c v i k =
  match Ctx.styles c with Some d -> S.pseudo_row d ~variant:(variant v) i k >= 0 | None -> false

let pseudo_box c v i k =
  match Ctx.styles c with
  | Some d -> S.pseudo_box d ~variant:(variant v) i k
  | None -> (0., 0., 0., 0.)

let%test "every prop once, at its engine index, under its own name" =
  List.mapi (fun i p -> index p = i) props |> List.for_all Fun.id
  && List.length (List.sort_uniq compare names) = List.length props
  && List.nth names (index Color) = "color"
  && List.nth names (index Text_fill_color) = "-webkit-text-fill-color"

let%test
    "rules read each element's resolved values and boxes, per viewport and scheme [budget 150ms: \
     the style engine's first call sets up its fonts]" =
  let html =
    {|<style>h1{color:#c00;font-size:24px} @media (min-width:700px){h1{font-size:48px}} @media (prefers-color-scheme:dark){h1{color:#fff}}</style><h1>T</h1><p hidden>x</p>|}
  in
  let nodes =
    match Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = html; charset = None }) ] with
    | Ok [ ((), Ok d) ] -> d.nodes
    | _ -> failwith "parse"
  in
  let styles =
    match S.compute ~props:names [ ((), { S.html; base = "https://x.dev/"; sheets = [] }) ] with
    | Ok [ ((), Ok d) ] -> d
    | _ -> failwith "styles"
  in
  let c = Ctx.make (Page.v ~styles ~file:"p" ~bytes:html nodes) in
  let d = Ctx.dom c in
  let rec find i n = if Dom.name d i = n then i else find (i + 1) n in
  let h1 = find 0 "h1" and p = find 0 "p" in
  let _, _, w, _ = box c phone h1 in
  available c
  && get c phone h1 Color = "rgb(204, 0, 0)"
  && get c phone h1 Font_size = "24px"
  && get c (Screen { viewport = Desktop; dark = false }) h1 Font_size = "48px"
  && get c (Screen { viewport = Phone; dark = true }) h1 Color = "rgb(255, 255, 255)"
  && (not (rendered c phone p))
  && get c phone p Color = ""
  && w > 300.

let%test "elements a :hover rule lifts are counted once, from every rule that lifts them" =
  let html =
    "<style>.c:hover{transform:translateY(-4px)} .c:hover{translate:0 -2px} .b:hover{color:red} \
     .d:hover{transform:translateY(4px)} @media \
     (min-width:1px){.e:hover{transform:translate(0,-1px)}}</style><p class=c>1</p><p \
     class=c>2</p><p class=b>3</p><p class=d>4</p><p class=e>5</p>"
  in
  match S.compute ~props:names [ ((), { S.html; base = "https://x.dev/"; sheets = [] }) ] with
  | Ok [ ((), Ok d) ] -> (
      match S.hover_lifted d with 3, Some first -> S.name d first = "p" | _ -> false)
  | _ -> false
