let%fixture in_tree f = Lfm_base.Fs.fixture_tree "../testdata/briefing" f

let%fixture briefing () =
  in_tree @@ fun () ->
  let dir = "../testdata/briefing" in
  let config = {|{"sell": "shops"}|} in
  let config = Result.to_option (Lfm_site.Config.parse ~file:"lfm.json" config) in
  (* A retry must build again too. An active compile scope bypasses the standalone memo. *)
  Lfm_base.Stage.run ~scope:dir ~ambient:(Lfm_base.Stage.ambient ~date:"" ~options:[]) @@ fun () ->
  Lfm_deck.Deliverable.make
    {
      (Lfm_deliver.Context.input (Lfm_deliver.Context.v dir) "deck") with
      dir;
      config;
      config_file = "lfm.json";
      seller = Some "Riverside Press";
    }

let%test
    "sold in shops: a package per language with its ZIP and listing images from the real slides \
     [budget 6000ms: two decks built and printed, six 3000 x 2250 images painted]" =
  let t = briefing () in
  List.iter
    (fun d -> print_endline (Lfm_base.Json.to_string (Lfm_base.Diagnostic.to_json d)))
    t.findings;
  let files = List.map fst t.distribution in
  Sys.getenv_opt "LFM_KEEP_PICTURES"
  |> Option.iter (fun d ->
      List.iter
        (fun (p, b) ->
          if Filename.check_suffix p ".jpg" then
            Lfm_base.Fs.write_atomic
              (Filename.concat d (String.map (function '/' -> '_' | c -> c) p))
              b)
        t.distribution);
  t.findings = []
  && List.for_all
       (fun f -> List.mem f files)
       [
         "en/fire-safety-briefing-en.zip";
         "en/images/01-fire-safety-briefing.jpg";
         "en/images/02-fire-safety-briefing-notes.jpg";
         "en/images/03-works-with.jpg";
         "de/images/01-brandschutzunterweisung.jpg";
         "de/README.md";
       ]
