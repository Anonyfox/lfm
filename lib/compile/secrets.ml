open Lfm_base
module Config = Lfm_site.Config
module C = Lfm_check.Commerce_rules

let config = Stage.create ()
let scanned = Stage.create ()

let scan ?(par = Lfm_par.sequential) ~configs ~template ~body outputs =
  let found = Hashtbl.create 4 in
  let report (at : Diagnostic.location) =
    if Hashtbl.mem found at then None
    else (
      Hashtbl.replace found at ();
      Some (Rule.report C.secrets ~at C.secret_message ~fix:C.secret_fix))
  in
  let in_config =
    let locations =
      Stage.get config "" configs @@ fun () ->
      List.concat_map
        (fun c ->
          List.filter_map
            (fun (_, (v : Config.t)) ->
              match v.value with
              | String s when C.secret_at s <> None -> Some (Config.location v.origin)
              | _ -> None)
            (Config.flatten c))
        configs
    in
    List.filter_map report locations
  in
  (* Files are scanned on [par]; findings are made in order, each place once. *)
  let places =
    Lfm_par.map ~light:true par
      (fun (o : Output.t) ->
        if not (Ext.text o.path) then None
        else
          match
            Option.bind (body o) (fun b ->
                Option.map
                  (fun at -> (b, at))
                  (Stage.get scanned o.path b (fun () -> C.secret_at b)))
          with
          | None -> None
          | Some (b, at) -> (
              match template o.path with
              | Some file -> Some (Diagnostic.file file)
              | None ->
                  let line = ref 1 in
                  String.iteri (fun k ch -> if k < at && ch = '\n' then incr line) b;
                  Some (Diagnostic.file ~line:!line o.path)))
      outputs
  in
  in_config @ List.filter_map (fun p -> Option.bind p report) places
