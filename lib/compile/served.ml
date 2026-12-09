type t = {
  base : string;
  body : Output.t -> string option;
  styles : Lfm_native.Style.file list;
  paths : string list;
  asset : string -> string option;
  shipped : string -> Lfm_check.Page.shipped option;
}

(* An image as the style engine takes it: "LFMIMAGE", its natural width and height (u32, little
   endian), then the encoded bytes of a smaller rendition to paint it from. *)
let preview ~width ~height bytes =
  let b = Buffer.create (String.length bytes + 16) in
  Buffer.add_string b "LFMIMAGE";
  Buffer.add_int32_le b (Int32.of_int width);
  Buffer.add_int32_le b (Int32.of_int height);
  Buffer.add_string b bytes;
  Buffer.contents b

let make ?(par = Lfm_par.sequential) ~base_url ~known ?(previews = []) files =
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
  (* Stylesheets and fonts as they ship; images too, so they lay out at their natural size and
     paint (a raster from its smallest rendition, decoded once by the engine). *)
  let styles =
    let natural = Hashtbl.create 32 in
    List.iter
      (fun (path, (f : Lfm_check.Page.shipped)) ->
        Option.iter (Hashtbl.replace natural path) f.pixels)
      known;
    let previews = List.to_seq previews |> Hashtbl.of_seq in
    Lfm_par.map ~light:true par
      (fun (o : Output.t) ->
        if Ext.styling o.path || Ext.scripted o.path then
          Option.map (fun data -> { Lfm_native.Style.url = at o; data }) (body o)
        else if Ext.image o.path then
          match (Hashtbl.find_opt previews o.path, Hashtbl.find_opt natural o.path) with
          | Some file, Some (width, height) ->
              Option.map
                (fun b -> { Lfm_native.Style.url = at o; data = preview ~width ~height b })
                (Lfm_base.Fs.read file)
          | _ -> Option.map (fun data -> { Lfm_native.Style.url = at o; data }) (Output.read o.body)
        else None)
      files
    |> List.filter_map Fun.id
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
  { base; body; styles; paths = List.map at files; asset; shipped }

let base t = t.base
let body t = t.body
let styles t = t.styles
let paths t = t.paths

let sizes t =
  List.filter_map
    (fun u -> Option.map (fun (f : Lfm_check.Page.shipped) -> (u, f.bytes)) (t.shipped u))
    t.paths

let asset t = t.asset
let shipped t = t.shipped
