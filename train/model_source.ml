(* lib/lang/machine_model.ml with a new fit: the file's types kept, [fitted] replaced, every float
   written as the shortest decimal that reads back exactly. *)
module MM = Lfm_lang.Machine_model

let float x =
  let s = Lfm_base.Json.shortest_float x in
  if
    String.contains s '.' || String.contains s 'e' || String.contains s 'n' || String.contains s 'i'
  then s
  else s ^ "."

let floats a = "[| " ^ String.concat "; " (Array.to_list (Array.map float a)) ^ " |]"

let profile (p : MM.profile) =
  Printf.sprintf "{ weights = %s; bias = %s }" (floats p.weights) (float p.bias)

let option f = function Some x -> "Some " ^ f x | None -> "None"

let baseline (b : MM.baseline) =
  Printf.sprintf
    "{ mean = %s;\n\
    \        scale = %s;\n\
    \        human = %s;\n\
    \        threshold = %s; document = %s;\n\
    \        refine = [| %s |] }"
    (floats b.mean) (floats b.scale) (floats b.human) (floats b.threshold)
    (option floats b.document)
    (String.concat "; " (Array.to_list (Array.map (option profile) b.refine)))

let render (m : MM.t) =
  let path = "lib/lang/machine_model.ml" in
  let current = In_channel.with_open_bin path In_channel.input_all in
  let head =
    match Lfm_base.Text.find current "let fitted" with
    | Some k -> String.sub current 0 k
    | None -> failwith "no [fitted] in " ^ path
  in
  head
  ^ Printf.sprintf
      "let fitted : t option =\n\
      \  Some\n\
      \    { features = [| %s |];\n\
      \      full = [| %s |];\n\
      \      agnostic = [| %s |];\n\
      \      langs =\n\
      \        [ %s ] }\n\
       [@@ocamlformat \"disable\"]\n"
      (String.concat "; " (Array.to_list (Array.map (Printf.sprintf "%S") m.features)))
      (String.concat "; " (Array.to_list (Array.map profile m.full)))
      (String.concat "; " (Array.to_list (Array.map profile m.agnostic)))
      (String.concat ";\n          "
         (List.map (fun (l, b) -> Printf.sprintf "(%S,\n      %s)" l (baseline b)) m.langs))
