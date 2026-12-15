(* Check before inline tests are expanded or stripped. An opened or aliased
   IO module hides the origin of its calls, so require qualified names. *)
open Ppxlib

let rec library = function
  | "lib" :: lib :: path -> Some (lib, String.concat "/" path)
  | _ :: rest -> library rest
  | [] -> None

let edge = function
  | "base", "fs.ml" -> true
  | ("compile" | "dev" | "agent" | "cli" | "migrate" | "skills" | "tools"), _ -> true
  | "testkit", _ -> true (* Temporary trees and independent unzip validation. *)
  | _ -> false

let unqualified = function
  | "open_in" | "open_in_bin" | "open_in_gen" | "open_out" | "open_out_bin" | "open_out_gen"
  | "close_in" | "close_out" | "close_in_noerr" | "close_out_noerr" | "input_char" | "input_line"
  | "input_byte" | "input_binary_int" | "input_value" | "really_input" | "really_input_string"
  | "output_string" | "output_substring" | "output_bytes" | "output_binary_int" | "output_value"
  | "output_char" | "output_byte" | "in_channel_length" | "out_channel_length" | "seek_in"
  | "seek_out" | "read_line" ->
      true
  | _ -> false

let rec forbidden ~test file = function
  | "Stdlib" :: (_ :: _ as rest) -> forbidden ~test file rest
  (* Only these inline tests need an external program, a real link, a
     timestamp change or a write to an already watched inode. *)
  (* One long-lived MiniJinja oracle, reading its framed responses. *)
  | [ "Unix"; ("open_process_args" | "close_process") ]
    when test && file = ("tmpl", "differential.ml") ->
      false
  | [ "input_line" ] when test && file = ("tmpl", "differential.ml") -> false
  (* Independent validation with unzip and xmllint. *)
  | [ "Sys"; "command" ]
    when test
         && List.mem file
              [
                ("base", "zip.ml");
                ("native", "deflate.ml");
                ("book", "epub.ml");
                ("spreadsheet", "deliverable.ml");
              ] ->
      false
  (* Exercise link traversal and snapshot alias handling on the host. *)
  | [ "Unix"; "symlink" ]
    when test
         && List.mem file
              [ ("base", "snapshot.ml"); ("base", "human.ml"); ("native", "lfm_native.ml") ] ->
      false
  (* Force clock skew for the stamp invalidation test. *)
  | [ "Unix"; "utimes" ] when test && file = ("base", "stage.ml") -> false
  (* Keep the inode while testing an in-place watcher event. *)
  | ([ "Out_channel"; "with_open_bin" ] | [ "output_string" ])
    when test && file = ("native", "watch.ml") ->
      false
  | [ name ] -> unqualified name
  (* Clocks, process identity, environment and error formatting never open a file.
     Tty also queries capabilities of a descriptor supplied by the CLI. *)
  | [ "Unix"; "isatty" ] when file = ("tty", "tty.ml") -> false
  | [
      "Unix";
      ( "gettimeofday" | "gmtime" | "localtime" | "time" | "getpid" | "environment"
      | "error_message" | "sleepf" );
    ] ->
      false
  | ( "Unix" | "UnixLabels" | "In_channel" | "Out_channel" | "Stdlib__In_channel"
    | "Stdlib__Out_channel" )
    :: _ ->
      true
  | [
      ("Sys" | "Stdlib__Sys");
      ( "file_exists" | "is_directory" | "is_regular_file" | "readdir" | "remove" | "rename"
      | "command" | "mkdir" | "rmdir" | "chdir" );
    ] ->
      true
  | [ "Filename"; ("temp_file" | "open_temp_file") ] | [ "Digest"; "file" ] -> true
  | [ "Fs"; ("write_atomic" | "install" | "unlink" | "rm_rf" | "mkdir_p" | "exchange") ]
  | [ "Lfm_base"; "Fs"; ("write_atomic" | "install" | "unlink" | "rm_rf" | "mkdir_p" | "exchange") ]
    ->
      not test
  | _ -> false

let check structure =
  let visit =
    object (self)
      inherit Ast_traverse.iter as super
      val mutable test = false

      method! structure_item item =
        let saved = test in
        (match item.pstr_desc with
        | Pstr_extension (({ txt = "test" | "test_unit" | "prop" | "fixture"; _ }, _), _) ->
            test <- true
        | _ -> ());
        super#structure_item item;
        test <- saved

      method private inspect ~module_ { txt; loc } =
        match library (String.split_on_char '/' loc.loc_start.pos_fname) with
        | None -> ()
        | Some file when edge file -> ()
        | Some file ->
            let path = Longident.flatten_exn txt in
            let bad =
              if module_ then
                List.mem
                  (List.hd (List.rev path))
                  [
                    "Unix";
                    "UnixLabels";
                    "Sys";
                    "Stdlib__Sys";
                    "In_channel";
                    "Out_channel";
                    "Stdlib";
                    "Filename";
                    "Digest";
                  ]
              else forbidden ~test file path
            in
            if bad then
              Location.raise_errorf ~loc "Filesystem boundary: %s belongs in Fs or an edge library"
                (String.concat "." path)

      method! expression e =
        (match e.pexp_desc with Pexp_ident id -> self#inspect ~module_:false id | _ -> ());
        super#expression e

      method! module_expr m =
        (match m.pmod_desc with Pmod_ident id -> self#inspect ~module_:true id | _ -> ());
        super#module_expr m
    end
  in
  visit#structure structure;
  structure
