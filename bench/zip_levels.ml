(* What each DEFLATE level costs and saves on the archives lfm writes, in process: every argument is
   a spreadsheet folder (its .xlsx files are built), an archive (.epub, .xlsx, .zip: its entries) or
   a plain file (all plain files together make one package ZIP, as a shop's). For each, the stored
   size, then each level's bytes and median milliseconds.

     zip_levels <folder | archive | file>...

   OUT=<folder> also writes each archive there at lfm's level, for unzip -t and the like. *)
open Lfm_spreadsheet

let median l =
  let a = Array.of_list l in
  Array.sort compare a;
  a.(Array.length a / 2)

let ms f =
  let t0 = Unix.gettimeofday () in
  let x = f () in
  (x, (Unix.gettimeofday () -. t0) *. 1000.)

let archives path =
  if Sys.is_directory path then
    let t =
      Deliverable.make
        ~verify:(fun ~today:_ _ -> [])
        {
          Deliverable.dir = path;
          config = None;
          config_file = "lfm.json";
          offers = [];
          offer = None;
          taken = (fun _ -> false);
          today = 46314;
          lang = "en";
          seller = None;
          copy = None;
        }
    in
    List.map (fun (f : Deliverable.file) -> (f.name, f.written.parts)) t.files
  else
    match Lfm_testkit.unzip (In_channel.with_open_bin path In_channel.input_all) with
    | Some entries ->
        (* EPUB's mimetype first, as lfm writes it. *)
        let first, rest = List.partition (fun (n, _) -> n = "mimetype") entries in
        [ (Filename.basename path, first @ rest) ]
    | None -> []

let () =
  let args = List.tl (Array.to_list Sys.argv) in
  let plain, packed =
    List.partition
      (fun p ->
        (not (Sys.is_directory p))
        && not (List.mem (Filename.extension p) [ ".epub"; ".xlsx"; ".zip" ]))
      args
  in
  let sets =
    List.concat_map archives packed
    @
    if plain = [] then []
    else
      [
        ( "package.zip",
          List.map
            (fun p -> (Filename.basename p, In_channel.with_open_bin p In_channel.input_all))
            plain );
      ]
  in
  List.iter
    (fun (name, files) ->
      Printf.printf "%s: stored %d KB" name (String.length (Lfm_base.Zip.ordered files) / 1024);
      List.iter
        (fun level ->
          let deflate l = Result.to_option (Lfm_native.Deflate.compress ~level l) in
          let runs = List.init 9 (fun _ -> ms (fun () -> Lfm_base.Zip.ordered ~deflate files)) in
          Printf.printf ", level %d %d KB %.1f ms" level
            (String.length (fst (List.hd runs)) / 1024)
            (median (List.map snd runs)))
        [ 1; 6; 9 ];
      print_newline ();
      Option.iter
        (fun d ->
          Out_channel.with_open_bin (Filename.concat d name) (fun oc ->
              output_string oc (Lfm_native.Deflate.ordered files)))
        (Sys.getenv_opt "OUT"))
    sets
