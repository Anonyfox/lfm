(* ── The package check ── *)

module P = Lfm_office.Package_check

let fault = "This is lfm's fault: report it with the deck."

(* Relationships of a part by type suffix, as (id, resolved target). *)
let rels_of (p : P.package) source kind =
  let rels_name =
    let dir = Filename.dirname source and base = Filename.basename source in
    (if dir = "." then "" else dir ^ "/") ^ "_rels/" ^ base ^ ".rels"
  in
  match P.part p rels_name with
  | None -> []
  | Some d ->
      List.filter_map
        (fun (n, a) ->
          if P.local n <> "Relationship" then None
          else
            let ty = Option.value (List.assoc_opt "Type" a) ~default:"" in
            let id = Option.value (List.assoc_opt "Id" a) ~default:"" in
            if String.ends_with ~suffix:("/" ^ kind) ty then
              Option.map (fun (t, _) -> (id, t)) (P.relationship p ~source id)
            else None)
        (P.tags d)

let deck_refs (p : P.package) add =
  match P.part p "ppt/presentation.xml" with
  | None -> add "The package has no ppt/presentation.xml."
  | Some pres ->
      let t = P.tags pres in
      let target id = Option.map fst (P.relationship p ~source:"ppt/presentation.xml" id) in
      let rid a =
        List.find_map (fun (k, v) -> if P.local k = "id" && k <> "id" then Some v else None) a
      in
      let kind_of path =
        if String.starts_with ~prefix:"ppt/slides/" path then "slide"
        else if String.starts_with ~prefix:"ppt/slideMasters/" path then "slideMaster"
        else if String.starts_with ~prefix:"ppt/notesMasters/" path then "notesMaster"
        else if String.starts_with ~prefix:"ppt/fonts/" path then "font"
        else "other"
      in
      let seen = Hashtbl.create 16 in
      let expect what a =
        match Option.bind (rid a) target with
        | Some path when kind_of path = what -> Some path
        | Some path ->
            add (Printf.sprintf "ppt/presentation.xml: a %s entry points at %s." what path);
            None
        | None -> None (* a dangling id is reported already *)
      in
      let masters = ref [] and slides = ref [] in
      List.iter
        (fun (n, a) ->
          match P.local n with
          | "sldMasterId" ->
              Option.iter (fun m -> masters := m :: !masters) (expect "slideMaster" a)
          | "notesMasterId" -> ignore (expect "notesMaster" a)
          | "sldId" ->
              let id = Option.bind (List.assoc_opt "id" a) int_of_string_opt in
              (match id with
              | Some i when i >= 256 && not (Hashtbl.mem seen i) -> Hashtbl.replace seen i ()
              | _ ->
                  add
                    (Printf.sprintf
                       "ppt/presentation.xml: the slide id %s is not unique or below 256."
                       (Option.value (List.assoc_opt "id" a) ~default:"")));
              Option.iter (fun s -> slides := s :: !slides) (expect "slide" a)
          | "regular" | "bold" | "italic" | "boldItalic" -> (
              match expect "font" a with
              | None -> ()
              | Some path -> (
                  match Hashtbl.find_opt p.names path with
                  | None -> ()
                  | Some h ->
                      let ok =
                        match P.head h 36 with
                        | Some d ->
                            String.length d = 36
                            && Int32.to_int (String.get_int32_le d 0) = h.size
                            && String.get_int32_le d 8 = 0x00020001l
                            && String.get_uint16_le d 34 = 0x504C
                        | None -> false
                      in
                      if not ok then
                        add
                          (Printf.sprintf "%s is no Embedded OpenType font PowerPoint reads." path))
              )
          | _ -> ())
        t;
      if !masters = [] then add "ppt/presentation.xml names no slide master.";
      (* Every slide on a layout of a master, with its notes. *)
      List.iter
        (fun s ->
          (match rels_of p s "slideLayout" with
          | [ (_, l) ] -> (
              match rels_of p l "slideMaster" with
              | [ (_, m) ] when List.mem m !masters -> ()
              | _ -> add (Printf.sprintf "%s is not on a slide master of the presentation." l))
          | _ -> add (Printf.sprintf "%s has no single slide layout." s));
          match rels_of p s "notesSlide" with
          | [ (_, n) ] -> (
              match rels_of p n "slide" with
              | [ (_, back) ] when back = s -> ()
              | _ -> add (Printf.sprintf "%s does not point back at %s." n s))
          | _ -> add (Printf.sprintf "%s has no notes page." s))
        (List.rev !slides);
      (* Every master's layouts listed and present. *)
      List.iter
        (fun m ->
          match P.part p m with
          | None -> ()
          | Some md ->
              let layouts = rels_of p m "slideLayout" in
              List.iter
                (fun (n, a) ->
                  if P.local n = "sldLayoutId" then
                    match rid a with
                    | Some id when List.mem_assoc id layouts -> ()
                    | _ -> add (Printf.sprintf "%s: a slide layout id names no layout." m))
                (P.tags md))
        !masters

let check ~rule ~file bytes =
  P.check ~format:Pptx ~app:"PowerPoint" ~rule ~fix:fault ~more:deck_refs ~file bytes
