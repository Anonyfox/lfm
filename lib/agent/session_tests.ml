let%fixture site f =
  Testsite.with_state @@ fun d ->
  let root = Testsite.site d in
  let a = Filename.concat root "index/page.html" and b = Filename.concat root "other/page.html" in
  let project =
    Lfm_site.Discover.Site
      {
        root;
        pages =
          [
            { products = []; dir = Filename.dirname a; path = "/" };
            { products = []; dir = Filename.dirname b; path = "/other" };
          ];
        scope = [];
        components = [];
      }
  in
  let trace = Lfm_base.Stage.trace ~early:(fun _ _ -> ()) in
  Lfm_base.Stage.run ~trace ~scope:root ~ambient:"test" (fun () ->
      Lfm_base.Stage.depend (Filename.dirname a) [ "_shared/logo" ]);
  let graph = Impact.create root (Some project) trace in
  let t = Sessions.create ~root ~url:"preview" in
  let build changes findings =
    Sessions.update t graph changes { Lfm_compile.Compile.no_work with findings }
  in
  f t a b build

let%fixture tool t id action files = Sessions.tool t (Rpc.request ~files (Check action)) id

let%fixture edit t id file =
  tool t id Pre [ file ];
  let change = Sessions.observe t file in
  tool t id Hook [ file ];
  change

let%fixture answer t id = Sessions.answer t id ~name:"site" ~ms:12. ~printed:false
let%fixture gate t id = Sessions.gate t id "site"

let%fixture error ?line file msg =
  Lfm_base.Rule.at Lfm_compile.Compile_rules.page_missing file ?line msg ~fix:"Add the page."

let%test "a concept edit with no new findings never repeats an older error, even on the edited page"
    =
  site @@ fun t a b build ->
  let findings = [ error b "elsewhere"; error a "already here" ] in
  build [] findings;
  build [ edit t "a" (Filename.concat (Filename.dirname a) "concept.md") ] findings;
  answer t "a" = "" && Lfm_base.Text.contains (gate t "a") "already here" && gate t "a" = ""

let%test "a moved error keeps its owner, never blocks another editor, and a fix reaches its owner" =
  site @@ fun t a _ build ->
  build [] [];
  Lfm_base.Fs.write_atomic a "broken";
  build [ edit t "a" a ] [ error ~line:1 a "broken" ];
  let first = answer t "a" in
  Lfm_base.Fs.write_atomic a "\n\nbroken";
  build [ edit t "b" a ] [ error ~line:3 a "broken" ];
  let moved = answer t "b" = "" && answer t "a" = "" && gate t "b" = "" && gate t "a" <> "" in
  build [ edit t "b" a ] [];
  Lfm_base.Text.contains first "broken"
  && moved
  && Lfm_base.Text.contains (answer t "a") "fixed 1"
  && gate t "a" = ""

let%test
    "overlapping shells both hear their error, a person's edit has no owner, background writes \
     fall back to page editors" =
  site @@ fun t a b build ->
  build [] [];
  tool t "a" Pre [];
  tool t "b" Pre [];
  let shared = Sessions.observe t a in
  tool t "a" Hook [];
  tool t "b" Hook [];
  let one = error a "both" and other = error b "person" in
  build [ shared; Sessions.observe t b ] [ one; other ];
  let heard id =
    let text = answer t id in
    Lfm_base.Text.contains text "both" && not (Lfm_base.Text.contains text "person")
  in
  let first = heard "a" && heard "b" in
  build [ Sessions.observe t a ] [ one; other; error a "background" ];
  first
  && Lfm_base.Text.contains (answer t "a") "background"
  && Lfm_base.Text.contains (answer t "b") "background"
  && answer t "stranger" = ""
  && gate t "stranger" = ""

let%test "a shared change only names old errors once, a new one belongs to its author until exit" =
  site @@ fun t a _ build ->
  let logo = Filename.concat (Filename.dirname (Filename.dirname a)) "_shared/logo/index.html" in
  let old = error a "old" and fresh = error a "logo" in
  build [] [ old ];
  build [ edit t "shared" logo ] [ old ];
  let once = Lfm_base.Text.contains (answer t "shared") "already there" && gate t "shared" = "" in
  build [ edit t "shared" logo ] [ old ];
  let twice = answer t "shared" = "" in
  build [ edit t "shared" logo ] [ fresh ];
  let owned = Lfm_base.Text.contains (answer t "shared") "logo" in
  build [ edit t "local" a ] [ fresh ];
  let quiet = gate t "local" = "" in
  Sessions.leave t "shared";
  once && twice && owned && quiet && gate t "local" <> ""

let%test
    "an early answer is private and the next answer has the rest, a compile advances the same \
     cursor" =
  site @@ fun t a _ build ->
  build [] [];
  let change = edit t "a" a and first = error a "first" and last = error a "second" in
  let offer = Option.get (Sessions.early t [ change ] None [] first 3) in
  let private_ =
    offer "b" = None && Lfm_base.Text.contains (Option.get (offer "a")) "still checking 3 pages"
  in
  build [ change ] [ first; last ];
  let rest = answer t "a" in
  build [ edit t "a" a ] [ last ];
  private_
  && Lfm_base.Text.contains rest "second"
  && (not (Lfm_base.Text.contains rest "first"))
  && Sessions.answer t "a" ~name:"site" ~ms:1. ~printed:true = ""
  && answer t "a" = ""
  && gate t "a" <> ""

let%test "the target of a broken link owns the finding on its source" =
  site @@ fun t a b build ->
  build [] [];
  let g = Option.get (Sessions.graph t) in
  let other = error a "missing link target" in
  let trace = Lfm_base.Stage.trace ~early:(fun _ _ -> ()) in
  let root = Filename.dirname (Filename.dirname a) in
  Lfm_base.Stage.run ~scope:root ~ambient:"test" ~trace (fun () ->
      Lfm_base.Stage.relate other [ "/other/" ]);
  let next = Impact.create ~previous:g root None trace in
  Sessions.update t next
    [ edit t "target" b ]
    { Lfm_compile.Compile.no_work with findings = [ other ] };
  Lfm_base.Text.contains (answer t "target") "missing link target" && gate t "source" = ""

let%test
    "two shells without pre-tool hooks hear a completed change but only the named editor hears an \
     edit" =
  site @@ fun t a b build ->
  build [] [];
  let writes = [ Sessions.observe t a; Sessions.observe t b ] in
  build writes [ error a "shell"; error b "named" ];
  tool t "edit" Hook [ b ];
  tool t "shell1" Hook [];
  tool t "shell2" Hook [];
  let got id =
    let text = answer t id in
    Lfm_base.Text.contains text "shell"
    && (not (Lfm_base.Text.contains text "named"))
    && answer t id = ""
  in
  got "shell1" && got "shell2" && Lfm_base.Text.contains (answer t "edit") "named"

let%test "a compile tool consumes exactly the verdict printed, not a later edit" =
  site @@ fun t a _ build ->
  build [] [];
  let tool action = Sessions.tool t (Rpc.request ~call:"shell" ~printed:true (Check action)) "a" in
  tool Pre;
  build [ Sessions.observe t a ] [ error a "printed" ];
  Sessions.compiled t None;
  tool Hook;
  let quiet = answer t "a" = "" in
  tool Pre;
  Sessions.compiled t None;
  build [ Sessions.observe t a ] [ error a "afterwards" ];
  tool Hook;
  quiet && Lfm_base.Text.contains (answer t "a") "afterwards"

let%test "only the page being worked on contributes research progress and a phase block" =
  site @@ fun t a _ initial ->
  initial [] [];
  let g = Option.get (Sessions.graph t) in
  let b path progress phase : Lfm_compile.Compile.brief =
    { path; progress; phase; in_site = true; stores_only = false; empty = false; data = `Null }
  in
  let build changes p phase =
    Sessions.update t g changes
      {
        Lfm_compile.Compile.no_work with
        briefs = [ b "/other" "not mine" Research; b "/" p phase ];
      }
  in
  build [] "one" Research;
  build [ edit t "a" a ] "two" Research;
  let moved = answer t "a" in
  let quiet = answer t "a" = "" && gate t "other" = "" in
  let held = Lfm_base.Text.contains (gate t "a") "research" && gate t "a" = "" in
  build [ edit t "a" a ] "" Design;
  let next = answer t "a" in
  Lfm_base.Text.contains moved "two"
  && (not (Lfm_base.Text.contains moved "not mine"))
  && quiet && held
  && Lfm_base.Text.contains next "concept.md"

let%test "an edit settled after a watcher run takes precedence over the overlapping shell" =
  site @@ fun t a _ build ->
  build [] [];
  tool t "shell" Pre [];
  let write = Sessions.observe t a in
  build [ write ] [ error a "late" ];
  tool t "editor" Hook [ a ];
  tool t "shell" Hook [];
  Lfm_base.Text.contains (answer t "editor") "late" && answer t "shell" = "" && gate t "shell" = ""

let%test "gate names the page, the session view and the frames notice name only its writer" =
  site @@ fun t _ b build ->
  build [] [];
  let w = edit t "claude-abcdef" b in
  let d = error b "broken" in
  build [ w ] [ d ];
  Sessions.frames t [ w ] [ "/"; "/other" ];
  let text = answer t "claude-abcdef" in
  Sessions.by t d = "claude abcd"
  && Sessions.people t = [ ("claude abcd", [ "other/page.html" ], [ d ]) ]
  && Lfm_base.Text.contains text "frames  .lfm/frames/other/{phone,tablet,desktop}.png"
  && String.starts_with ~prefix:"other has 1 error" (gate t "claude-abcdef")
  && answer t "b" = ""
  && answer t "claude-abcdef" = ""

let%test "an early error counts only unfinished pages reached by the waiting session" =
  site @@ fun t a b build ->
  build [] [];
  let change = edit t "a" a and other = edit t "b" b in
  let offer =
    Option.get
      (Sessions.early t [ change; other ] (Some [ "/other" ]) [ "/"; "/other" ] (error a "mine") 1)
  in
  offer "b" = None && Lfm_base.Text.contains (Option.get (offer "a")) "still checking site rules"

let%test "a late post-tool claim receives the frames even when the watcher won the race" =
  site @@ fun t _ b build ->
  build [] [];
  let w = Sessions.observe t b in
  build [ w ] [];
  Sessions.frames t [ w ] [ "/other" ];
  tool t "a" Hook [ b ];
  Lfm_base.Text.contains (answer t "a") "frames  .lfm/frames/other/" && answer t "a" = ""

let%test "an early frame notice and a changing-files warning each arrive once" =
  site @@ fun t _ b build ->
  build [] [];
  let change = edit t "a" b and d = error b "new" in
  let early = Option.get (Sessions.early t [ change ] (Some [ "/other" ]) [ "/other" ] d 3) in
  let first = Option.get (early "a") in
  build [ change ] [ d ];
  Sessions.changing t [ "/other" ];
  Sessions.frames t [ change ] [ "/other" ];
  Lfm_base.Text.contains first "still checking 1 page"
  && Lfm_base.Text.contains first ".lfm/frames/other/"
  && answer t "a" = "files are still changing"
  && answer t "a" = ""
  && answer t "b" = ""

let%test "an early notice suppresses only that drawing, never the next edit of the same page" =
  site @@ fun t _ b build ->
  build [] [];
  let w = edit t "a" b and d = error b "first" in
  let early = Option.get (Sessions.early t [ w ] None [ "/other" ] d 1) in
  ignore (Option.get (early "a"));
  build [ w ] [ d ];
  Sessions.frames t [ w ] [ "/other" ];
  let w = edit t "a" b in
  build [ w ] [];
  Sessions.frames t [ w ] [ "/other" ];
  Lfm_base.Text.contains (answer t "a") ".lfm/frames/other/" && answer t "a" = ""

let%test "a fresh listener restores the two editors from the ledger without reviving calls" =
  site @@ fun t a b build ->
  build [] [];
  let changes = [ edit t "alice" a; edit t "bob" b ] in
  let one = error a "first" and two = error b "second" in
  build changes [ one; two ];
  tool t "alice" Pre [];
  let root = Filename.dirname (Filename.dirname a) in
  let next = Sessions.create ~root ~url:"replacement" in
  Sessions.update next
    (Option.get (Sessions.graph t))
    []
    { Lfm_compile.Compile.no_work with findings = [ one; two ] };
  Sessions.by next one = "alice"
  && Sessions.by next two = "bob"
  && Sessions.authors [ Sessions.observe next b ] = "person"
  && Sessions.people next = []

let%test "live delta counts only owned fixes and gates once per verdict" =
  site @@ fun t a b build ->
  build [] [];
  let mine = error a "first" and other = error b "second" in
  build [ edit t "a" a; edit t "b" b ] [ other; mine ];
  let take () =
    let first = answer t "a" in
    let block = gate t "a" in
    [ first; block; gate t "a" ]
  in
  let initial = take () in
  build [ edit t "b" b ] [ mine ];
  let again = take () in
  build [ edit t "a" a ] [];
  let fixed = take () in
  let block =
    "index has 1 error: page.missing index/page.html first Fix it before finishing; lfm compile \
     shows all."
  in
  initial = [ "error page.missing index/page.html\nfirst\nfix: Add the page."; block; "" ]
  && again = [ ""; block; "" ]
  && fixed = [ "lfm site · 0 errors · 0 warnings (fixed 1, new 0) · 12 ms"; ""; "" ]

let%test "after .lfm loss a restarted dev replays this session’s errors and gates once" =
  site @@ fun t a b build ->
  let root = Filename.dirname (Filename.dirname a) in
  let findings = [ error a "mine"; error b "elsewhere" ] in
  build [] [];
  build [ edit t "alice" a; edit t "bob" b ] findings;
  let first = answer t "alice" in
  let blocked = gate t "alice" in
  Lfm_base.Fs.rm_rf (Filename.concat root ".lfm");
  let next = Sessions.create ~root ~url:"preview" in
  tool next "alice" Hook [];
  Sessions.update next
    (Option.get (Sessions.graph t))
    []
    { Lfm_compile.Compile.no_work with findings };
  let again = answer next "alice" in
  Lfm_base.Text.contains first "mine"
  && blocked <> ""
  && Lfm_base.Text.contains again "mine"
  && (not (Lfm_base.Text.contains again "elsewhere"))
  && answer next "alice" = ""
  && gate next "alice" = blocked
  && gate next "alice" = ""
  && Lfm_base.Text.contains (gate next "bob") "elsewhere"
