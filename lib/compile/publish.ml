let rec mkdir_p d =
  if d <> "" && d <> "." && d <> "/" && not (Sys.file_exists d) then (
    mkdir_p (Filename.dirname d);
    Sys.mkdir d 0o755)

let rec rm_rf p =
  match Sys.is_directory p with
  | true ->
      Array.iter (fun n -> rm_rf (Filename.concat p n)) (Sys.readdir p);
      Sys.rmdir p
  | false -> Sys.remove p
  | exception Sys_error _ -> ()

let publish ~dir (outputs : Build.output list) =
  let next = dir ^ ".next" and old = dir ^ ".old" in
  try
    rm_rf next;
    List.iter
      (fun (o : Build.output) ->
        let f = Filename.concat next o.path in
        mkdir_p (Filename.dirname f);
        Out_channel.with_open_bin f (fun oc -> Out_channel.output_string oc o.bytes))
      outputs;
    rm_rf old;
    if Sys.file_exists dir then Sys.rename dir old;
    Sys.rename next dir;
    rm_rf old;
    Ok ()
  with Sys_error e -> Error e
