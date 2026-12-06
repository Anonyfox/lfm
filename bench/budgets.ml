(* Each budget runs its command many times and compares the median wall time with the limit. Medians,
   because a shared machine adds outliers that say nothing about lfm. *)

let median l =
  let a = Array.of_list l in
  Array.sort compare a;
  a.(Array.length a / 2)

let time_run exe args =
  let devnull = Unix.openfile "/dev/null" [ Unix.O_WRONLY ] 0 in
  let t0 = Unix.gettimeofday () in
  let pid = Unix.create_process exe (Array.of_list (exe :: args)) Unix.stdin devnull devnull in
  ignore (Unix.waitpid [] pid);
  Unix.close devnull;
  (Unix.gettimeofday () -. t0) *. 1000.

(* A generated 150-page site: components, a slot, loops over site.pages, inherited config and links,
   like a real site (C1: a 150-page site, cold, within 1 s). Built once in a temporary folder. *)
let site150 =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ()) (Printf.sprintf "lfm-bench-%d" (Unix.getpid ()))
  in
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

let budgets =
  (* name, arguments, limit in ms *)
  [
    ("process start (lfm --help)", [ "--help" ], 10.);
    ("lfm version", [ "version" ], 10.);
    ("compile a 150-page site", [ "compile"; site150 ], 1000.);
  ]

(* One measurement: warm-up runs, then the median of many. *)
let measure exe args =
  for _ = 1 to 10 do
    ignore (time_run exe args)
  done;
  let runs = if List.mem "compile" args then 21 else 101 in
  median (List.init runs (fun _ -> time_run exe args))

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
    (fun (name, args, limit) ->
      let rec go k =
        let m = measure exe args in
        if m <= limit || k = attempts then (m, k) else go (k + 1)
      in
      let m, k = go 1 in
      let ok = m <= limit in
      if not ok then incr failed;
      Printf.printf "  %s  %-28s median %5.2f ms  budget %4.0f ms%s\n"
        (if ok then "ok  " else "OVER")
        name m limit
        (if k > 1 then Printf.sprintf "  (attempt %d of %d)" k attempts else ""))
    budgets;
  (* LFM_BENCH_KEEP=1 keeps the site for profiling (bench/compile_loop.exe <dir> <n>). *)
  if Sys.getenv_opt "LFM_BENCH_KEEP" = Some "1" then Printf.printf "  site kept at %s\n" site150
  else ignore (Sys.command (Filename.quote_command "rm" [ "-rf"; site150 ]));
  exit (if !failed > 0 then 1 else 0)
