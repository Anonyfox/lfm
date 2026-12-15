(* The rewrite keeps site fixtures inline. Take every literal containing
   template syntax, including fragments and deliberate parser failures. *)
let template s =
  let rec search i =
    match String.index_from_opt s i '{' with
    | Some j when j + 1 < String.length s -> String.contains "{%#" s.[j + 1] || search (j + 1)
    | _ -> false
  in
  search 0

let cases = ref []

let add file s =
  if not (String.is_valid_utf_8 s) then failwith ("invalid template in " ^ file);
  cases := (file, s) :: !cases

let rec config file (v : Lfm_base.Json.t) =
  match v with
  | `String s when template s -> add file s
  | `List xs -> List.iter (config file) xs
  | `Assoc xs -> List.iter (fun (_, x) -> config file x) xs
  | _ -> ()

let collect file =
  (* Preprocessed ASTs are binary copies. The hand-written sources are
     collected once. The oracle's own cases run separately. *)
  if Filename.check_suffix file ".pp.ml" || file = "../../lib/tmpl/differential.ml" then ()
  else
    In_channel.with_open_bin file @@ fun ic ->
    if Filename.check_suffix file ".json" then
      config file (Result.get_ok (Lfm_base.Json.of_string (In_channel.input_all ic)))
    else if Filename.check_suffix file ".sh" then
      In_channel.input_all ic |> String.split_on_char '\''
      |> List.iter (fun s -> if template s then add file s)
    else if not (Filename.check_suffix file ".ml") then add file (In_channel.input_all ic)
    else
      let lexbuf = Lexing.from_channel ic in
      Location.init lexbuf file;
      Lexer.init ();
      let rec tokens () =
        match Lexer.token lexbuf with
        | Parser.EOF -> ()
        | Parser.STRING (s, loc, _)
          when String.is_valid_utf_8 s
               && (template s || (String.contains s '<' && String.contains s '>')) ->
            add (Printf.sprintf "%s:%d" file loc.loc_start.pos_lnum) s;
            tokens ()
        | _ -> tokens ()
      in
      try tokens () with Lexer.Error _ -> failwith file

let () =
  List.iter collect (List.sort String.compare (List.tl (Array.to_list Sys.argv)));
  Marshal.to_channel stdout (List.rev !cases) []
