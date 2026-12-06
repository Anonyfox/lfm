(* The rules sites and their config report (sections 2–4). *)
open Lfm_base

let structure = Rule.define "site.structure" "A folder breaks the site's layout rules."
let config_loosened = Rule.define "config.loosened" "A page loosens a limit its site's root sets."

let config_unused =
  Rule.define "config.unused" ~severity:Severity.Warning "A config key nothing reads."
