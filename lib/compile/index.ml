(* .lfm/index (6.3): each source's digest and probe result, valid while its size, mtime and inode
   hold. An unchanged image is neither read nor probed again, so a warm compile does not grow with
   the photos' bytes. It keeps only the current run's sources. *)
open Lfm_base
module I = Lfm_native.Image

type entry = { stamp : Fs.stamp; digest : string option; probed : I.info option }
type t = { file : string; old : string; known : (string, string * entry) Hashtbl.t }

let stamp = Fs.stamp
let stamp_text = Fs.stamp_text

(* The first line names the format: an index written by an older lfm is not trusted, so a fix to the
   probe takes effect at once. *)
let header = "lfm-index 3"
let format_name = I.format_name
let format_of = I.format_of_name

(* A digest as lfm writes it: an MD5 in 32 lowercase hex digits. Anything else in a damaged index is
   no digest at all, and is computed again. *)
let hex_digest d =
  String.length d = 32 && String.for_all (function '0' .. '9' | 'a' .. 'f' -> true | _ -> false) d

let load file =
  let old = Option.value ~default:"" (Fs.read file) in
  let known = Hashtbl.create 64 in
  List.iter
    (fun line ->
      match String.split_on_char '\t' line with
      | [ abs; stamp_s; digest; format; w; h; animated; cmyk; made ] ->
          let probed =
            match
              ( format_of format,
                int_of_string_opt w,
                int_of_string_opt h,
                Lfm_native.Provenance.parse made )
            with
            | Some format, Some width, Some height, Some provenance when width > 0 && height > 0 ->
                Some
                  {
                    I.format;
                    width;
                    height;
                    animated = animated = "1";
                    cmyk = cmyk = "1";
                    provenance;
                  }
            | _ -> None
          in
          (* The stamp is compared as text; the entry's own is only for saving it again. *)
          Option.iter
            (fun s ->
              Hashtbl.replace known abs
                ( stamp_s,
                  { stamp = s; digest = (if hex_digest digest then Some digest else None); probed }
                ))
            (Fs.stamp_of_text stamp_s)
      | _ -> ())
    (match String.split_on_char '\n' old with h :: lines when h = header -> lines | _ -> []);
  { file; old; known }

let find ?stamp:known t abs =
  match Hashtbl.find_opt t.known abs with
  | Some (s, e)
    when Option.map stamp_text (match known with Some s -> s | None -> stamp abs) = Some s ->
      Some e
  | _ -> None

let save ?(now = Unix.gettimeofday ()) t entries =
  let b = Buffer.create 4096 in
  Buffer.add_string b header;
  Buffer.add_char b '\n';
  List.iter
    (fun (abs, e) ->
      (* Each entry keeps the stamp taken before its digest and probe were computed, so a file edited
         meanwhile is computed again next time. A path with a tab or a newline, or a file changed
         just now, is simply not remembered. *)
      if Fs.settled ~now e.stamp && not (String.contains abs '\t' || String.contains abs '\n') then (
        let s = stamp_text e.stamp in
        let fields =
          match e.probed with
          | Some (i : I.info) ->
              [
                format_name i.format;
                string_of_int i.width;
                string_of_int i.height;
                (if i.animated then "1" else "0");
                (if i.cmyk then "1" else "0");
                Lfm_native.Provenance.to_string i.provenance;
              ]
          | None -> [ "-"; "-"; "-"; "-"; "-"; "-" ]
        in
        Buffer.add_string b
          (String.concat "\t" ([ abs; s; Option.value ~default:"-" e.digest ] @ fields));
        Buffer.add_char b '\n'))
    (List.sort compare entries);
  let text = Buffer.contents b in
  (* Written only when it changed: a warm compile writes nothing here. *)
  if text <> t.old then try Fs.write_atomic t.file text with Sys_error _ -> ()

let%test "entries survive a save and load while the file is unchanged" =
  Lfm_testkit.with_temp_dir "lfm-index" @@ fun d ->
  let img = Filename.concat d "a.png" and file = Filename.concat d "index" in
  Fs.write_atomic img "x";
  let e =
    {
      stamp = Option.get (stamp img);
      digest = Some (Digest.to_hex (Digest.string "x"));
      probed =
        Some
          {
            I.format = Png;
            width = 4;
            height = 2;
            animated = false;
            cmyk = false;
            provenance = Lfm_native.Provenance.Generated "C2PA manifest: trainedAlgorithmicMedia";
          };
    }
  in
  save ~now:(e.stamp.mtime +. 10.) (load file) [ (img, e) ];
  let found = find (load file) img = Some e in
  Unix.sleepf 0.01;
  Fs.write_atomic img "yy";
  found && find (load file) img = None

let%test "a file changed just before the save is not remembered" =
  Lfm_testkit.with_temp_dir "lfm-index" @@ fun d ->
  let img = Filename.concat d "a.png" and file = Filename.concat d "index" in
  Fs.write_atomic img "x";
  let s = Option.get (stamp img) in
  save ~now:(s.mtime +. 0.5) (load file)
    [ (img, { stamp = s; digest = Some (Digest.to_hex (Digest.string "x")); probed = None }) ];
  find (load file) img = None

let%test "a copy that keeps size and mtime is still new; an index of another format is not read" =
  Lfm_testkit.with_temp_dir "lfm-index" @@ fun d ->
  let img = Filename.concat d "a.png" and file = Filename.concat d "index" in
  Fs.write_atomic img "x";
  let s = Option.get (stamp img) in
  save ~now:(s.mtime +. 10.) (load file)
    [ (img, { stamp = s; digest = Some (Digest.to_hex (Digest.string "x")); probed = None }) ];
  let kept = find (load file) img <> None in
  Unix.sleepf 0.01;
  (* As cp -p or rsync -t: other bytes of the same size, the old mtime put back. *)
  Out_channel.with_open_bin img (fun oc -> output_string oc "y");
  Unix.utimes img s.mtime s.mtime;
  let changed = find (load file) img = None in
  Fs.write_atomic file
    ("lfm-index 1\n" ^ String.concat "\t" [ img; "1:0x0p+0:1"; "abc"; "png"; "1"; "1"; "0"; "0" ]);
  kept && changed && find (load file) img = None

let%test "a damaged entry's digest or size is not trusted" =
  Lfm_testkit.with_temp_dir "lfm-index" @@ fun d ->
  let img = Filename.concat d "a.png" and file = Filename.concat d "index" in
  Fs.write_atomic img "x";
  let st = stamp_text (Option.get (stamp img)) in
  Fs.write_atomic file
    (header ^ "\n" ^ String.concat "\t" [ img; st; "short"; "png"; "-4"; "2"; "0"; "0"; "photo" ]);
  find (load file) img = Some { stamp = Option.get (stamp img); digest = None; probed = None }
