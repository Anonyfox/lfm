open Lfm_base

type 'a t = (Digest.t, 'a) Stage.t

let create = Stage.create

let find_or_make m ?also ~path (i : Context.input) make =
  (* During a compile the product stage already owns the result and all its reads. *)
  if Stage.active () then make ()
  else
    let date = Lfm_research.Day.to_string i.today in
    Stage.run ~scope:i.dir ~ambient:(Stage.ambient ~date ~options:[]) @@ fun () ->
    let key =
      Digest.string
        (Marshal.to_string
           ( i.id,
             i.page,
             i.pictured,
             i.config,
             i.config_file,
             i.offers,
             i.offer,
             i.lang,
             i.seller,
             i.copy,
             also )
           [])
    in
    let valid_value t = match path t with Some p -> not (i.taken p) | None -> true in
    Stage.get ~valid_value m i.dir key (fun () ->
        Stage.sources i.dir;
        make ())

let%test "an unchanged folder answers from memory; a changed file or a taken path makes it again" =
  Lfm_testkit.with_temp_dir "memo" @@ fun root ->
  Fs.write_atomic (Filename.concat root "a.md") "one";
  let m = create () and made = ref 0 in
  let taken = ref false in
  let i = Context.input (Context.v ~taken:(fun _ -> !taken) root) "x" in
  let i = { i with dir = root } in
  let get () =
    find_or_make m
      ~path:(fun _ -> Some "p")
      i
      (fun () ->
        incr made;
        !made)
  in
  let a = get () in
  let b = get () in
  Fs.write_atomic (Filename.concat root "a.md") "two";
  let c = get () in
  taken := true;
  let d = get () in
  a = 1 && b = 1 && c = 2 && d = 3
