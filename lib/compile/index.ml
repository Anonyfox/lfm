(* .lfm/index (6.3): each source's digest and probe result, valid while its size, mtime and inode
   hold. An unchanged image is neither read nor probed again, so a warm compile does not grow with
   the photos' bytes. It keeps only the current run's sources. *)
open Lfm_base
module I = Lfm_native.Image

type entry = { digest : string option; probed : I.info option }
type t = { file : string; old : string; known : (string, string * entry) Hashtbl.t }

let stamp abs =
  match Unix.stat abs with
  | st -> Some (Printf.sprintf "%d:%.6f:%d" st.st_size st.st_mtime st.st_ino)
  | exception Unix.Unix_error _ -> None

let format_name : I.format -> string = function
  | Jpeg -> "jpeg"
  | Png -> "png"
  | Webp -> "webp"
  | Gif -> "gif"
  | Svg -> "svg"

let format_of : string -> I.format option = function
  | "jpeg" -> Some I.Jpeg
  | "png" -> Some I.Png
  | "webp" -> Some I.Webp
  | "gif" -> Some I.Gif
  | "svg" -> Some I.Svg
  | _ -> None

let load file =
  let old = Option.value ~default:"" (Fs.read file) in
  let known = Hashtbl.create 64 in
  List.iter
    (fun line ->
      match String.split_on_char '\t' line with
      | [ abs; stamp; digest; format; w; h; alpha; animated ] ->
          let probed =
            match (format_of format, int_of_string_opt w, int_of_string_opt h) with
            | Some format, Some width, Some height ->
                Some { I.format; width; height; alpha = alpha = "1"; animated = animated = "1" }
            | _ -> None
          in
          Hashtbl.replace known abs
            (stamp, { digest = (if digest = "-" then None else Some digest); probed })
      | _ -> ())
    (String.split_on_char '\n' old);
  { file; old; known }

let find t abs =
  match Hashtbl.find_opt t.known abs with
  | Some (s, e) when stamp abs = Some s -> Some e
  | _ -> None

let save t entries =
  let b = Buffer.create 4096 in
  List.iter
    (fun (abs, e) ->
      (* A path with a tab or a newline is simply not remembered. *)
      match stamp abs with
      | Some s when not (String.contains abs '\t' || String.contains abs '\n') ->
          let fields =
            match e.probed with
            | Some (i : I.info) ->
                [
                  format_name i.format;
                  string_of_int i.width;
                  string_of_int i.height;
                  (if i.alpha then "1" else "0");
                  (if i.animated then "1" else "0");
                ]
            | None -> [ "-"; "-"; "-"; "-"; "-" ]
          in
          Buffer.add_string b
            (String.concat "\t" ([ abs; s; Option.value ~default:"-" e.digest ] @ fields));
          Buffer.add_char b '\n'
      | _ -> ())
    (List.sort compare entries);
  let text = Buffer.contents b in
  (* Written only when it changed: a warm compile writes nothing here. *)
  if text <> t.old then try Fs.write_atomic t.file text with Sys_error _ -> ()

let%test "entries survive a save and load while the file is unchanged" =
  Fs.with_temp_dir "lfm-index" @@ fun d ->
  let img = Filename.concat d "a.png" and file = Filename.concat d "index" in
  Fs.write_atomic img "x";
  let e =
    {
      digest = Some "abc";
      probed = Some { I.format = Png; width = 4; height = 2; alpha = true; animated = false };
    }
  in
  save (load file) [ (img, e) ];
  let found = find (load file) img = Some e in
  Unix.sleepf 0.01;
  Fs.write_atomic img "yy";
  found && find (load file) img = None
