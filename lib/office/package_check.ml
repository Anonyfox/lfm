open Lfm_base

let rel_ns = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

(* ── Start tags, as a part's relationships and ids need them ── *)

let unescape s =
  if not (String.contains s '&') then s
  else
    let b = Buffer.create (String.length s) in
    let n = String.length s in
    let rec go i =
      if i >= n then ()
      else if s.[i] = '&' then (
        match String.index_from_opt s i ';' with
        | None ->
            Buffer.add_char b '&';
            go (i + 1)
        | Some j ->
            let e = String.sub s (i + 1) (j - i - 1) in
            (match e with
            | "amp" -> Buffer.add_char b '&'
            | "lt" -> Buffer.add_char b '<'
            | "gt" -> Buffer.add_char b '>'
            | "quot" -> Buffer.add_char b '"'
            | "apos" -> Buffer.add_char b '\''
            | _ -> (
                let code =
                  if String.length e > 1 && e.[0] = '#' then
                    if e.[1] = 'x' || e.[1] = 'X' then
                      int_of_string_opt ("0x" ^ String.sub e 2 (String.length e - 2))
                    else int_of_string_opt (String.sub e 1 (String.length e - 1))
                  else None
                in
                match code with
                | Some c when Uchar.is_valid c -> Buffer.add_utf_8_uchar b (Uchar.of_int c)
                | _ -> Buffer.add_string b ("&" ^ e ^ ";")));
            go (j + 1))
      else (
        Buffer.add_char b s.[i];
        go (i + 1))
    in
    go 0;
    Buffer.contents b

let is_name_char c =
  not (c = ' ' || c = '\t' || c = '\n' || c = '\r' || c = '/' || c = '>' || c = '=')

(* Every start tag (and empty-element tag) of a part: its name and attributes. The part has passed
   the schemas or is reported already, so the scan only needs to be safe, not strict. *)
let tags s =
  let n = String.length s in
  let out = ref [] in
  let skip_to i stop =
    match Text.find ~from:i s stop with Some j -> j + String.length stop | None -> n
  in
  let rec ws i = if i < n && Text.is_space s.[i] then ws (i + 1) else i in
  let rec name_end i = if i < n && is_name_char s.[i] then name_end (i + 1) else i in
  let rec attrs i acc =
    let i = ws i in
    if i >= n then (n, List.rev acc)
    else if s.[i] = '>' then (i + 1, List.rev acc)
    else if s.[i] = '/' then attrs (i + 1) acc
    else
      let e = name_end i in
      if e = i then (i + 1, List.rev acc)
      else
        let name = String.sub s i (e - i) in
        let j = ws e in
        if j < n && s.[j] = '=' then
          let k = ws (j + 1) in
          if k < n && (s.[k] = '"' || s.[k] = '\'') then
            match String.index_from_opt s (k + 1) s.[k] with
            | Some q -> attrs (q + 1) ((name, unescape (String.sub s (k + 1) (q - k - 1))) :: acc)
            | None -> (n, List.rev acc)
          else attrs k acc
        else attrs j ((name, "") :: acc)
  in
  let rec go i =
    match String.index_from_opt s i '<' with
    | None -> ()
    | Some i ->
        if Text.at s i "<!--" then go (skip_to i "-->")
        else if Text.at s i "<![CDATA[" then go (skip_to i "]]>")
        else if Text.at s i "<?" then go (skip_to i "?>")
        else if Text.at s i "<!" || Text.at s i "</" then go (skip_to i ">")
        else
          let e = name_end (i + 1) in
          let name = String.sub s (i + 1) (e - i - 1) in
          let next, a = attrs e [] in
          out := (name, a) :: !out;
          go next
  in
  go 0;
  List.rev !out

let local name =
  match String.index_opt name ':' with
  | Some i -> String.sub name (i + 1) (String.length name - i - 1)
  | None -> name

(* ── Paths ── *)

let normalise path =
  let rec go acc = function
    | [] -> List.rev acc
    | ("" | ".") :: rest -> go acc rest
    | ".." :: rest -> go (match acc with _ :: a -> a | [] -> []) rest
    | p :: rest -> go (p :: acc) rest
  in
  String.concat "/" (go [] (String.split_on_char '/' path))

(* The part a relationships part belongs to: word/_rels/document.xml.rels → word/document.xml;
   _rels/.rels → the package (""). *)
let source_of rels =
  let dir = Filename.dirname rels and base = Filename.basename rels in
  let owner = Filename.chop_suffix base ".rels" in
  let parent = Filename.dirname dir in
  if parent = "." then owner else parent ^ "/" ^ owner

let target ~source t =
  if String.starts_with ~prefix:"/" t then normalise t
  else
    let dir = Filename.dirname source in
    normalise (if source = "" || dir = "." then t else dir ^ "/" ^ t)

(* ── The check ── *)

type package = {
  entries : Zip.header list;
  names : (string, Zip.header) Hashtbl.t;
  parts : (string * string) list;
  rels : (string, (string, string * bool) Hashtbl.t) Hashtbl.t;
}

let part p name = List.assoc_opt name p.parts

let relationship p ~source id =
  Option.bind (Hashtbl.find_opt p.rels source) (fun h -> Hashtbl.find_opt h id)

let head (h : Zip.header) n =
  let d = if h.meth = 8 then Zip.inflate ~limit:n h.data else Ok h.data in
  match d with Ok d -> Some (String.sub d 0 (min n (String.length d))) | Error _ -> None

let check ~format ~app ~rule ~fix ?(more = fun _ _ -> ()) ~file bytes =
  let found = ref [] in
  let add msg = found := Rule.at rule file msg ~fix :: !found in
  (match Zip.read bytes with
  | Error why -> add (Printf.sprintf "The file is no ZIP archive %s opens: %s." app why)
  | Ok entries ->
      let names = Hashtbl.create 32 in
      List.iter
        (fun (h : Zip.header) ->
          if Hashtbl.mem names h.name then add (Printf.sprintf "%s is in the archive twice." h.name);
          Hashtbl.replace names h.name h;
          if h.made < 20 || h.needed < 20 then
            add
              (Printf.sprintf "%s: the ZIP entry carries version %d.%d; %s wants 2.0." h.name
                 (min h.made h.needed / 10)
                 (min h.made h.needed mod 10)
                 app);
          if h.date = 0 then add (Printf.sprintf "%s: the ZIP entry has no date." h.name);
          if h.flags land 0x8 <> 0 then
            add (Printf.sprintf "%s: the ZIP entry is followed by a data descriptor." h.name))
        entries;
      let xml n = Filename.check_suffix n ".xml" || Filename.check_suffix n ".rels" in
      let parts =
        List.filter_map
          (fun (h : Zip.header) ->
            if not (xml h.name) then None
            else
              match Zip.contents h with
              | Ok d -> Some (h.name, d)
              | Error why ->
                  add (Printf.sprintf "%s cannot be read: %s." h.name why);
                  None)
          entries
      in
      (* Schemas. *)
      (match Lfm_native.Xsd.validate format parts with
      | Error why -> add (Printf.sprintf "The schema validation did not run: %s." why)
      | Ok outcomes ->
          List.iter
            (fun (part, o) ->
              match o with
              | Lfm_native.Xsd.Unchecked _ -> ()
              | Checked problems ->
                  List.iter
                    (fun (p : Lfm_native.problem) ->
                      add (Printf.sprintf "%s line %d: %s" part p.line (String.trim p.message)))
                    problems)
            outcomes);
      (* Content types. *)
      (match List.assoc_opt "[Content_Types].xml" parts with
      | None -> add "The package has no [Content_Types].xml."
      | Some ct ->
          let t = tags ct in
          let defaults =
            List.filter_map
              (fun (n, a) ->
                if local n = "Default" then
                  Option.map String.lowercase_ascii (List.assoc_opt "Extension" a)
                else None)
              t
          and overrides =
            List.filter_map
              (fun (n, a) -> if local n = "Override" then List.assoc_opt "PartName" a else None)
              t
          in
          List.iter
            (fun (h : Zip.header) ->
              let ext =
                String.lowercase_ascii
                  (match String.rindex_opt h.name '.' with
                  | Some i -> String.sub h.name (i + 1) (String.length h.name - i - 1)
                  | None -> "")
              in
              if
                h.name <> "[Content_Types].xml"
                && (not (List.mem ("/" ^ h.name) overrides))
                && not (List.mem ext defaults)
              then add (Printf.sprintf "%s has no content type." h.name))
            entries;
          List.iter
            (fun p ->
              if not (Hashtbl.mem names (normalise p)) then
                add
                  (Printf.sprintf "[Content_Types].xml names %s, which the package does not hold." p))
            overrides);
      (* Relationships: ids unique, targets present; then each part's ids resolving. *)
      let rels = Hashtbl.create 16 in
      List.iter
        (fun (name, d) ->
          if Filename.check_suffix name ".rels" then begin
            let source = source_of name in
            let ids = Hashtbl.create 16 in
            List.iter
              (fun (n, a) ->
                if local n = "Relationship" then begin
                  let id = Option.value (List.assoc_opt "Id" a) ~default:"" in
                  if Hashtbl.mem ids id then
                    add (Printf.sprintf "%s: the relationship id %s repeats." name id);
                  let t = Option.value (List.assoc_opt "Target" a) ~default:"" in
                  let outside = List.assoc_opt "TargetMode" a = Some "External" in
                  let resolved = target ~source t in
                  Hashtbl.replace ids id (resolved, outside);
                  if (not outside) && not (Hashtbl.mem names resolved) then
                    add
                      (Printf.sprintf
                         "%s: relationship %s points at %s, which the package does not hold." name
                         id t)
                end)
              (tags d);
            Hashtbl.replace rels source ids
          end)
        parts;
      List.iter
        (fun (name, d) ->
          if not (Filename.check_suffix name ".rels" || name = "[Content_Types].xml") then begin
            let t = tags d in
            let prefixes =
              List.concat_map
                (fun (_, a) ->
                  List.filter_map
                    (fun (k, v) ->
                      if v = rel_ns && String.starts_with ~prefix:"xmlns:" k then
                        Some (String.sub k 6 (String.length k - 6))
                      else None)
                    a)
                t
              |> List.sort_uniq compare
            in
            if prefixes <> [] then begin
              let ids = Hashtbl.find_opt rels name in
              List.iter
                (fun (_, a) ->
                  List.iter
                    (fun (k, v) ->
                      match String.index_opt k ':' with
                      | Some i when List.mem (String.sub k 0 i) prefixes ->
                          let known = match ids with Some h -> Hashtbl.mem h v | None -> false in
                          if not known then
                            add (Printf.sprintf "%s: %s=\"%s\" names no relationship." name k v)
                      | _ -> ())
                    a)
                t
            end
          end)
        parts;
      more { entries; names; parts; rels } add);
  List.rev !found
