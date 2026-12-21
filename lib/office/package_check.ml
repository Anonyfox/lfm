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

(* Every start tag (and empty-element tag) of a part, without copying anything: [tag a b] for its
   name at [a, b), then [attr a b va vb] for each attribute, the name at [a, b) and the raw value at
   [va, vb) (quotes excluded; [va < 0] for an attribute without one). The part has passed the schemas
   or is reported already, so the scan only needs to be safe, not strict. *)
let scan s ~tag ~attr =
  let n = String.length s in
  let skip_to i stop =
    match Text.find ~from:i s stop with Some j -> j + String.length stop | None -> n
  in
  let skip_past i c = match String.index_from_opt s i c with Some j -> j + 1 | None -> n in
  let rec ws i = if i < n && Text.is_space (String.unsafe_get s i) then ws (i + 1) else i in
  let rec name_end i =
    if i < n && is_name_char (String.unsafe_get s i) then name_end (i + 1) else i
  in
  let rec attrs i =
    let i = ws i in
    if i >= n then n
    else if s.[i] = '>' then i + 1
    else if s.[i] = '/' then attrs (i + 1)
    else
      let e = name_end i in
      if e = i then i + 1
      else
        let j = ws e in
        if j < n && s.[j] = '=' then
          let k = ws (j + 1) in
          if k < n && (s.[k] = '"' || s.[k] = '\'') then
            match String.index_from_opt s (k + 1) s.[k] with
            | Some q ->
                attr i e (k + 1) q;
                attrs (q + 1)
            | None -> n
          else attrs k
        else (
          attr i e (-1) (-1);
          attrs j)
  in
  let rec go i =
    match String.index_from_opt s i '<' with
    | None -> ()
    | Some i -> (
        match if i + 1 < n then s.[i + 1] else ' ' with
        | '!' ->
            if Text.at s i "<!--" then go (skip_to i "-->")
            else if Text.at s i "<![CDATA[" then go (skip_to i "]]>")
            else go (skip_past i '>')
        | '?' -> go (skip_to i "?>")
        | '/' -> go (skip_past i '>')
        | _ ->
            let e = name_end (i + 1) in
            tag (i + 1) e;
            go (attrs e))
  in
  go 0

let value s va vb = if va < 0 then "" else unescape (String.sub s va (vb - va))

let tags s =
  let out = ref [] and current = ref None in
  let flush () =
    match !current with Some (name, acc) -> out := (name, List.rev acc) :: !out | None -> ()
  in
  scan s
    ~tag:(fun a b ->
      flush ();
      current := Some (String.sub s a (b - a), []))
    ~attr:(fun a b va vb ->
      match !current with
      | Some (name, acc) -> current := Some (name, (String.sub s a (b - a), value s va vb) :: acc)
      | None -> ());
  flush ();
  List.rev !out

(* Whether [s] holds [w] at [a, b). *)
let span_is s a b w =
  b - a = String.length w
  &&
  let rec go k =
    k >= b - a || (String.unsafe_get s (a + k) = String.unsafe_get w k && go (k + 1))
  in
  go 0

(* The prefixes a part binds to the relationships namespace ([xmlns:r=…]), anywhere in it. *)
let rel_prefixes s =
  let found = ref [] in
  scan s
    ~tag:(fun _ _ -> ())
    ~attr:(fun a b va vb ->
      if
        b - a >= 6
        && span_is s a (a + 6) "xmlns:"
        && va >= 0
        && (span_is s va vb rel_ns || value s va vb = rel_ns)
      then found := String.sub s (a + 6) (b - a - 6) :: !found);
  List.sort_uniq String.compare !found

(* Every attribute in a relationships prefix ([r:id="rId1"]), in order, with its value unescaped:
   only those are copied out of the part. *)
let rel_refs s =
  match rel_prefixes s with
  | [] -> []
  | prefixes ->
      let out = ref [] in
      scan s
        ~tag:(fun _ _ -> ())
        ~attr:(fun a b va vb ->
          let rec colon i = if i >= b then -1 else if s.[i] = ':' then i else colon (i + 1) in
          let i = colon a in
          if i >= 0 && List.exists (span_is s a i) prefixes then
            out := (String.sub s a (b - a), value s va vb) :: !out);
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

let rels_part source =
  if source = "" then "_rels/.rels"
  else
    match Filename.dirname source with
    | "." -> "_rels/" ^ Filename.basename source ^ ".rels"
    | d -> d ^ "/_rels/" ^ Filename.basename source ^ ".rels"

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

(* What every package's parts must hold together, whatever its format: a content type for every
   part and none for a missing one; relationships with unique ids, a source part that exists and
   targets that exist; every [r:] attribute naming one of its part's relationships; every part
   reached from the package's relationships. [names]: every part of the package; [parts]: its XML
   and relationship parts by name. *)
let structure ~names parts =
  let found = ref [] in
  let add m = found := m :: !found in
  let held = Hashtbl.create 32 in
  List.iter (fun n -> Hashtbl.replace held n ()) names;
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
        (fun name ->
          let ext =
            String.lowercase_ascii
              (match String.rindex_opt name '.' with
              | Some i -> String.sub name (i + 1) (String.length name - i - 1)
              | None -> "")
          in
          if
            name <> "[Content_Types].xml"
            && (not (List.mem ("/" ^ name) overrides))
            && not (List.mem ext defaults)
          then add (Printf.sprintf "%s has no content type." name))
        names;
      List.iter
        (fun p ->
          if not (Hashtbl.mem held (normalise p)) then
            add (Printf.sprintf "[Content_Types].xml names %s, which the package does not hold." p))
        overrides);
  let rels = Hashtbl.create 16 in
  List.iter
    (fun (name, d) ->
      if Filename.check_suffix name ".rels" then begin
        let source = source_of name in
        if source <> "" && not (Hashtbl.mem held source) then
          add (Printf.sprintf "%s belongs to %s, which the package does not hold." name source);
        let ids = Hashtbl.create 16 in
        List.iter
          (fun (n, a) ->
            if local n = "Relationship" then begin
              let id = Option.value (List.assoc_opt "Id" a) ~default:"" in
              if id = "" then add (Printf.sprintf "%s: a relationship has no id." name)
              else if Hashtbl.mem ids id then
                add (Printf.sprintf "%s: the relationship id %s repeats." name id);
              let t = Option.value (List.assoc_opt "Target" a) ~default:"" in
              let outside = List.assoc_opt "TargetMode" a = Some "External" in
              let resolved = target ~source t in
              Hashtbl.replace ids id (resolved, outside);
              if (not outside) && not (Hashtbl.mem held resolved) then
                add
                  (Printf.sprintf
                     "%s: relationship %s points at %s, which the package does not hold." name id t)
            end)
          (tags d);
        Hashtbl.replace rels source ids
      end)
    parts;
  List.iter
    (fun (name, d) ->
      if not (Filename.check_suffix name ".rels" || name = "[Content_Types].xml") then begin
        let ids = Hashtbl.find_opt rels name in
        List.iter
          (fun (k, v) ->
            let known = match ids with Some h -> Hashtbl.mem h v | None -> false in
            if not known then add (Printf.sprintf "%s: %s=\"%s\" names no relationship." name k v))
          (rel_refs d)
      end)
    parts;
  (* Every part reached from the package's own relationships. *)
  let reached = Hashtbl.create 32 in
  let rec reach source =
    match Hashtbl.find_opt rels source with
    | None -> ()
    | Some ids ->
        Hashtbl.iter
          (fun _ (t, outside) ->
            if (not outside) && not (Hashtbl.mem reached t) then (
              Hashtbl.replace reached t ();
              reach t))
          ids
  in
  reach "";
  List.iter
    (fun name ->
      if
        name <> "[Content_Types].xml"
        && (not (Filename.check_suffix name ".rels"))
        && not (Hashtbl.mem reached name)
      then add (Printf.sprintf "%s is an orphan: no relationship reaches it." name))
    names;
  (List.rev !found, rels)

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
      let problems, rels =
        structure ~names:(List.map (fun (h : Zip.header) -> h.name) entries) parts
      in
      List.iter add problems;
      more { entries; names; parts; rels } add);
  List.rev !found

let%fixture tags_before () s =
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

let%fixture xmlish () =
  let open QCheck2.Gen in
  let junk =
    oneof_list
      [
        "<";
        ">";
        "/>";
        "</a>";
        "<!--";
        "-->";
        "<![CDATA[";
        "]]>";
        "<?";
        "?>";
        "<!";
        " ";
        "\n";
        "=";
        "\"";
        "'";
        "&amp;";
        "&#58;";
        "&";
        ";";
        "a";
        "r:id";
        "xmlns:";
        "x:y";
      ]
  and attr =
    oneof_list
      [
        " xmlns:r=\"" ^ rel_ns ^ "\"";
        " xmlns:q='http&#58;//schemas.openxmlformats.org/officeDocument/2006/relationships'";
        " xmlns:x=\"urn:x\"";
        " xmlns=\"" ^ rel_ns ^ "\"";
        " r:id=\"rId1\"";
        " q:embed='a&amp;b'";
        " x:y=\"v\"";
        " a=\"1\"";
        " r:link";
        " xmlns:";
        " r:=\"\"";
      ]
  in
  let tag =
    map2
      (fun n a -> "<" ^ n ^ String.concat "" a ^ ">")
      (oneof_list [ "w"; "r:x"; "sheet"; "" ])
      (list_size (int_range 0 4) attr)
  in
  map (String.concat "") (list_size (int_range 0 12) (oneof [ junk; tag; tag ]))

let%prop "tags reads every part as the scan of each tag's text did" =
  Fennec_hunt_prop.forall ~count:1000 (xmlish ()) (fun s -> tags s = tags_before () s)

let%prop "the relationship references are the attributes the tags put in a bound prefix" =
  Fennec_hunt_prop.forall ~count:1000 (xmlish ()) @@ fun s ->
  let t = tags_before () s in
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
  let refs =
    if prefixes = [] then []
    else
      List.concat_map
        (fun (_, a) ->
          List.filter
            (fun (k, _) ->
              match String.index_opt k ':' with
              | Some i -> List.mem (String.sub k 0 i) prefixes
              | None -> false)
            a)
        t
  in
  rel_prefixes s = prefixes && rel_refs s = refs

let%test "a package's parts hold together: content types, relationships, nothing orphaned" =
  let ct extra =
    {|<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="r"/><Default Extension="xml" ContentType="x"/>|}
    ^ extra ^ "</Types>"
  in
  let rel target =
    {|<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="t" Target="|}
    ^ target ^ {|"/></Relationships>|}
  in
  let run ?(ct_extra = "") ?(target = "word/document.xml") names =
    let parts =
      [ ("[Content_Types].xml", ct ct_extra); ("_rels/.rels", rel target) ]
      @ List.map (fun n -> (n, "<w/>")) names
    in
    fst (structure ~names:(List.map fst parts) parts)
  in
  run [ "word/document.xml" ] = []
  && run [ "word/document.xml"; "word/stray.xml" ]
     = [ "word/stray.xml is an orphan: no relationship reaches it." ]
  && run ~target:"word/gone.xml" []
     = [
         "_rels/.rels: relationship rId1 points at word/gone.xml, which the package does not hold.";
       ]
  && run ~ct_extra:{|<Override PartName="/word/x.xml" ContentType="x"/>|} [ "word/document.xml" ]
     = [ "[Content_Types].xml names /word/x.xml, which the package does not hold." ]
