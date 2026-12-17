(* The script family (6.5, tier 3): what a visitor's first load runs into, from the page loaded with
   its own scripts (QuickJS against a DOM bound to Blitz, on a virtual clock): uncaught errors,
   console errors, missing local files, and APIs the engine does not implement yet. *)
open Lfm_base
module S = Lfm_native.Style

let how_run =
  "lfm runs the page's own scripts at phone size (390×844) through DOMContentLoaded, load and two \
   seconds of virtual time, against a DOM its engine lays out; scripts from other sites are not \
   run and no request leaves the build."

let error =
  Rule.define "script.error" ~severity:Severity.Error
    "The page's scripts run without an uncaught error on first load."
    ~help:
      ("Errors when a script throws on first load, or rejects a promise nothing handles, as a \
        visitor's console would show it, with the script's path, line and column. " ^ how_run
     ^ " A script that throws stops everything after it: menus, forms and checkout. Fix the error \
        at the named line.")

let console =
  Rule.define "script.console" ~severity:Severity.Warning
    "The page's scripts log no console error on first load."
    ~help:
      ("Warns when a script calls console.error on first load. " ^ how_run
     ^ " A logged error is a script reporting that something it needs failed. Fix what it names, \
        or log it at a lower level when nothing failed.")

let request =
  Rule.define "script.request" ~severity:Severity.Error
    "Every local file the page's scripts ask for exists."
    ~help:
      ("Errors when, on first load, a script fetches a file of the site that the build does not \
        serve, or loads one through a script, image or stylesheet it adds (HTTP 404): a generated \
        file that is missing or a mistyped path. " ^ how_run ^ " Ship the file or correct the path."
      )

let unverified =
  Rule.define "script.unverified" ~severity:Severity.Warning
    "Every API the page's scripts use is one lfm's checks run."
    ~help:
      ("Warns when a script uses part of the web platform lfm's script engine does not implement \
        yet, named in the finding (an Intl service, web workers, custom elements, canvas drawing), \
        or a name only a script from another site would define. What follows from it is not \
        checked: the page with scripts may differ from what the checks saw. " ^ how_run
     ^ " Use the simpler way where one exists; otherwise report the API to lfm, which implements \
        what pages use.")

let rules = [ error; console; request; unverified ]

(* Go lfm's release run reported all three under one ID. *)
let () = Rule.split "release.runtime" [ error; console; request ]

(* At most this many findings of one rule on a page; the rest are counted in the last. *)
let shown = 8

let check =
  Check.page "script.first-load" ~media:(Check.Screen "a printable has no scripts") rules (fun c ->
      match Styles.script c with
      | None -> ()
      | Some s ->
          let trimmed m =
            if String.ends_with ~suffix:"." m then String.sub m 0 (String.length m - 1) else m
          in
          let of_kind k = List.filter (fun (p : S.problem) -> p.kind = k) s.problems in
          List.iter
            (fun (kind, rule, say, fix) ->
              let all = of_kind kind in
              List.iteri
                (fun k (p : S.problem) ->
                  if k < shown then
                    let times = if p.count > 1 then Printf.sprintf " (×%d)" p.count else "" in
                    let more =
                      if k = shown - 1 && List.length all > shown then
                        Printf.sprintf " %d more like it." (List.length all - shown)
                      else ""
                    in
                    Ctx.report c rule
                      ?el:(if p.el >= 0 then Some p.el else None)
                      (say (trimmed p.message ^ times) ^ more)
                      ~fix)
                all)
            [
              ( S.Uncaught,
                error,
                (fun m -> "On first load a script fails: " ^ m ^ "."),
                "Fix the error at the named line; check that every element and value it reads \
                 exists when it runs." );
              ( S.Console,
                console,
                (fun m -> "On first load a script logs an error: " ^ m ^ "."),
                "Fix what the logged error names, or log at a lower level when nothing failed." );
              ( S.Not_found,
                request,
                (fun m ->
                  "On first load the page asks for a file the site does not serve: " ^ m ^ "."),
                "Ship the file in the build, or correct the path the script uses." );
              ( S.Unverified,
                unverified,
                (fun m ->
                  "A script uses " ^ m
                  ^ ", which lfm's checks do not run yet; what follows from it is unchecked."),
                "Use a simpler way where one exists; otherwise report the API to lfm." );
            ])

let checks = [ check ]

(* ── Tests: through the real parser, style engine and script engine ── *)

let%fixture found s = Probe.found ~styled:true checks s

let%test "first load: errors with their line, console errors, missing files, unverified APIs" =
  let f =
    found
      {|<!doctype html><html lang=en><body><h1>T</h1><script>
document.querySelector('.nope').addEventListener('click', () => {});
</script><script>
console.error('price feed', 404);
fetch('/prices.json');
new Intl.RelativeTimeFormat('de').format(-1, 'day');
</script>|}
  in
  List.mem
    ( "script.error",
      "On first load a script fails: inline script:2:10: Uncaught TypeError: cannot read property \
       'addEventListener' of null." )
    f
  && List.mem
       ( "script.console",
         "On first load a script logs an error: inline script:2:9: console.error: price feed 404."
       )
       f
  && List.mem
       ( "script.request",
         "On first load the page asks for a file the site does not serve: HTTP 404 /prices.json." )
       f
  && List.exists
       (fun (r, m) -> r = "script.unverified" && Text.contains m "Intl.RelativeTimeFormat")
       f

let%test "a page whose scripts run cleanly, and a page without scripts, are quiet" =
  found
    {|<!doctype html><html lang=en><body><h1>T</h1><ul id=l></ul><script>
for (const n of [1, 2]) document.getElementById('l').append(Object.assign(document.createElement('li'), { textContent: n }));
setTimeout(() => document.body.classList.add('ready'), 300);
</script>|}
  = []
  && found "<!doctype html><html lang=en><body><h1>T</h1>" = []

let%test "a name another site's script defines is unverified, named with that site" =
  List.mem
    ( "script.unverified",
      "A script uses \"$\" from another site's script (cdn.example.com), which lfm's checks do not \
       run yet; what follows from it is unchecked." )
    (found
       {|<!doctype html><html lang=en><body><h1>T</h1><script src="https://cdn.example.com/jquery.js"></script><script>
$(function () {});
</script>|})

let%test
    "a classic script is sloppy, as in browsers: this in a plain call is the window; \"use \
     strict\" and modules are strict" =
  found
    {|<!doctype html><html lang=en><body><h1>T</h1><script>
window.Shiv = function (a, b) { return (function (c) { return c.document.title; })(this); }(this, document);
(function () { this.location.href; })();
</script>|}
  = []
  && List.exists
       (fun (r, m) -> r = "script.error" && Text.contains m "of undefined")
       (found
          {|<!doctype html><html lang=en><body><h1>T</h1><script>
"use strict";
(function () { this.location.href; })();
</script>|})
