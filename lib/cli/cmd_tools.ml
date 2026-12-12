(* lfm tools <tool> (rewrite/tools.md): the flags each tool takes, checked here, the work in
   Lfm_tools, and one way out for all of them: a text payload on stdout (or into -o), files written
   all or none, the report on stderr whenever stdout carries the payload. *)
open Lfm_base
open Output
module T = Lfm_tools

let usage_error ~json command message fix =
  print_report ~json ~strict:false
    (Report.make ("tools " ^ command)
       ~findings:[ Rule.report Cli_rules.usage message ~fix ]
       ~next:"fix the command line and run it again")

(* ── Writing ── *)

(* Every file, or none: each is written beside its place first and moved there once all are. *)
let write_all files =
  let tmp p = p ^ ".lfm-" ^ string_of_int (Unix.getpid ()) in
  let written = ref [] in
  let undo () = List.iter (fun p -> try Sys.remove p with Sys_error _ -> ()) !written in
  let fail path why =
    undo ();
    Error
      [
        Rule.report T.Tool_rules.output
          (Printf.sprintf "%s cannot be written: %s." path why)
          ~fix:"Check that its folder can be created and written to.";
      ]
  in
  let rec go = function
    | [] -> (
        match List.iter (fun (p, _) -> Sys.rename (tmp p) p) files with
        | () -> Ok (List.map fst files)
        | exception Sys_error e -> fail "the results" e)
    | (path, bytes) :: rest -> (
        match
          Fs.mkdir_p (Filename.dirname path);
          Out_channel.with_open_bin (tmp path) (fun oc -> Out_channel.output_string oc bytes)
        with
        | () ->
            written := tmp path :: !written;
            go rest
        | exception (Sys_error e | Unix.Unix_error (_, _, e)) -> fail path e)
  in
  go files

let binary s = String.exists (fun c -> c = '\000') s || not (String.is_valid_utf_8 s)

(* The report, and the payload where it belongs. *)
let finish ~json ?out (t : T.Tool.t) =
  let out = match out with Some "" -> None | o -> o in
  let to_stdout, files, extra =
    match t.payload with
    | Nothing -> (None, [], [])
    | Text s -> (
        match out with
        | None | Some "-" -> (Some s, [], [])
        | Some f when Sys.file_exists f && Sys.is_directory f ->
            ( None,
              [],
              [
                Rule.report T.Tool_rules.output
                  (f ^ " is a folder, and this tool writes one file.")
                  ~fix:("Name the file to write, such as " ^ Filename.concat f "out" ^ ".");
              ] )
        | Some f -> (None, [ (f, s) ], []))
    | Files fs -> (
        match List.partition (fun (p, _) -> p = "-") fs with
        | [ (_, b) ], rest when binary b && Unix.isatty Unix.stdout && not json ->
            ( None,
              rest,
              [
                Rule.report T.Tool_rules.output "-o - would print an image to the terminal."
                  ~fix:"Pipe it on (-o - | imgcat), or name a file with -o.";
              ] )
        | [ (_, b) ], rest -> (Some b, rest, [])
        | _, rest -> (None, rest, []))
  in
  (* Nothing is written when -o itself was wrong. *)
  let written, write_errors =
    match (extra, files) with
    | _ :: _, _ | [], [] -> ([], [])
    | [], _ -> ( match write_all files with Ok w -> (w, []) | Error ds -> ([], ds))
  in
  let r = t.report in
  let r =
    {
      r with
      findings = r.findings @ extra @ write_errors;
      data =
        (r.data
        @ (if written = [] then []
           else [ ("written", `List (List.map (fun p -> `String p) written)) ])
        @
        match (to_stdout, json) with
        | Some s, true when not (binary s) -> [ ("output", `String s) ]
        | _ -> []);
    }
  in
  let body =
    let wrote =
      match written with
      | ([ _ ] | [ _; _ ]) as w -> List.map (fun p -> "wrote " ^ Render.relative p) w
      | [] -> []
      | first :: _ ->
          let dir = Filename.dirname first in
          if List.for_all (fun p -> Filename.dirname p = dir) written then
            [ Printf.sprintf "wrote %d files to %s/" (List.length written) (Render.relative dir) ]
          else
            [
              Printf.sprintf "wrote %d files, the first %s" (List.length written)
                (Render.relative first);
            ]
    in
    let lines = t.body @ wrote in
    if lines = [] then None else Some (Output.lines lines)
  and stream =
    match to_stdout with
    | Some _ -> `Stderr
    | None -> if t.pipes && (out = None || out = Some "-") then `Stderr else `Stdout
  in
  quietly (fun () ->
      (match to_stdout with
      | Some s when (not json) || binary s ->
          set_binary_mode_out stdout true;
          print_string s;
          flush stdout
      | _ -> ());
      emit ?body ~stream
        ~json:(json && not (match to_stdout with Some s -> binary s | None -> false))
        r);
  exit_code ~strict:false r

(* ── Each tool ── *)

let input p = match p.Args.positionals with i :: _ -> i | [] -> "."

(* What lfm tools inspect is asked: the page, the selector, the widths and the properties; or the
   command line's mistake, as a message and its fix. *)
let inspect_request (p : Args.parsed) =
  let value = Args.value p in
  let page, select =
    match p.positionals with [ i ] -> (i, None) | i :: s :: _ -> (i, Some s) | [] -> (".", None)
  in
  let props =
    match value Spec.props with
    | None -> []
    | Some l -> List.filter (( <> ) "") (List.map String.trim (String.split_on_char ',' l))
  in
  let exists f = f = "-" || T.Input.is_url f || Sys.file_exists f in
  (* Each property checked before the page is read: a misspelt one is the command's mistake. *)
  let unknown () =
    List.find_map
      (fun p -> match Lfm_native.Style.longhands [ p ] with Error e -> Some (p, e) | Ok _ -> None)
      props
  in
  let after = Option.map int_of_string_opt (value Spec.after) in
  match (Option.map T.Inspect.parse_widths (value Spec.widths), select) with
  | Some (Error e), _ -> Error ("--width: " ^ e, "Write --width phone or --width phone,desktop.")
  | _
    when match after with Some (Some n) -> n < 0 || n > 60_000 | Some None -> true | None -> false
    ->
      Error
        ( "--after takes milliseconds after load, from 0 to 60000.",
          "Write --after 1000 for the page a second after it loaded." )
  | _, Some s when (not (exists page)) && exists s ->
      Error
        ( "The page comes first, then the selector.",
          Printf.sprintf "Write lfm tools inspect %s %s." (Text.shell s) (Text.shell page) )
  | _, Some "" ->
      Error
        ( "The selector is empty.",
          "Give a CSS selector such as h1 or .cta, or none for the first screen." )
  | _ when value Spec.props <> None && props = [] ->
      Error
        ( "--props names no property.",
          "Write --props margin,line-height, or leave it out for lfm's key values." )
  | _ when value Spec.props <> None && select = None ->
      Error
        ( "--props needs a selector: it shows those elements' values.",
          "Add the selector after the page: lfm tools inspect page.html h1 --props margin." )
  | w, _ -> (
      match unknown () with
      | Some (p, e) ->
          Error
            ( "--props: " ^ e ^ ".",
              match
                Fuzzy.closest p
                  (Lfm_check.Styles.names
                  @ [ "margin"; "padding"; "border"; "inset"; "gap"; "font"; "background" ])
              with
              | Some n -> Printf.sprintf "Did you mean %s?" n
              | None ->
                  "Name properties as CSS writes them, such as color, margin-top or line-height." )
      | None ->
          Ok
            ( page,
              select,
              (match w with Some (Ok l) -> Some l | _ -> None),
              props,
              Option.join after ))

let run ~json (tool : Spec.tool) (p : Args.parsed) =
  let value = Args.value p in
  let out = value Spec.out and origin = value Spec.origin and base = value Spec.base in
  if base <> None && input p <> "-" then
    usage_error ~json
      Spec.(
        match tool with
        | Score -> "score"
        | Critical -> "critical"
        | Shot -> "shot"
        | Inspect -> "inspect"
        | _ -> "tools")
      "--base only applies to - (stdin)." "Remove --base: a file or a URL resolves its own links."
  else
    match tool with
    | Score -> (
        if out <> None && not (Args.has p Spec.lhr) then
          usage_error ~json "score" "-o writes Lighthouse reports, and --lhr is not given."
            "Add --lhr to write Lighthouse's report JSON, or drop -o: the scores print as they are."
        else if json && Args.has p Spec.lhr then
          usage_error ~json "score" "--lhr and --json are two different reports."
            "Give one: --lhr for Lighthouse's report JSON, --json for lfm's."
        else
          match Option.map T.Score.parse_min (value Spec.min_scores) with
          | Some (Error e) ->
              usage_error ~json "score" ("--min: " ^ e)
                "Write --min 90, or --min performance=95,seo=100."
          | m ->
              let min = match m with Some (Ok l) -> l | _ -> [] in
              Lfm_par.run @@ fun par ->
              finish ~json ?out
                (T.Score.run ~par ~version:Version.current ?origin ?base ~min
                   ~lhr_out:(Args.has p Spec.lhr) ?out (input p)))
    | Critical ->
        Lfm_par.run @@ fun par ->
        finish ~json ?out
          (T.Critical.run ~par ?origin ?base ~css:(Args.values p Spec.css)
             ~inline_out:(Args.has p Spec.inline) ?out (input p))
    | Slop -> (
        let max = Option.map int_of_string_opt (value Spec.max_score) in
        match max with
        | Some (Some n) when n >= 1 && n <= 100 ->
            finish ~json (T.Slop.run ?lang:(value Spec.lang) ~max:n p.positionals)
        | Some _ ->
            usage_error ~json "slop" "--max takes a score from 1 to 100."
              "Write --max 40 to flag from 40 instead of 50."
        | None -> finish ~json (T.Slop.run ?lang:(value Spec.lang) p.positionals))
    | Read -> (
        match Option.map Lfm_lang.Reader.kind_of_string (value Spec.kind) with
        | Some None ->
            usage_error ~json "read" "--kind is fiction or prose."
              "Write --kind fiction for stories and chapters, --kind prose for copy and nonfiction."
        | k ->
            let kind = match k with Some (Some k) -> k | _ -> Lfm_lang.Reader.Prose in
            Lfm_par.run @@ fun par ->
            finish ~json (T.Read.run ~par ?lang:(value Spec.lang) ~kind p.positionals))
    | Shot when out = None ->
        usage_error ~json "shot" "Screenshots are images, and -o does not say where they go."
          "Add -o shots/ for a folder, -o page.png for one image, or -o - to pipe one on."
    | Shot -> (
        match
          ( Option.map T.Shot.parse_widths (value Spec.widths),
            Option.map float_of_string_opt (value Spec.scale) )
        with
        | Some (Error e), _ ->
            usage_error ~json "shot" ("--width: " ^ e)
              "Write --width phone,desktop or --width 1280."
        | _, Some (Some s) when s <> 1. && s <> 2. ->
            usage_error ~json "shot" "--scale is 1 or 2."
              "Write --scale 2 for sharp images, --scale 1 for small ones."
        | _, Some None ->
            usage_error ~json "shot" "--scale is 1 or 2."
              "Write --scale 2 for sharp images, --scale 1 for small ones."
        | w, _
          when out = Some "-"
               && (not (T.Shot.is_pdf (input p)))
               && (Args.has p Spec.scroll || match w with Some (Ok [ _ ]) -> false | _ -> true) ->
            usage_error ~json "shot" "-o - takes one image, and this makes several."
              "Give one --width without --scroll (--width phone -o -), or name a folder with -o."
        | w, s ->
            Lfm_par.run @@ fun par ->
            finish ~json ?out
              (T.Shot.run ~par ?origin ?base
                 ?widths:(match w with Some (Ok l) -> Some l | _ -> None)
                 ~scroll:(Args.has p Spec.scroll) ~dark:(Args.has p Spec.dark)
                 ~reduced:(Args.has p Spec.reduced)
                 ~scripts:(not (Args.has p Spec.no_scripts))
                 ?scale:(Option.join s) ?out (input p)))
    | Images -> (
        let width = Option.map int_of_string_opt (value Spec.shown_at) in
        match (out, width, value Spec.sizes) with
        | None, _, _ ->
            usage_error ~json "images" "-o does not say where the variants go."
              "Add -o with the folder the page links images from, such as -o public/img/."
        | _, Some (Some w), _ when w < 1 || w > 4000 ->
            usage_error ~json "images" "--width is the CSS px the image shows at, from 1 to 4000."
              "Write --width 600 for an image shown 600 px wide."
        | _, Some None, _ ->
            usage_error ~json "images" "--width is the CSS px the image shows at, from 1 to 4000."
              "Write --width 600 for an image shown 600 px wide."
        | _, Some _, Some _ ->
            usage_error ~json "images" "--width and --sizes describe the same thing twice."
              "Give --width for a fixed size, or --sizes for a fluid one."
        | Some o, w, sizes ->
            finish ~json (T.Images.run ?width:(Option.join w) ?sizes ~out:o p.positionals))
    | Icons -> (
        match out with
        | None ->
            usage_error ~json "icons" "-o does not say where the icons go."
              "Add -o with the site's root folder, such as -o public/."
        | Some o -> finish ~json (T.Icons.run ?name:(value Spec.name) ~out:o (input p)))
    | Inspect -> (
        match inspect_request p with
        | Error (message, fix) -> usage_error ~json "inspect" message fix
        | Ok (page, select, widths, props, after) ->
            Lfm_par.run @@ fun par ->
            finish ~json (T.Inspect.run ~par ?origin ?base ?widths ~props ?after ?select page))

(* ── Tests: the command lines inspect refuses, and why ── *)

let%fixture refused args =
  match Args.parse ("tools" :: "inspect" :: args) with
  | Args.Run p -> ( match inspect_request p with Error (m, f) -> m ^ " | " ^ f | Ok _ -> "ran")
  | _ -> "parse"

let%test "inspect: the selector before the page, --props alone or misspelt, pixels for a width" =
  Lfm_testkit.with_temp_dir "lfm-cli-inspect" (fun dir ->
      let page = Filename.concat dir "page.html" in
      Out_channel.with_open_bin page (fun oc -> output_string oc "<h1>x</h1>");
      refused [ "h1"; page ]
      = Printf.sprintf "The page comes first, then the selector. | Write lfm tools inspect %s h1."
          page
      && refused [ page; "--props"; "margin" ]
         = "--props needs a selector: it shows those elements' values. | Add the selector after \
            the page: lfm tools inspect page.html h1 --props margin."
      && refused [ page; "h1"; "--props"; "margin,colour" ]
         = "--props: unknown CSS property colour. | Did you mean color?"
      && Text.contains (refused [ page; "h1"; "--width"; "1280" ]) "pixels are for lfm tools shot"
      && refused [ page; "h1"; "--props"; " , " ] |> String.starts_with ~prefix:"--props names no"
      && refused [ page; "h1"; "--after"; "soon" ] |> String.starts_with ~prefix:"--after takes"
      && refused [ page; "h1"; "--props"; "inset"; "--width"; "phone"; "--after"; "500" ] = "ran")
