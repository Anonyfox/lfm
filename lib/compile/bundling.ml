(* The bundling mode (6.2, config key "assets") and what it inlines. *)
type mode = Dynamic | Compact | Efficient

let of_config (c : Lfm_site.Config.t option) =
  match Option.bind c (fun c -> Lfm_site.Config.get c [ Lfm_site.Schema.Key.assets ]) with
  | Some { value = String "compact"; _ } -> Compact
  | Some { value = String "efficient"; _ } -> Efficient
  | Some { value = String "dynamic"; _ } | None -> Dynamic
  (* Any other value is an error the schema reports at its key, so nothing ships; the compile still
     runs in the default mode to report everything else. *)
  | Some _ -> Dynamic

(* Today's defaults, ported unchanged: about 24 KiB raw per item, a 256 KiB document target. *)
let inline_limit = 24 * 1024
let document_target = 256 * 1024

let inline mode ~shared ~bytes =
  match mode with
  | Compact -> true
  | Efficient -> false
  | Dynamic -> (not shared) && bytes <= inline_limit
