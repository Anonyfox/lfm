type t = {
  base : string;
  body : Output.t -> string option;
  styles : Lfm_native.Style.file list;
  asset : string -> string option;
  shipped : string -> Lfm_check.Page.shipped option;
}

let make ?(par = Lfm_par.sequential) ~base_url ~known files =
  let base =
    match base_url with Some b -> Lfm_site.Url.to_string b | None -> "https://lfm.invalid"
  in
  let at (o : Output.t) = base ^ "/" ^ o.path in
  (* Every text and style file, read once: the style engine, the checks and the secrets scan read
     the same bytes. *)
  let body =
    let t = Hashtbl.create 64 in
    List.iter
      (fun (path, c) -> Option.iter (Hashtbl.replace t path) c)
      (Lfm_par.map ~light:true par
         (fun (o : Output.t) ->
           (o.path, if Ext.styling o.path || Ext.text o.path then Output.read o.body else None))
         files);
    fun (o : Output.t) ->
      match o.body with
      | Bytes b -> Some b
      | Copy _ | Link _ -> (
          match Hashtbl.find_opt t o.path with Some c -> Some c | None -> Output.read o.body)
  in
  let styles =
    List.filter_map
      (fun (o : Output.t) ->
        if not (Ext.styling o.path) then None
        else Option.map (fun data -> { Lfm_native.Style.url = at o; data }) (body o))
      files
  in
  let asset =
    let t = Hashtbl.create 64 in
    List.iter (fun (o : Output.t) -> Hashtbl.replace t (at o) o) files;
    fun url -> Option.bind (Hashtbl.find_opt t url) body
  in
  (* Every file's size as it ships, and a raster's pixels from the media stage, which probed and
     encoded it. *)
  let shipped =
    let by_path = Hashtbl.create 64 in
    List.iter (fun (path, f) -> Hashtbl.replace by_path path f) known;
    let t = Hashtbl.create 64 in
    List.iter
      (fun (o : Output.t) ->
        let f =
          match Hashtbl.find_opt by_path o.path with
          | Some f -> Some f
          | None -> (
              match o.body with
              | Bytes b -> Some { Lfm_check.Page.bytes = String.length b; pixels = None }
              (* Its size when the compile took it: what publish ships, or refuses. *)
              | Copy f | Link f ->
                  Option.map
                    (fun (st : Lfm_base.Fs.stamp) ->
                      { Lfm_check.Page.bytes = st.size; pixels = None })
                    f.stamp)
        in
        Option.iter (Hashtbl.replace t (at o)) f)
      files;
    Hashtbl.find_opt t
  in
  { base; body; styles; asset; shipped }

let base t = t.base
let body t = t.body
let styles t = t.styles
let asset t = t.asset
let shipped t = t.shipped
