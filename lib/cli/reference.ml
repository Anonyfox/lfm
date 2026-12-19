(* docs/config.md and docs/rules.md, written from the schema and the rule catalogue they describe, so
   the reference cannot drift from the binary. LFM_UPDATE_DOCS=1 rewrites them; review the diff. *)
module Schema = Lfm_site.Schema

(* One table cell: no line breaks, and a pipe escaped. *)
let cell s =
  String.concat " " (String.split_on_char '\n' s) |> String.split_on_char '|' |> String.concat "\\|"

let takes name =
  match Schema.describe name with
  | Some (_, [ ("", shape) ]) -> shape
  | Some (_, fields) -> "{ " ^ String.concat ", " (List.map (fun (f, _) -> f) fields) ^ " }"
  | None -> ""

let where name =
  if List.mem name Schema.site_wide then "lfm-root.json"
  else if List.mem name Schema.page_only then "a page's lfm.json"
  else "either"

let config () =
  let b = Buffer.create 16384 in
  let add = Buffer.add_string b in
  add
    "# lfm.json reference\n\n\
     Written from the schema (`lib/site/schema.ml`) by `LFM_UPDATE_DOCS=1 dune test lib/cli`; edit \
     the schema, not this file. `lfm config <page> <key>` prints one key's line with the page's \
     value.\n\n\
     A page's `lfm.json` and the site's `lfm-root.json` take the same keys; a page's value wins, \
     maps merge key by key, and `null` removes an inherited value. \"Where\" says which file may \
     set a key in a site. Any other key is the page's own data, read in templates as `{{ \
     page.<key> }}`. A profile's overlay, `lfm.<name>.json` beside a config, changes keys for \
     `--profile <name>` builds.\n\n\
     | Key | Takes | Where | Default | Meaning |\n\
     | --- | --- | --- | --- | --- |\n";
  List.iter
    (fun (k : Schema.key) ->
      add
        (Printf.sprintf "| `%s` | %s | %s | %s | %s |\n" k.name
           (cell (takes k.name))
           (where k.name)
           (match k.default with
           | Some v -> "`" ^ cell (Lfm_base.Json.to_string v) ^ "`"
           | None -> "")
           (cell k.doc)))
    Schema.keys;
  add "\n## Nested keys\n\n| Key | Meaning |\n| --- | --- |\n";
  List.iter (fun (pat, d) -> add (Printf.sprintf "| `%s` | %s |\n" pat (cell d))) Schema.nested;
  add "\n## Set by lfm\n\nNo config may set these; templates read them as `page.<field>`: ";
  add (String.concat ", " (List.map (fun f -> "`" ^ f ^ "`") Schema.derived));
  add ".\n";
  Buffer.contents b

let rules () =
  let all =
    List.sort
      (fun a b -> compare (Lfm_base.Rule.id a) (Lfm_base.Rule.id b))
      (Lfm_base.Rule.catalogue ())
  in
  let family r =
    let id = Lfm_base.Rule_id.to_string (Lfm_base.Rule.id r) in
    match String.index_opt id '.' with Some i -> String.sub id 0 i | None -> id
  in
  let b = Buffer.create 131072 in
  let add = Buffer.add_string b in
  add
    (Printf.sprintf
       "# Rule reference\n\n\
        Written from the rule catalogue by `LFM_UPDATE_DOCS=1 dune test lib/cli`; edit the rule's \
        definition, not this file. `lfm rules` lists the same %d rules, `lfm rules <id>` explains \
        one, and `lfm rules <former-id>` says where a rule of Go lfm went.\n\n\
        An error stops the output from being written; a warning is reported, and a page is done \
        with none (`--strict-warnings` exits 1 on them). `rules` in `lfm.json` sets a rule's level \
        by ID.\n"
       (List.length all));
  let last = ref "" in
  List.iter
    (fun r ->
      let f = family r in
      if f <> !last then (
        add (Printf.sprintf "\n## %s\n" f);
        last := f);
      add
        (Printf.sprintf "\n### `%s` (%s)\n\n%s\n"
           (Lfm_base.Rule_id.to_string (Lfm_base.Rule.id r))
           (Lfm_base.Severity.to_string (Lfm_base.Rule.severity r))
           (Lfm_base.Rule.summary r));
      Option.iter (fun h -> add ("\n" ^ h ^ "\n")) (Lfm_base.Rule.help r))
    all;
  Buffer.contents b

(* The file as written, or the test's own rewrite of it. *)
let pinned name text =
  let path = Filename.concat "../../docs" name in
  if Sys.getenv_opt "LFM_UPDATE_DOCS" = Some "1" then (
    let root = Option.value (Sys.getenv_opt "DUNE_SOURCEROOT") ~default:"../../../.." in
    Lfm_base.Fs.write_atomic (Filename.concat root ("docs/" ^ name)) text;
    true)
  else Sys.file_exists path && In_channel.with_open_bin path In_channel.input_all = text

let%test "docs/config.md is the schema as it stands" = pinned "config.md" (config ())
let%test "docs/rules.md is the rule catalogue as it stands" = pinned "rules.md" (rules ())
