(* The images a page shows, as concept.fidelity has always counted them, shared with
   images.generated so a row of the Imagery table and an image are matched on the same set. *)
open Lfm_base

type image = { key : string; src : string option; el : int option }

let size_attr v =
  let v = String.trim v in
  let v = if String.ends_with ~suffix:"px" v then String.sub v 0 (String.length v - 2) else v in
  Text.natural v

let unquote s =
  let s = String.trim s in
  let n = String.length s in
  if n >= 2 && (s.[0] = '"' || s.[0] = '\'') && s.[n - 1] = s.[0] then String.sub s 1 (n - 2) else s

let shown c =
  let d = Ctx.dom c in
  let n = Dom.length d in
  let styled = Styles.available c and variants = Styles.variants c in
  let visible i =
    (not (Dom.in_template d i))
    && (not (Dom.closed d i))
    &&
    if styled then List.exists (fun v -> Styles.rendered c v i) variants else not (Dom.hidden d i)
  in
  let seen = Hashtbl.create 16 and out = ref [] and canvases = ref 0 in
  let add key src el =
    if not (Hashtbl.mem seen key) then (
      Hashtbl.replace seen key ();
      out := { key; src; el } :: !out)
  in
  (* The share image counts as imagery the buyer sees. *)
  List.iter
    (fun k ->
      List.iter
        (fun i ->
          let v = Option.value ~default:"" (Dom.attr d i "content") in
          add v (if v = "" then None else Some v) None)
        (Head.meta c k))
    [ "og:image"; "twitter:image" ];
  for i = 0 to n - 1 do
    let name = Dom.name d i in
    if name <> "meta" && visible i then begin
      (match name with
      | ("img" | "video") when not (Dom.foreign d i) -> (
          match (Dom.attr d i "src", Dom.attr d i "poster") with
          | Some s, _ when s <> "" -> add s (Some s) (Some i)
          | _, Some p when p <> "" -> add p (Some p) (Some i)
          | _ -> add ("#" ^ string_of_int i) None (Some i))
      | "canvas" when not (Dom.foreign d i) -> incr canvases
      | "svg" when Dom.foreign d i && (Dom.parent d i < 0 || not (Dom.foreign d (Dom.parent d i)))
        -> (
          if Dom.has d i "viewBox" || Dom.has d i "width" then
            match Option.bind (Dom.attr d i "width") size_attr with
            | Some w when w < 64 -> ()
            | _ -> add ("#" ^ string_of_int i) None (Some i))
      | _ -> ());
      if styled then
        let bg = Styles.get c Styles.phone i Styles.Background_image in
        let rec urls k =
          match Text.find ~from:k bg "url(" with
          | Some j ->
              let e = Option.value ~default:(String.length bg) (String.index_from_opt bg j ')') in
              let u = String.sub bg (j + 4) (e - j - 4) in
              add ("url:" ^ u) (Some (unquote u)) (Some i);
              urls (e + 1)
          | None -> ()
        in
        urls 0
    end
  done;
  (List.rev !out, !canvases)

(* The caption of the figure an element sits in. *)
let caption d i =
  let rec up j =
    if j < 0 then None else if Dom.name d j = "figure" then Some j else up (Dom.parent d j)
  in
  match up i with
  | None -> ""
  | Some f ->
      let n = Dom.length d in
      let last = Dom.last d f in
      let rec find j =
        if j > last || j >= n then ""
        else if Dom.name d j = "figcaption" then Dom.text d j
        else find (j + 1)
      in
      find (f + 1)

let described c (im : image) =
  let d = Ctx.dom c in
  match im.el with
  | None ->
      String.concat " "
        (List.filter_map (fun i -> Dom.attr d i "content") (Head.meta c "og:image:alt"))
  | Some i ->
      let alt =
        match Dom.name d i with
        | "img" -> Option.value ~default:"" (Dom.attr d i "alt")
        | _ -> Option.value ~default:"" (Dom.attr d i "aria-label")
      in
      String.trim (alt ^ " " ^ caption d i)

let words c (im : image) =
  let d = Ctx.dom c in
  let file =
    match im.src with
    | Some s ->
        let path = match String.index_opt s '?' with Some q -> String.sub s 0 q | None -> s in
        Filename.remove_extension (Filename.basename path)
    | None -> ""
  in
  let title =
    match im.el with Some i -> Option.value ~default:"" (Dom.attr d i "title") | None -> ""
  in
  Lfm_lang.Split.words
    (Lfm_lang.Split.normalise (String.concat " " [ file; described c im; title ]))
