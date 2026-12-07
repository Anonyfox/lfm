(* The rules lfm_base reports: config files that are not valid JSON, and lfm's own failures. *)
let internal =
  Rule.define "lfm.internal" "lfm runs without failing itself."
    ~help:
      "Errors when lfm itself fails: an unexpected exception that is a bug in lfm, reported \
       instead of a crash, with where it happened. The command did not finish. Report it to lfm \
       with the message and the files involved."

let config_invalid =
  Rule.define "config.invalid" "Every config file and value can be read."
    ~help:
      "Errors when a config file is not valid JSON, cannot be read, or holds a value of the wrong \
       type or shape for its key. The page cannot be built from it. Fix the file at the key and \
       line given; docs/config.md describes every key."

let config_duplicate_key =
  Rule.define "config.duplicate-key" "Each key is set once in a JSON object."
    ~help:
      "Errors when one JSON object in a config file sets the same key twice. Only one value would \
       count, and which one is easy to misread. Keep one."
