(* The rules the command line reports (section 7). *)
open Lfm_base

let usage =
  Rule.define "lfm.usage" "The command line is one lfm understands."
    ~help:
      "Errors for a command line lfm cannot understand: an unknown command or flag, a missing or \
       extra argument, a value of the wrong kind. Nothing was done. Fix the command as the message \
       suggests; lfm <command> --help shows its usage."

let internal = Base_rules.internal

let unknown_key =
  Rule.define "config.unknown-key" "lfm config is asked for a key the page has."
    ~help:
      "Errors when lfm config is asked for a key the page's effective config does not have. Check \
       the key's spelling; lfm config without a key lists every key the page has."

let agent_selftest =
  Rule.define "agent.selftest" "Every harness adapter passes its offline self-test."
    ~help:
      "Errors when lfm agent status finds an adapter whose hooks do not install, reinstall, report \
       and remove as they should in a throwaway home, or whose feedback is not the JSON its \
       harness reads. The harness would then get no feedback, or a broken config. Report it to \
       lfm; the harness has likely changed its hook format."

(* Linking the libraries defines their rules. *)
let () =
  ignore
    ( Lfm_tmpl.Tmpl_rules.syntax,
      Lfm_site.Site_rules.structure,
      Lfm_compile.Compile_rules.css,
      Lfm_check.Catalogue.checks )

(* A rule is a value made by Rule.define, so a rule any code reports is in the catalogue by
   construction; what can go wrong is a family that never got linked, or a summary that is not a
   sentence. *)
let%test "the catalogue: every family linked, every rule a one-sentence summary" =
  let all = Rule.catalogue () in
  let ids = List.map (fun r -> Rule_id.to_string (Rule.id r)) all in
  let has prefix = List.exists (String.starts_with ~prefix) ids in
  List.for_all has
    [ "config."; "site."; "template."; "build."; "assets."; "images."; "links."; "public."; "lfm." ]
  && List.for_all
       (fun r ->
         let s = Rule.summary r in
         String.length s > 10 && s.[String.length s - 1] = '.')
       all

(* What lfm rules <id> explains: every rule has help, opening with what it does at its default
   level, as one paragraph. *)
let%test "every rule has help that opens with Errors or Warns, as its severity says" =
  List.for_all
    (fun r ->
      match Rule.help r with
      | None -> false
      | Some h ->
          let opening = if Rule.severity r = Severity.Error then "Errors" else "Warns" in
          String.starts_with ~prefix:opening h
          && (not (Text.contains h "  "))
          && not (String.contains h '\n'))
    (Rule.catalogue ())

let skills_install =
  Rule.define "skills.install"
    ~help:
      "Errors when lfm skills install cannot write a skill where agents load them: a folder it may \
       not write (a sandbox, a read-only checkout) or a copy it cannot read. Nothing is replaced \
       half-way. Run it where the folder is writable, or install into another folder. A harness \
       sandbox that keeps every such folder read-only is skills.sandbox's."
    "The skills are installed where agents load them."

let skills_sandbox =
  Rule.define "skills.sandbox" ~severity:Severity.Warning
    ~help:
      "Warns when lfm skills install runs inside a harness's sandbox (Codex's) that keeps every \
       folder the harness loads skills from read-only: nothing was installed. lfm skills <topic> \
       prints the same text, and lfm init installs the skills into every new page; to install them \
       here, the user runs lfm skills install once outside the sandbox."
    "Skills a harness's sandbox keeps from being installed are still one command away."
