external exchange_errno : string -> string -> int = "lfm_fs_exchange"

(* A path with a NUL byte would be cut short in C: refused before it gets there. *)
let exchange a b =
  if String.contains a '\000' || String.contains b '\000' then Error "a path holds a NUL byte"
  else
    match exchange_errno a b with
    | 0 -> Ok ()
    | e -> Error (Printf.sprintf "cannot exchange %s and %s (errno %d)" a b e)

let%test "exchange swaps two folders in one step" =
  Lfm_testkit.with_temp_dir "lfm-xchg" @@ fun d ->
  let a = Filename.concat d "a" and b = Filename.concat d "b" in
  Lfm_base.Fs.write_atomic (Filename.concat a "f") "A";
  Lfm_base.Fs.write_atomic (Filename.concat b "f") "B";
  match exchange a b with
  | Ok () ->
      Lfm_base.Fs.read (Filename.concat a "f") = Some "B"
      && Lfm_base.Fs.read (Filename.concat b "f") = Some "A"
  | Error _ -> false
