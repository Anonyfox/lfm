(* The rules lfm_base reports: config files that are not valid JSON, and lfm's own failures. *)
let internal = Rule.define "lfm.internal" "lfm itself failed: a bug, reported instead of a crash."
let config_invalid = Rule.define "config.invalid" "A config file or value is not what lfm can read."

let config_duplicate_key =
  Rule.define "config.duplicate-key" "A key is set twice in one JSON object."
