open Lfm_base

(* Listing images by the digest of everything that makes them: in this process's memory, and in
   the project's .lfm/listing folder when compile names one, so a new process paints only what
   changed (design 6.6: expensive images are cached in .lfm/). *)

let memo : (string, string) Hashtbl.t = Hashtbl.create 64
let lock = Mutex.create ()
let painted_n = Atomic.make 0

let remember k jpeg =
  Mutex.protect lock (fun () ->
      if Hashtbl.length memo >= 512 then Hashtbl.reset memo;
      Hashtbl.replace memo k jpeg)

let find k =
  (* Retain the file even when memory answers, before consulting either cache. *)
  let lookup = Stage.cache_lookup (k ^ ".jpg") in
  match Mutex.protect lock (fun () -> Hashtbl.find_opt memo k) with
  | Some _ as j -> j
  | None ->
      let jpeg = lookup () in
      Option.iter (remember k) jpeg;
      jpeg

let store k jpeg =
  remember k jpeg;
  Stage.store (k ^ ".jpg") jpeg

let key parts = Digest.to_hex (Digest.string (String.concat "\x00" parts))

let cached k make =
  match find k with
  | Some j -> Ok j
  | None ->
      Result.map
        (fun j ->
          store k j;
          j)
        (make ())

let paint ?limit ~files ~base ~width ~height ~scale jobs =
  let digests =
    List.map (fun (f : Lfm_native.Style.file) -> f.url ^ "=" ^ Digest.string f.data) files
    |> List.sort compare
  in
  let keyed =
    List.map
      (fun (name, html) ->
        ( name,
          html,
          key
            ([
               html;
               base;
               Lfm_native.Image.encoder ();
               string_of_int width;
               string_of_int height;
               Printf.sprintf "%g" scale;
               (match limit with Some l -> string_of_int l | None -> "");
             ]
            @ digests) ))
      jobs
  in
  let missing = List.filter (fun (_, _, k) -> find k = None) keyed in
  let fresh =
    if missing = [] then Ok ()
    else
      match
        Lfm_native.Paint.frames
          ~options:
            {
              Lfm_native.Paint.default with
              frames = false;
              full = true;
              scale;
              scripts = false;
              format = `Jpeg;
              limit = Option.value limit ~default:Lfm_native.Paint.default.limit;
            }
          ~files
          (List.map
             (fun (_, html, k) -> (k, { Lfm_native.Paint.html; base; width; height }))
             missing)
      with
      | Error e -> Error e
      | Ok painted -> (
          match
            List.find_map
              (fun (_, r) -> Result.fold ~ok:(fun _ -> None) ~error:Option.some r)
              painted
          with
          | Some e -> Error e
          | None ->
              List.iter
                (fun (k, r) ->
                  match r with
                  | Ok (fr : Lfm_native.Paint.frames) ->
                      Option.iter
                        (fun (full : Lfm_native.Paint.full) ->
                          Atomic.incr painted_n;
                          store k full.image)
                        fr.full
                  | Error _ -> ())
                painted;
              Ok ())
  in
  Result.bind fresh (fun () ->
      let found = List.map (fun (name, _, k) -> (name, find k)) keyed in
      match List.find_opt (fun (_, j) -> j = None) found with
      | Some (name, _) -> Error (name ^ " was not painted")
      | None -> Ok (List.map (fun (name, j) -> (name, Option.get j)) found))

let painted () = Atomic.get painted_n
let forget () = Mutex.protect lock (fun () -> Hashtbl.reset memo)

type image = { name : string; jpeg : string }

module Frame = struct
  let width = 1500
  let height = 1125
  let scale = 2.
  let max_images = 20
  let base = "https://lfm.invalid/"

  let tick =
    {|<svg class="tick" viewBox="0 0 24 24" width="26" height="26"><path d="M4 12.5l5 5L20 6.5" fill="none" stroke="#1F7A4D" stroke-width="3.2" stroke-linecap="round" stroke-linejoin="round"/></svg>|}

  let headline ~avg name =
    let chars = float_of_int (max 1 (Lfm_base.Utf8.length name)) in
    let size = Float.max 56. (Float.min 88. (1380. /. (avg *. chars))) in
    let lines = Float.max 1. (Float.ceil ((size *. avg *. chars /. 1380.) -. 1e-6)) in
    (int_of_float size, int_of_float (Float.ceil (lines *. size *. 1.12)))

  let page_url jpeg = "pages/" ^ Digest.to_hex (Digest.string jpeg) ^ ".jpg"
end

let listing ?(base = Frame.base) ~files pages =
  Result.map
    (List.map (fun (name, jpeg) -> { name; jpeg }))
    (paint ~limit:Shops.image_bytes ~files ~base ~width:Frame.width ~height:Frame.height
       ~scale:Frame.scale pages)
