module Config = Lfm_site.Config

type t = {
  level : Lfm_base.Rule_id.t -> Lfm_check.Page.level option;
  budget : string -> int option;
  offers : Lfm_check.Page.offer list;
  copy : Lfm_check.Page.copy;
  intensity : Lfm_base.Intensity.t;
  text : string;
}

let none =
  {
    level = (fun _ -> None);
    budget = (fun _ -> None);
    offers = [];
    copy = Lfm_check.Page.no_copy;
    intensity = Restrained;
    text = "";
  }

let of_config (c : Config.t) =
  let level = Lfm_check.Catalogue.levels (Option.map Config.to_json (Config.get c [ "rules" ])) in
  (* The counts and sizes the checks hold the page to. *)
  let budget =
    match Config.get c [ "budgets" ] with
    | Some { value = Object members; _ } ->
        let t = Hashtbl.create 8 in
        List.iter
          (fun (k, (m : Config.member)) ->
            match m.v.value with Int v -> Hashtbl.replace t k v | _ -> ())
          members;
        Hashtbl.find_opt t
    | _ -> fun _ -> None
  in
  let offers, offer_findings = Offers.read c in
  let copy, copy_findings = Copy_config.read c in
  let intensity =
    match Config.get c [ "intensity" ] with
    | Some { value = String s; _ } ->
        Option.value ~default:Lfm_base.Intensity.Restrained (Lfm_base.Intensity.of_string s)
    | _ -> Restrained
  in
  ( { level; budget; offers; copy; intensity; text = Lfm_base.Json.to_string (Config.to_json c) },
    offer_findings @ copy_findings )
