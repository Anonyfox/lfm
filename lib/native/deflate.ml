(* native/rust/src/deflate.rs. *)
open Engine

let level = 6

let compress ?(level = level) inputs =
  if inputs = [] then Ok []
  else
    let w = Frame.writer ~size:(List.fold_left (fun n d -> n + String.length d) 0 inputs) () in
    let request =
      Frame.encode w
        (`Assoc [ ("level", `Int level); ("inputs", `List (List.map (Frame.blob w) inputs)) ])
    in
    call "the compressor (zlib-rs)" deflate_compress request (fun v blob ->
        List.map
          (fun (_, o) ->
            let crc = int "crc" o in
            if crc < 0 || crc > 0xFFFFFFFF then malformed "crc";
            (blob o "data_blob", Int32.of_int crc))
          (paired "inputs" inputs (list "outputs" v)))

let compressor inputs = Result.to_option (compress inputs)
let store files = Lfm_base.Zip.store ~deflate:compressor files
let ordered files = Lfm_base.Zip.ordered ~deflate:compressor files

(* ── Tests ── *)

let%test "each input deflated with its CRC-32, the same bytes every time, in parallel or not" =
  let big =
    String.concat "" (List.init 4000 (fun i -> Printf.sprintf "<c r=\"A%d\"><v>%d</v></c>" i i))
  in
  let inputs = [ big; "123456789"; ""; big ^ "x" ] in
  match (compress inputs, compress inputs, compress ~level:1 [ "123456789" ]) with
  | Ok a, Ok b, Ok [ (_, c) ] ->
      a = b && c = 0xCBF43926l
      && List.map snd a = List.map Lfm_base.Zip.crc32 inputs
      && String.length (fst (List.hd a)) * 4 < String.length big
  | _ -> false

let%test "a level outside 1 to 9 is an error" = Result.is_error (compress ~level:0 [ "x" ])

let%test "unzip tests a deflated archive and reads back every entry [budget 300ms: unzip processes]"
    =
  let xml = String.concat "" (List.init 2000 (fun i -> Printf.sprintf "<row r=\"%d\"/>" i)) in
  let files =
    [
      ("mimetype", "application/epub+zip");
      ("a.xml", xml);
      ("b.txt", "short");
      ("c.jpg", "\xff\xd8\xff");
    ]
  in
  let z = ordered files in
  Option.map (List.map (fun (n, m, _, _) -> (n, m))) (Lfm_base.Zip.entries z)
  = Some [ ("mimetype", 0); ("a.xml", 8); ("b.txt", 0); ("c.jpg", 0) ]
  && String.length z < String.length xml / 5
  && Lfm_testkit.with_temp_dir "deflate" (fun d ->
      let f = Filename.concat d "x.zip" in
      Lfm_base.Fs.write_atomic f z;
      Sys.command (Printf.sprintf "unzip -tq %s >/dev/null 2>&1" (Filename.quote f)) = 0
      && Sys.command
           (Printf.sprintf "unzip -p %s a.xml | cmp -s - %s" (Filename.quote f)
              (Filename.quote
                 (let p = Filename.concat d "a.xml" in
                  Lfm_base.Fs.write_atomic p xml;
                  p)))
         = 0)
