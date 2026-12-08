(* What a phone downloads for the page (390 px wide, 844 tall, two device pixels per CSS pixel): the
   srcset candidate the browser picks for each image's laid-out width, posters, CSS backgrounds,
   videos, scripts and stylesheets, each file once, and which of them the first screen needs. *)
open Lfm_base

type kind = Css | Js | Image | Video

type item = {
  url : string;  (** Absolute; [""] for inline code. *)
  el : int;  (** The element that loads it. *)
  kind : kind;
  bytes : int option;  (** [None]: not a file lfm knows (another origin). *)
  pixels : (int * int) option;
  first : bool;  (** On the first screen: the browser needs it before anything else shows. *)
}

type t = {
  items : item list;  (** In document order; inline code is one item per element. *)
  candidates : (int * string list) list;
      (** Each image element's every candidate, absolute, whichever the phone picks. *)
}

let viewport_height = 844.
let dpr = 2.

(* HTML elements by interned tag: an integer compare, and a misspelt name fails at start-up. *)
let t_picture = Tag.v "picture"
let t_source = Tag.v "source"
let attr d i k = Option.value ~default:"" (Dom.attr d i k)

let js_type t =
  match String.lowercase_ascii (String.trim t) with
  | "" | "module" | "text/javascript" | "application/javascript" -> true
  | _ -> false

(* srcset as (url, w, x) candidates. *)
let srcset s =
  List.filter_map
    (fun part ->
      match A11y.words part with
      | [] -> None
      | u :: rest ->
          let w, x =
            match rest with
            | [ d ] when String.ends_with ~suffix:"w" d ->
                (float_of_string_opt (String.sub d 0 (String.length d - 1)), None)
            | [ d ] when String.ends_with ~suffix:"x" d ->
                (None, float_of_string_opt (String.sub d 0 (String.length d - 1)))
            | _ -> (None, Some 1.)
          in
          Some (u, w, x))
    (String.split_on_char ',' s)

(* The candidate a browser picks for a slot [slot] CSS pixels wide: the smallest that covers it at
   the device's density, else the largest. *)
let pick ~slot src set =
  let set =
    if src <> "" && not (List.exists (fun (_, _, x) -> x = Some 1.) set) then
      (src, None, Some 1.) :: set
    else set
  in
  let need_w = slot *. dpr in
  let by_w = List.filter_map (fun (u, w, _) -> Option.map (fun w -> (w, u)) w) set in
  let by_x = List.filter_map (fun (u, _, x) -> Option.map (fun x -> (x, u)) x) set in
  let choose need l =
    match List.sort compare (List.filter (fun (v, _) -> v >= need) l) with
    | (_, u) :: _ -> Some u
    | [] -> ( match List.rev (List.sort compare l) with (_, u) :: _ -> Some u | [] -> None)
  in
  if by_w <> [] && slot > 0. then choose need_w by_w
  else if by_w <> [] then choose infinity by_w
  else match choose dpr by_x with Some u -> Some u | None -> if src = "" then None else Some src

(* A <source media> the phone matches: one (min-width|max-width: Npx) condition, or none. *)
let phone_matches media =
  let m = String.lowercase_ascii (String.trim media) in
  if m = "" then true
  else
    let num k =
      match String.index_from_opt m k ':' with
      | Some c -> (
          let rest = String.sub m (c + 1) (String.length m - c - 1) in
          let digits = String.concat "" (List.filter (( <> ) "") (String.split_on_char ' ' rest)) in
          match String.index_opt digits 'p' with
          | Some p -> float_of_string_opt (String.sub digits 0 p)
          | None -> None)
      | None -> None
    in
    match (Text.find m "min-width", Text.find m "max-width") with
    | Some k, None -> ( match num k with Some v -> 390. >= v | None -> false)
    | None, Some k -> ( match num k with Some v -> 390. <= v | None -> false)
    | _ -> false

(* The slot width the browser picks a [w] candidate for, from [sizes] (the first entry whose condition
   the phone meets; [100vw] when none is given), or the laid-out width for [sizes="auto"]. *)
let slot ~laid_out sizes =
  let length v =
    let v = String.trim v in
    if String.ends_with ~suffix:"vw" v then
      Option.map (fun x -> x *. 3.9) (float_of_string_opt (String.sub v 0 (String.length v - 2)))
    else if String.ends_with ~suffix:"px" v then
      float_of_string_opt (String.sub v 0 (String.length v - 2))
    else None
  in
  if Text.equal_ci (String.trim sizes) "auto" then laid_out ()
  else
    let entries = List.map String.trim (String.split_on_char ',' sizes) in
    let rec go = function
      | [] -> 390.
      | e :: rest -> (
          match String.rindex_opt e ')' with
          | Some k ->
              if phone_matches (String.sub e 0 (k + 1)) then
                match length (String.sub e (k + 1) (String.length e - k - 1)) with
                | Some v -> v
                | None -> go rest
              else go rest
          | None -> ( match length e with Some v -> v | None -> go rest))
    in
    if String.trim sizes = "" then 390. else go entries

let image_type t =
  match String.lowercase_ascii (String.trim t) with
  | "" | "image/webp" | "image/avif" | "image/jpeg" | "image/png" | "image/gif" | "image/svg+xml" ->
      true
  | _ -> false

let urls_in v =
  let rec from k acc =
    match Text.find ~from:k v "url(" with
    | None -> List.rev acc
    | Some j -> (
        match String.index_from_opt v (j + 4) ')' with
        | None -> List.rev acc
        | Some e ->
            let u = String.trim (String.sub v (j + 4) (e - j - 4)) in
            let n = String.length u in
            let u = if n >= 2 && (u.[0] = '"' || u.[0] = '\'') then String.sub u 1 (n - 2) else u in
            from (e + 1) (u :: acc))
  in
  from 0 []

let compute c =
  let d = Ctx.dom c in
  let page = Ctx.page c in
  let styled = Styles.available c in
  let base_url =
    match Styles.base c with
    | Some b -> b
    | None -> Option.value ~default:"https://lfm.invalid/" (Page.base page)
  in
  let base = Result.to_option (Href.parse base_url) in
  let resolve u =
    match base with
    | Some b -> (
        match Href.parse ~base:b (String.trim u) with
        | Ok h -> Some (Href.href (Href.without_fragment h))
        | Error _ -> None)
    | None -> None
  in
  let sections = lazy (Ctx.Fact.get c Sections.fact) in
  let first i =
    if styled then
      Styles.rendered c Styles.phone i
      &&
      let _, y, _, _ = Styles.box c Styles.phone i in
      y < viewport_height
    else (Lazy.force sections).of_el.(i) = 0
  in
  let items = ref [] and seen = Hashtbl.create 16 and candidates = ref [] in
  let add ?(first_too = true) el kind u =
    if
      (not (String.starts_with ~prefix:"data:" (String.lowercase_ascii (String.trim u))))
      && String.trim u <> ""
    then
      match resolve u with
      | Some url when not (Hashtbl.mem seen url) ->
          Hashtbl.replace seen url ();
          let f = page.shipped url in
          items :=
            {
              url;
              el;
              kind;
              bytes = Option.map (fun (f : Page.shipped) -> f.bytes) f;
              pixels = Option.bind f (fun f -> f.pixels);
              first = first_too && first el;
            }
            :: !items
      | _ -> ()
  in
  let inline el kind n =
    items := { url = ""; el; kind; bytes = Some n; pixels = None; first = first el } :: !items
  in
  for i = 0 to Dom.length d - 1 do
    if (not (Dom.in_template d i)) && not (Dom.foreign d i) then
      match Dom.name d i with
      | "style" -> inline i Css (String.length (Dom.raw d i))
      | "script" when js_type (attr d i "type") -> (
          match Dom.attr d i "src" with
          | Some src -> add i Js src
          | None -> inline i Js (String.length (Dom.raw d i)))
      | "link" when List.exists (Text.equal_ci "stylesheet") (A11y.words (attr d i "rel")) ->
          add i Css (attr d i "href")
      | "img" ->
          let lazy_ = Text.equal_ci (attr d i "loading") "lazy" in
          let shown = (not styled) || Styles.rendered c Styles.phone i in
          (* A lazy image outside the layout never loads; any other image does. *)
          if shown || not lazy_ then begin
            let slot_of sizes = slot sizes ~laid_out:(fun () -> 390.) in
            let slot =
              slot (attr d i "sizes") ~laid_out:(fun () ->
                  if styled then
                    let _, _, w, _ = Styles.box c Styles.phone i in
                    if w > 0. then w else 390.
                  else 390.)
            in
            let p = Dom.parent d i in
            let sources =
              if p >= 0 && Dom.is d p t_picture then
                let rec go k acc =
                  if k < 0 || k = i then List.rev acc
                  else go (Dom.next_sibling d k) (if Dom.is d k t_source then k :: acc else acc)
                in
                go (Dom.first_child d p) []
              else []
            in
            let all =
              List.concat_map
                (fun k -> List.map (fun (u, _, _) -> u) (srcset (attr d k "srcset")))
                (sources @ [ i ])
              @ [ attr d i "src" ]
            in
            candidates :=
              (i, List.filter_map (fun u -> if u = "" then None else resolve u) all) :: !candidates;
            let from =
              match
                List.find_opt
                  (fun k -> phone_matches (attr d k "media") && image_type (attr d k "type"))
                  sources
              with
              | Some k ->
                  let slot = if Dom.has d k "sizes" then slot_of (attr d k "sizes") else slot in
                  pick ~slot "" (srcset (attr d k "srcset"))
              | None -> pick ~slot (attr d i "src") (srcset (attr d i "srcset"))
            in
            Option.iter (add i Image) from
          end
      | "video" ->
          add i Image (attr d i "poster");
          let eager = Dom.has d i "autoplay" || Text.equal_ci (attr d i "preload") "auto" in
          let src =
            match Dom.attr d i "src" with
            | Some s -> Some s
            | None ->
                let rec go k =
                  if k < 0 then None
                  else if Dom.is d k t_source then Dom.attr d k "src"
                  else go (Dom.next_sibling d k)
                in
                go (Dom.first_child d i)
          in
          Option.iter (add ~first_too:eager i Video) src
      | _ -> ()
  done;
  (* CSS backgrounds the phone paints. *)
  if styled then
    for i = 0 to Dom.length d - 1 do
      if Styles.rendered c Styles.phone i then
        let bg = Styles.get c Styles.phone i Styles.Background_image in
        if Text.contains bg "url(" then List.iter (add i Image) (urls_in bg)
    done;
  { items = List.rev !items; candidates = List.rev !candidates }

let fact = Ctx.Fact.v "transfer" compute

let total t kind ?(first = false) () =
  List.fold_left
    (fun n it ->
      if it.kind = kind && ((not first) || it.first) then n + Option.value ~default:0 it.bytes
      else n)
    0 t.items

let first_screen t =
  List.fold_left
    (fun n it ->
      if it.first && (it.kind = Image || it.kind = Video) then n + Option.value ~default:0 it.bytes
      else n)
    0 t.items

(* ── Tests ── *)

let%test "the phone's candidate: covers the slot at twice its width, else the largest" =
  let set = srcset "a.webp 400w, b.webp 800w, c.webp 1600w" in
  pick ~slot:390. "a.webp" set = Some "b.webp"
  && pick ~slot:900. "a.webp" set = Some "c.webp"
  && pick ~slot:100. "" set = Some "a.webp"
  && pick ~slot:0. "s.png" (srcset "s.png 1x, s2.png 2x") = Some "s2.png"
  && pick ~slot:0. "s.png" [] = Some "s.png"
  && slot ~laid_out:(fun () -> 0.) "" = 390.
  && slot ~laid_out:(fun () -> 0.) "(min-width: 800px) 50vw, 150px" = 150.
  && slot ~laid_out:(fun () -> 0.) "(max-width: 600px) 100vw, 50vw" = 390.
  && slot ~laid_out:(fun () -> 120.) "auto" = 120.
  && phone_matches "(max-width: 600px)"
  && (not (phone_matches "(min-width: 800px)"))
  && not (phone_matches "print")
