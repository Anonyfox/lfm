(* A page whose HTML is an empty shell that a script fills: one finding for the cause, with what
   it leaves missing folded in. *)
open Lfm_base

let client_shell =
  Rule.define "html.client-shell" ~severity:Severity.Warning
    "The initial HTML is readable, not an empty shell that a script fills."
    ~help:
      "Warns when a module script and an empty mount element (a <div> or <main> with an id, \
       directly in <body>) come with at most three words and forty characters of body text and no \
       readable <h1>. Search engines, share previews and readers without JavaScript then see \
       nothing. The missing title, description, heading, main content and share fields this causes \
       are folded into this finding; errors stay their own. Prerender the content and the head's \
       metadata."

let rules = [ client_shell ]

(* Text a reader sees without scripts (Readable, as seo.absent reads it), counted as words and
   characters. *)
let count nodes =
  let words = ref 0 and size = ref 0 in
  Readable.initial
    (fun t ->
      let t = Lfm_html.Html.unescape t in
      words := !words + List.length (Text.words t);
      size := !size + String.length (String.trim t))
    nodes;
  (!words, !size)

let check =
  Check.page
    ~explains:(fun d -> Seo_rules.absent d || Layout_rules.blank_first_screen d)
    "html.client-shell"
    ~media:(Check.Screen "lfm writes a printable's document, its charset and its head")
    [ client_shell ]
    (fun c ->
      let d = Ctx.dom c in
      let module_ = ref false and mount = ref false and body = ref (-1) and heading = ref false in
      for i = 0 to Dom.length d - 1 do
        if not (Dom.in_template d i || Dom.foreign d i) then
          match Dom.name d i with
          | "script" ->
              if Text.equal_ci (Option.value ~default:"" (Dom.attr d i "type")) "module" then
                module_ := true
          | ("div" | "main") as _n ->
              let p = Dom.parent d i in
              if
                Option.value ~default:"" (Dom.attr d i "id") <> ""
                && p >= 0
                && Dom.name d p = "body"
                && Dom.first_child d i < 0
                && String.for_all
                     (fun ch -> ch = ' ' || ch = '\n' || ch = '\t' || ch = '\r')
                     (Dom.text d i)
              then mount := true
          | "body" -> if !body < 0 then body := i
          | "h1" ->
              if (not (A11y.unexposed d i || Dom.closed d i)) && String.trim (Dom.text d i) <> ""
              then heading := true
          | _ -> ()
      done;
      if !module_ && !mount && not !heading then
        let words, size = if !body >= 0 then count (Dom.children d !body) else (0, 0) in
        if words <= 3 && size <= 40 then
          Ctx.report c client_shell
            "The initial HTML is an empty shell: a script renders the page's content."
            ~fix:
              "Prerender the content and the head's metadata, so search, sharing and readers \
               without JavaScript get the page.")

let checks = [ check ]

let%test "a client-rendered shell is one finding, with what it leaves missing folded in" =
  let shell =
    {|<!doctype html><meta charset=utf-8><body><div id="app"></div><script type="module" src="/a.js"></script>|}
  in
  let all = Probe.found ~styled:true (checks @ Seo_rules.checks @ Layout_rules.checks) shell in
  let msgs = List.map snd all and ids = List.map fst all in
  List.mem "html.client-shell" ids
  && (not (List.mem "seo.headings" ids))
  && (not (List.mem "seo.content" ids))
  && (not (List.mem "layout.first-screen" ids))
  && List.mem "seo.metadata" ids (* no canonical is an error: never folded away *)
  && List.exists (fun m -> Text.contains m "empty shell") msgs

let%test "a shell with a heading or real text is a page" =
  let quiet s = not (List.mem "html.client-shell" (List.map fst (Probe.found checks s))) in
  quiet {|<body><div id="app"></div><h1>Pricing</h1><script type="module"></script>|}
  && quiet
       {|<body><div id="app"></div><p>Four words of text here.</p><script type="module"></script>|}
  && quiet {|<body><div id="app"></div><script src="/classic.js"></script>|}
  && quiet {|<body><div id="app"><p>prerendered</p></div><script type="module"></script>|}
