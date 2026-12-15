open Lfm_base

type ('key, 'a) t = ('key, 'a) Stage.t

let create = Stage.create

let standalone m ~dir ?today ?valid_value ?(sources = fun () -> []) ~key make =
  (* During a compile the product stage already owns the result and all its reads. *)
  if Stage.active () then make ()
  else
    let date = match today with None -> "" | Some day -> Lfm_research.Day.to_string day in
    Stage.run ~scope:dir ~ambient:(Stage.ambient ~date ~options:[]) @@ fun () ->
    Stage.get ?valid_value m dir (key ()) @@ fun () ->
    Stage.sources dir;
    List.iter Stage.sources (sources ());
    make ()

type 'a product = (Digest.t, 'a * (string * bool) list) t

let find_or_make m ?also (i : Context.input) make =
  let key () =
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
  (* Record the lookup itself. A public path can depend on its first
       segment, and a rejected path is absent from the returned product. *)
  let valid_value (_, checks) = List.for_all (fun (path, was) -> i.taken path = was) checks in
  fst
    (standalone m ~dir:i.dir ~today:i.today ~key ~valid_value (fun () ->
         let checks = ref [] in
         let taken path =
           let answer = i.taken path in
           checks := (path, answer) :: !checks;
           answer
         in
         let result = make { i with taken } in
         (result, !checks)))

let%test "an unchanged folder answers from memory; a changed file or a taken path makes it again" =
  Lfm_testkit.with_temp_dir "memo" @@ fun root ->
  Fs.write_atomic (Filename.concat root "a.md") "one";
  let m = create () and made = ref 0 in
  let taken = ref false in
  let i = Context.input (Context.v ~taken:(fun _ -> !taken) root) "x" in
  let i = { i with dir = root } in
  let get () =
    find_or_make m i (fun input ->
        ignore (input.taken "p");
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

let%test "a public path follows its top folder through occupation and release" =
  Lfm_testkit.with_temp_dir "memo-path" @@ fun root ->
  let occupied = ref false in
  let config =
    Result.get_ok
      (Lfm_site.Config.parse ~file:"lfm.json"
         {|{"deliverables":{"deck":{"sell":"free","path":"books/sample"}}}|})
  in
  let taken path = path = "books" && !occupied in
  let i = Context.input (Context.v ~config ~taken root) "deck" in
  Fs.mkdir_p i.dir;
  let m = create () in
  let get () =
    find_or_make m i (fun i ->
        Settings.read ~kind:"deck" ~config:Deliver_rules.path ~seller:false i)
  in
  let available = get () in
  occupied := true;
  let blocked = get () in
  let still_blocked = get () in
  occupied := false;
  let restored = get () in
  (fst available).path = Some "books/sample"
  && snd available = []
  && (fst blocked).path = None
  && List.map (fun (d : Diagnostic.t) -> d.rule) (snd blocked) = [ Rule.id Deliver_rules.path ]
  && still_blocked == blocked && restored = available

let%test "the compile stage owns reads without entering or overwriting standalone memory" =
  Lfm_testkit.with_temp_dir "memo-active" @@ fun dir ->
  let m = create () and calls = ref 0 in
  let get ~nested =
    standalone m ~dir
      ~key:(fun () ->
        assert (not nested);
        1)
      (fun () ->
        incr calls;
        !calls)
  in
  let first = get ~nested:false in
  let during = Stage.run ~scope:"outer" ~ambient:"compile" (fun () -> get ~nested:true) in
  first = 1 && during = 2 && get ~nested:false = 1
