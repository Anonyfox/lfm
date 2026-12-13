module V = Lfm_tmpl.Value
module C = Lfm_site.Config
open Lfm_base

type paper = { key : string; label : string; width : float; height : float; digital : bool }

let papers =
  [
    { key = "a4"; label = "A4"; width = 210.; height = 297.; digital = false };
    { key = "letter"; label = "US Letter"; width = 215.9; height = 279.4; digital = false };
    { key = "a5"; label = "A5"; width = 148.; height = 210.; digital = false };
    { key = "half-letter"; label = "Half Letter"; width = 139.7; height = 215.9; digital = false };
    { key = "tablet"; label = "Tablet"; width = 157.5; height = 210.; digital = true };
  ]

type t = { key : string; label : string; paper : paper; axes : (string * string) list }

let bad (c : C.t) message fix =
  Rule.report Base_rules.config_invalid ~at:(C.location c.origin) message ~fix

(* What an axis name or value may be: an axis is read as edition.<axis>; a value becomes a class on
   <html> and part of a file name. *)
let axis_name n =
  n <> ""
  && (match n.[0] with 'a' .. 'z' -> true | _ -> false)
  && String.for_all (function 'a' .. 'z' | '0' .. '9' | '_' -> true | _ -> false) n
  && not (List.mem n [ "key"; "label"; "paper" ])

let token v =
  v <> ""
  && String.for_all (function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false) v
  && v.[0] <> '-'
  && v.[String.length v - 1] <> '-'

(* Where Letter is the paper sold (CLDR's paperSize), by the tag's region: fr-CA and es-MX too. *)
let default_paper lang =
  match Lfm_base.Lang_tag.region lang with
  | Some
      ( "US" | "CA" | "MX" | "PH" | "CL" | "CO" | "CR" | "GT" | "NI" | "PA" | "PR" | "SV" | "VE"
      | "BZ" ) ->
      "letter"
  | _ -> "a4"

let strings (c : C.t) = match c.value with C.Array l -> l | _ -> []

let of_config ~lang (cfg : C.t option) =
  let field k = Option.bind cfg (fun c -> C.get c [ k ]) in
  let found = ref [] in
  let report d = found := d :: !found in
  (* Types are the schema's (Lfm_site.Schema); what they mean together is checked here. *)
  let paper_keys =
    match field "papers" with
    | None -> [ default_paper lang ]
    | Some c ->
        let keys =
          List.filter_map
            (fun (x : C.t) -> match x.value with C.String s -> Some (s, x) | _ -> None)
            (strings c)
        in
        if keys = [] then
          report
            (bad c "deliverables.printable.papers is empty."
               "List at least one paper, such as [\"a4\"].");
        let rec dedupe seen = function
          | [] -> []
          | (k, x) :: rest ->
              if List.mem k seen then (
                report
                  (bad x
                     (Printf.sprintf "The paper %s is listed twice." (Text.quote k))
                     "List each paper once.");
                dedupe seen rest)
              else k :: dedupe (k :: seen) rest
        in
        dedupe [] keys
  in
  let axes =
    match field "variants" with
    | Some { value = C.Object members; _ } ->
        List.filter_map
          (fun (name, (m : C.member)) ->
            if not (axis_name name) then (
              report
                (Rule.report Base_rules.config_invalid ~at:(C.location m.key_origin)
                   (Printf.sprintf "%s is not a variant name: the template reads it as edition.%s."
                      (Text.quote name) name)
                   ~fix:
                     "Name it in lowercase letters, digits and _, such as ink; not key, label or \
                      paper.");
              None)
            else
              let values =
                List.filter_map
                  (fun (x : C.t) ->
                    match x.value with
                    | C.String v when token v -> Some v
                    | C.String v ->
                        report
                          (bad x
                             (Printf.sprintf
                                "%s is not a variant value: it becomes a class on <html> and part \
                                 of the file name."
                                (Text.quote v))
                             "Write it in lowercase letters, digits and -, such as ink-saver.");
                        None
                    | _ -> None)
                  (strings m.v)
              in
              let unique = List.sort_uniq compare values in
              if List.length unique < List.length values then
                report
                  (bad m.v
                     (Printf.sprintf "The variant %s lists a value twice." name)
                     "List each value once.");
              if List.length (strings m.v) < 2 then
                report
                  (bad m.v
                     (Printf.sprintf
                        "The variant %s has fewer than two values, so it varies nothing." name)
                     "Give it two values or more, or remove it.");
              Some
                ( name,
                  List.fold_left
                    (fun acc v -> if List.mem v acc then acc else acc @ [ v ])
                    [] values ))
          members
    | _ -> []
  in
  (* A value used by two axes would be one class meaning two things. *)
  let all = List.concat_map snd axes in
  List.iter
    (fun v ->
      if List.length (List.filter (( = ) v) all) > 1 || List.mem v Lfm_site.Schema.papers then
        Option.iter
          (fun c ->
            report
              (bad c
                 (Printf.sprintf "%s names two things: a class on <html> must say one."
                    (Text.quote v))
                 "Give each variant value, and each paper, its own name."))
          (field "variants"))
    (List.sort_uniq compare all);
  if !found <> [] then Error (List.rev (List.sort_uniq compare !found))
  else
    let product =
      List.fold_left
        (fun acc (axis, values) ->
          List.concat_map (fun picks -> List.map (fun v -> picks @ [ (axis, v) ]) values) acc)
        [ [] ] axes
    in
    Ok
      (List.concat_map
         (fun pk ->
           let paper = List.find (fun (p : paper) -> p.key = pk) papers in
           List.map
             (fun picks ->
               {
                 key = String.concat "-" (pk :: List.map snd picks);
                 label = String.concat " · " (paper.label :: List.map snd picks);
                 paper;
                 axes = picks;
               })
             product)
         paper_keys)

let value e =
  V.Map
    ([
       ("key", V.Str e.key);
       ("label", V.Str e.label);
       ( "paper",
         V.Map
           [
             ("key", V.Str e.paper.key);
             ("label", V.Str e.paper.label);
             ("width", V.Float e.paper.width);
             ("height", V.Float e.paper.height);
             ("digital", V.Bool e.paper.digital);
           ] );
     ]
    @ List.map (fun (a, v) -> (a, V.Str v)) e.axes)

let classes e = e.paper.key :: List.map snd e.axes

let%fixture cfg json =
  match C.parse ~file:"lfm.json" json with
  | Ok c -> C.get c [ "deliverables"; "printable" ]
  | Error _ -> None

let%fixture keys ?(lang = "de") json =
  match of_config ~lang (cfg json) with
  | Ok es -> List.map (fun e -> e.key) es
  | Error ds -> List.map (fun (d : Diagnostic.t) -> "! " ^ d.message) ds

let%test "the paper list is the schema's" =
  List.map (fun (p : paper) -> p.key) papers = Lfm_site.Schema.papers

let%test "editions are every paper times every variant value, papers outermost" =
  keys
    {|{"deliverables":{"printable":{"papers":["a4","letter"],"variants":{"ink":["color","ink-saver"]}}}}|}
  = [ "a4-color"; "a4-ink-saver"; "letter-color"; "letter-ink-saver" ]
  && keys
       {|{"deliverables":{"printable":{"variants":{"ink":["color","mono"],"start":["monday","sunday"]}}}}|}
     = [ "a4-color-monday"; "a4-color-sunday"; "a4-mono-monday"; "a4-mono-sunday" ]

let%test "without papers: letter where it is sold (the US, Canada, Mexico), A4 elsewhere" =
  keys ~lang:"en-US" {|{"deliverables":{"printable":{}}}|} = [ "letter" ]
  && keys ~lang:"fr-CA" {|{}|} = [ "letter" ]
  && keys ~lang:"es_MX" {|{}|} = [ "letter" ]
  && keys ~lang:"es-ES" {|{}|} = [ "a4" ]
  && keys ~lang:"en-GB" {|{"deliverables":{"printable":{}}}|} = [ "a4" ]
  && keys ~lang:"de" {|{}|} = [ "a4" ]

let%test "the template sees the edition's paper and each axis by name; <html> gets them as classes"
    =
  match
    of_config ~lang:"de"
      (cfg
         {|{"deliverables":{"printable":{"papers":["tablet"],"variants":{"ink":["color","ink-saver"]}}}}|})
  with
  | Ok (_ :: e :: _) -> (
      classes e = [ "tablet"; "ink-saver" ]
      && e.label = "Tablet · ink-saver"
      &&
      match value e with
      | V.Map m -> (
          List.assoc "ink" m = V.Str "ink-saver"
          &&
          match List.assoc "paper" m with
          | V.Map p -> List.assoc "digital" p = V.Bool true
          | _ -> false)
      | _ -> false)
  | _ -> false

let%test "mistakes are findings at their key, with the fix" =
  keys {|{"deliverables":{"printable":{"papers":["a4","a4"]}}}|}
  = [ "! The paper \"a4\" is listed twice." ]
  && keys {|{"deliverables":{"printable":{"variants":{"Ink":["a","b"]}}}}|}
     = [ "! \"Ink\" is not a variant name: the template reads it as edition.Ink." ]
  && keys {|{"deliverables":{"printable":{"variants":{"ink":["color"]}}}}|}
     = [ "! The variant ink has fewer than two values, so it varies nothing." ]
  && keys {|{"deliverables":{"printable":{"variants":{"ink":["Color","b"]}}}}|}
     = [
         "! \"Color\" is not a variant value: it becomes a class on <html> and part of the file \
          name.";
       ]
  && keys {|{"deliverables":{"printable":{"variants":{"a":["x","y"],"b":["y","z"]}}}}|}
     = [ "! \"y\" names two things: a class on <html> must say one." ]
  && keys {|{"deliverables":{"printable":{"variants":{"size":["a4","big"]}}}}|}
     = [ "! \"a4\" names two things: a class on <html> must say one." ]
