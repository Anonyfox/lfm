open Lfm_base
module S = Sfnt

type rules = { fonts : Rule.t; faces : Rule.t }
type face = { file : string; bytes : string; face : S.face }
type t = { faces : face list; licences : (string * string) list }

let folder = "fonts"

let licence name =
  let n = String.uppercase_ascii name in
  List.exists (fun p -> String.starts_with ~prefix:p n) [ "OFL"; "LICENSE"; "LICENCE" ]

let font name =
  let n = String.lowercase_ascii name in
  Filename.check_suffix n ".ttf" || Filename.check_suffix n ".otf"

let squeeze s = String.concat "" (String.split_on_char ' ' s)

let load ~(rules : rules) ~dir ~shown =
  let path = Filename.concat dir folder and shown = shown ^ "/" ^ folder in
  let names = Lfm_base.Fs.entries path in
  let found = ref [] in
  let add d = found := d :: !found in
  let at f = shown ^ "/" ^ f in
  let faces =
    List.filter_map
      (fun f ->
        if not (font f) then None
        else
          match Fs.read (Filename.concat path f) with
          | None ->
              add
                (Rule.at rules.fonts (at f) "The file cannot be read."
                   ~fix:"Make the file readable inside the project.");
              None
          | Some bytes -> (
              match S.read bytes with
              | Error why ->
                  add
                    (Rule.at rules.fonts (at f)
                       (Printf.sprintf "%s is not a font lfm can read: %s." f why)
                       ~fix:"Download the static TrueType files of the family from Google Fonts.");
                  None
              | Ok face when face.variable ->
                  let fam = if face.family = "" then "<Family>" else squeeze face.family in
                  add
                    (Rule.at rules.fonts (at f)
                       (Printf.sprintf "%s is a variable font." f)
                       ~fix:
                         (Printf.sprintf
                            "Office apps need the static files: one per weight and style, \
                             %s-Regular.ttf, %s-Bold.ttf and so on."
                            fam fam));
                  None
              | Ok face when not face.embeddable ->
                  add
                    (Rule.at rules.fonts (at f)
                       (Printf.sprintf "%s forbids embedding." f)
                       ~fix:
                         "Use a Google Fonts family under the Open Font License; those allow \
                          embedding.");
                  None
              | Ok face -> Some { file = f; bytes; face }))
      names
  in
  (* One file per family, weight and style: a second is reported and left out. *)
  let faces =
    List.fold_left
      (fun acc fc ->
        if
          List.exists
            (fun (o : face) -> o.face.family = fc.face.family && o.face.slot = fc.face.slot)
            acc
        then (
          add
            (Rule.at rules.faces (at fc.file)
               (Printf.sprintf "%s is a second %s %s face." fc.file fc.face.family
                  (S.slot_name fc.face.slot))
               ~fix:"Keep one file per weight and style.");
          acc)
        else acc @ [ fc ])
      [] faces
  in
  let licences =
    List.filter_map
      (fun f ->
        if licence f then Option.map (fun b -> (f, b)) (Fs.read (Filename.concat path f)) else None)
      names
  in
  if faces <> [] && licences = [] then
    add
      (Rule.at rules.fonts shown "The fonts have no licence file."
         ~fix:
           (Printf.sprintf
              "Add the family's OFL.txt to %s; the Open Font License requires it with every copy, \
               and lfm ships it with the fonts."
              shown));
  ({ faces; licences }, List.rev !found)

let of_family t family = List.filter (fun (f : face) -> f.face.family = family) t.faces

(* By a digest of the file's name: no character in it can break the link. *)
let link f =
  Printf.sprintf "%s/%s%s" folder
    (Digest.to_hex (Digest.string f.file))
    (String.lowercase_ascii (Filename.extension f.file))

let linked t families =
  List.concat_map
    (fun fam -> List.map (fun f -> (link f, f.bytes)) (of_family t fam))
    (List.sort_uniq String.compare families)

let regular t family =
  List.find_map
    (fun (f : face) -> if f.face.slot = S.Regular then Some f.face else None)
    (of_family t family)

let has t family slot = List.exists (fun (f : face) -> f.face.slot = slot) (of_family t family)

let want t ~(rules : rules) ~shown ~concept ~line ~(theme : Theme.t) =
  let hint name =
    Printf.sprintf
      "Download the static files of %s from Google Fonts into %s/%s: the regular, bold and italic \
       faces (curl the TrueType links of \
       https://fonts.googleapis.com/css2?family=%s:ital,wght@0,400;0,700;1,400 ), with its \
       OFL.txt."
      name shown folder
      (String.concat "+" (String.split_on_char ' ' name))
  in
  let at = concept in
  let roles =
    ("text", theme.text)
    ::
    (if theme.heading <> "" && theme.heading <> theme.text then [ ("heading", theme.heading) ]
     else [])
  in
  List.concat_map
    (fun (role, name) ->
      if name = "" then []
      else if regular t name = None then
        [
          Rule.at rules.fonts at ~line
            (Printf.sprintf "The %s font %s is not in %s/%s." role name shown folder)
            ~fix:(hint name);
        ]
      else
        (if has t name S.Bold then []
         else [ Rule.at rules.faces at ~line (name ^ " has no bold face.") ~fix:(hint name) ])
        @
        if role = "text" && not (has t name S.Italic) then
          [ Rule.at rules.faces at ~line (name ^ " has no italic face.") ~fix:(hint name) ]
        else [])
    roles

let%test "a licence file is OFL, LICENSE or LICENCE in any case; fonts are .ttf and .otf" =
  licence "OFL.txt" && licence "license.md" && licence "Licence"
  && (not (licence "README"))
  && font "Lora-Regular.TTF"
  && not (font "Lora.woff2")

let files t ~folder families =
  List.concat_map
    (fun fam -> List.map (fun (f : face) -> (folder ^ "/" ^ f.file, f.bytes)) (of_family t fam))
    (List.sort_uniq compare families)
  @ List.map (fun (n, b) -> (folder ^ "/" ^ n, b)) t.licences

let set_in t (theme : Theme.t) =
  ( (if theme.text = "" then None else regular t theme.text),
    if theme.heading = "" || theme.heading = theme.text then None else regular t theme.heading )
