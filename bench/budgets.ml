(* Each budget runs its command many times and compares the median wall time with the limit. Medians,
   because a shared machine adds outliers that say nothing about lfm. *)

let median l =
  let a = Array.of_list l in
  Array.sort compare a;
  a.(Array.length a / 2)

(* Milliseconds of one run. A run that does not exit 0 is not a measurement: it ends the bench. *)
let time_run exe args =
  let devnull = Unix.openfile "/dev/null" [ Unix.O_WRONLY ] 0 in
  let t0 = Unix.gettimeofday () in
  let pid = Unix.create_process exe (Array.of_list (exe :: args)) Unix.stdin devnull devnull in
  let rec reap () =
    try snd (Unix.waitpid [] pid) with Unix.Unix_error (Unix.EINTR, _, _) -> reap ()
  in
  let status = reap () in
  let ms = (Unix.gettimeofday () -. t0) *. 1000. in
  Unix.close devnull;
  match status with
  | Unix.WEXITED 0 -> ms
  | _ ->
      Printf.printf "  FAIL  %s %s did not exit 0\n" exe (String.concat " " args);
      exit 1

let rm_rf p = ignore (Sys.command (Filename.quote_command "rm" [ "-rf"; p ]))

let temp name =
  Filename.concat (Filename.get_temp_dir_name ())
    (Printf.sprintf "lfm-bench-%s-%d" name (Unix.getpid ()))

(* One standalone page with CSS and JS (C1: one page, every check included, within 20 ms). *)
let page1 =
  let dir = temp "page" in
  let write f s =
    let p = Filename.concat dir f in
    if not (Sys.file_exists dir) then Sys.mkdir dir 0o755;
    Out_channel.with_open_bin p (fun oc -> output_string oc s)
  in
  write "lfm.json"
    {|{"title":"One page","description":"A page for the budget.","language":"en","url":"https://example.dev/"}|};
  write "page.css" "main{display:grid;gap:1rem;& h1{margin:0}}";
  write "page.js" "document.body.dataset.ready = '1';";
  write "page.html"
    {|<!doctype html><html lang="{{ page.language }}"><head><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"></head><body><main><h1>{{ page.title }}</h1><p>Text.</p></main></body></html>|};
  dir

(* A generated 150-page site: components, a slot, loops over site.pages, inherited config and links,
   like a real site (C1: a 150-page site, cold, within 1 s). Built once in a temporary folder. *)
let site150 =
  let dir = temp "site" in
  let write f s =
    let p = Filename.concat dir f in
    let rec mk d =
      if not (Sys.file_exists d) then (
        mk (Filename.dirname d);
        Sys.mkdir d 0o755)
    in
    mk (Filename.dirname p);
    Out_channel.with_open_bin p (fun oc -> output_string oc s)
  in
  write "lfm-root.json" {|{"url":"https://example.dev/","language":"en","description":"Posts."}|};
  write "_shared/card/card.html"
    {|<article class="card"><h2><a href="{{ href }}">{{ title }}</a></h2>{{ caller() }}</article>|};
  write "_shared/card/card.css" ".card{border:1px solid #ddd;padding:1rem;& h2{margin:0}}";
  write "_shared/card/card.js"
    "document.querySelectorAll('.card').forEach(c => c.dataset.ready = '1');";
  write "_shared/footer/footer.css" "footer{display:grid;gap:.5rem}";
  write "_shared/footer/footer.html"
    {|<footer>{% for n in site.pages %}<a href="{{ n.path }}">{{ n.title }}</a>{% endfor %}</footer>|};
  for i = 1 to 150 do
    let d = Printf.sprintf "blog/post-%d/" i in
    write (d ^ "lfm.json")
      (Printf.sprintf
         {|{"title":"Post %d","tags":["a","b"],"sections":[{"h":"one","p":"Text"},{"h":"two","p":"Text"},{"h":"three","p":"Text"}]}|}
         i);
    write (d ^ "page.css") (Printf.sprintf "h1{color:#%06x}" (i * 997));
    write (d ^ "page.js") (Printf.sprintf "console.log(%d, {{ page.title }});" i);
    write (d ^ "page.html")
      {|<!doctype html><html lang="{{ page.language }}"><head><title>{{ page.title }}</title><meta name="description" content="{{ page.description }}"></head><body>
<main><h1>{{ page.title | upper }}</h1><p>{{ page.tags | join(", ") }}</p>
{% for s in page.sections %}<section id="{{ s.h }}">{% call card(title=s.h, href=page.path ~ "#" ~ s.h) %}<p>{{ s.p }}</p>{% endcall %}</section>{% endfor %}
</main>{{ footer() }}</body></html>|}
  done;
  dir

(* Cold, as C1 measures: no persistent cache and no previous output before each run. *)
let cold dir out () =
  rm_rf (Filename.concat dir ".lfm");
  rm_rf (Filename.concat dir out)

let budgets =
  (* name, arguments, limit in ms, what to do before each run *)
  [
    ("process start (lfm --help)", [ "--help" ], 10., ignore);
    ("lfm version", [ "version" ], 10., ignore);
    ("compile one page, cold", [ "compile"; page1 ], 20., cold page1 "output");
    ("compile a 150-page site, cold", [ "compile"; site150 ], 1000., cold site150 "_output");
  ]

(* One measurement: warm-up runs, then the median of many, each after [before] (outside the time). *)
let measure ?(before = ignore) exe args =
  let run () =
    before ();
    time_run exe args
  in
  for _ = 1 to 5 do
    ignore (run ())
  done;
  let runs = if List.mem "compile" args then 21 else 101 in
  median (List.init runs (fun _ -> run ()))

(* A shared CI machine can be slow for seconds at a time, which a median does not hide. A budget over
   its limit is measured again, up to three times in all: noise passes on a later attempt, a real
   regression is over every time. *)
let attempts = 3

let () =
  let exe = Sys.argv.(1) in
  (* The machine's floor: spawning a process that does nothing. Printed, so a slow runner is visible
     in the log next to the numbers it inflates. *)
  let floor = measure "/usr/bin/true" [] in
  Printf.printf "  process spawn on this machine: median %.2f ms\n" floor;
  let failed = ref 0 in
  List.iter
    (fun (name, args, limit, before) ->
      let rec go k =
        let m = measure ~before exe args in
        if m <= limit || k = attempts then (m, k) else go (k + 1)
      in
      let m, k = go 1 in
      let ok = m <= limit in
      if not ok then incr failed;
      Printf.printf "  %s  %-31s median %6.2f ms  budget %4.0f ms%s\n"
        (if ok then "ok  " else "OVER")
        name m limit
        (if k > 1 then Printf.sprintf "  (attempt %d of %d)" k attempts else ""))
    budgets;
  (* LFM_BENCH_KEEP=1 keeps the site for profiling (bench/compile_loop.exe <dir> <n>). *)
  if Sys.getenv_opt "LFM_BENCH_KEEP" = Some "1" then Printf.printf "  site kept at %s\n" site150
  else List.iter rm_rf [ site150; page1 ];
  exit (if !failed > 0 then 1 else 0)
