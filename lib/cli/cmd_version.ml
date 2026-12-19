open Lfm_base
open Output

(* The third-party notices built into this binary (THIRD_PARTY_NOTICES.txt, release/notices), read
   on demand. The gzip member (lib/cli/dune) has a 10-byte header with no optional fields, then the
   raw deflate stream, then 8 bytes of CRC-32 and size. *)
let notices =
  lazy
    (let gz = List.assoc "notices" Notices_data.files in
     match Zip.inflate (String.sub gz 10 (String.length gz - 18)) with
     | Ok text -> text
     | Error e -> failwith ("the built-in notices do not decode: " ^ e))

(* lfm version: this lfm and the engines linked into it; with --licenses, the notices. *)
let run ~json (p : Args.parsed) =
  if Args.has p Spec.licenses then
    print_report ~json ~strict:false
      ~body:(fun _ -> Lazy.force notices ^ "\n")
      (Report.make "version"
         ~headline:("lfm " ^ Version.current ^ " is MIT-licensed; it contains the following")
         ~data:[ ("version", `String Version.current); ("licenses", `String (Lazy.force notices)) ]
         ~next:"run lfm for the guide")
  else
    let engines = Lfm_native.engines () in
    let data =
      [
        Lfm_lang.Freq.attribution;
        Lfm_lang.Vectors.attribution;
        Lfm_lang.Norms.attribution;
        Lfm_native.Xsd.attribution;
      ]
    in
    let body _ =
      Printf.sprintf "engines  %s\ndata     %s\nlicences lfm version --licenses\n"
        (String.concat " · " (List.map (fun (k, v) -> k ^ " " ^ v) engines))
        (String.concat "\n         " data)
    in
    print_report ~body ~json ~strict:false
      (Report.make "version" ~headline:("lfm " ^ Version.current)
         ~data:
           [
             ("version", `String Version.current);
             ("engines", `Assoc (List.map (fun (k, v) -> (k, `String v)) engines));
             ("data", `List (List.map (fun d -> `String d) data));
           ]
         ~next:"run lfm for the guide")

let%test "the notices are current: written from the lock files and inputs as they are now" =
  (* The header's "inputs <sha256> <file>…" line, recomputed from the files it names. *)
  match
    List.find_opt
      (String.starts_with ~prefix:"inputs ")
      (String.split_on_char '\n' (Lazy.force notices))
  with
  | None -> false
  | Some line -> (
      match String.split_on_char ' ' line with
      | _ :: digest :: (_ :: _ as files) ->
          let read f = In_channel.with_open_bin (Filename.concat "../.." f) In_channel.input_all in
          Digestif.SHA256.(to_hex (digestv_string (List.map read files))) = digest
      | _ -> false)

let%test "the notices cover each part of the binary and its data" =
  List.for_all
    (Text.contains (Lazy.force notices))
    [
      "Rust crates";
      "\nstylo ";
      "github.com/evanw/esbuild";
      "Go runtime and standard library";
      "\neio ";
      "\nocaml ";
      "liburing";
      "Lora";
      "KaTeX fonts";
      "Word frequencies";
    ]
