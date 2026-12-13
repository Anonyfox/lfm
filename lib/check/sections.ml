type section = { el : int; heading : string }
type t = { list : section array; of_el : int array }

let skipped d i =
  (not (Dom.foreign d i)) && Lfm_base.Text.one_of (Dom.name d i) [ "nav"; "footer"; "template" ]

let heading d i = (not (Dom.foreign d i)) && (Dom.name d i = "h1" || Dom.name d i = "h2")

let compute c =
  let d = Ctx.dom c in
  let n = Dom.length d in
  let of_el = Array.make n (-1) in
  (* The first main; else the body; else the whole page. *)
  let root =
    let rec find i body =
      if i >= n then body
      else if (not (Dom.foreign d i)) && Dom.name d i = "main" then i
      else
        find (i + 1)
          (if body < 0 && Dom.name d i = "body" && not (Dom.foreign d i) then i else body)
    in
    find 0 (-1)
  in
  let first, last = if root < 0 then (0, n - 1) else (root, Dom.last d root) in
  let out = ref [] and count = ref 0 in
  (* Outermost sections, each holding its subtree. *)
  let i = ref first in
  while !i <= last do
    let k = !i in
    if skipped d k then i := Dom.last d k + 1
    else if (not (Dom.foreign d k)) && Dom.name d k = "section" then begin
      let s = !count in
      incr count;
      let h = ref "" in
      let j = ref k in
      while !j <= Dom.last d k do
        if skipped d !j then j := Dom.last d !j + 1
        else begin
          of_el.(!j) <- s;
          if !h = "" && heading d !j then h := Dom.text d !j;
          incr j
        end
      done;
      out := { el = k; heading = !h } :: !out;
      i := Dom.last d k + 1
    end
    else incr i
  done;
  if !count > 0 then { list = Array.of_list (List.rev !out); of_el }
  else begin
    (* No sections: the content grouped at each h1 and h2, the first group starting at the root. *)
    let groups = ref [] in
    let cur = ref (-1) in
    let i = ref first in
    while !i <= last do
      let k = !i in
      if skipped d k then i := Dom.last d k + 1
      else begin
        if heading d k then
          begin match !groups with
          | [ { heading = ""; _ } ] -> groups := [ { el = k; heading = Dom.text d k } ]
          | _ ->
              groups := { el = k; heading = Dom.text d k } :: !groups;
              incr cur
          end;
        if !groups = [] then begin
          groups := [ { el = (if root < 0 then k else root); heading = "" } ];
          cur := 0
        end;
        of_el.(k) <- !cur;
        incr i
      end
    done;
    { list = Array.of_list (List.rev !groups); of_el }
  end

let fact = Ctx.Fact.v "sections" compute

let%test "outermost sections in main, nav and footer aside; else groups at h1 and h2" =
  let run s =
    match Lfm_native.Html5.parse [ ((), { Lfm_native.Html5.bytes = s; charset = None }) ] with
    | Ok [ ((), Ok doc) ] ->
        let c = Ctx.make (Page.v ~file:"p" ~bytes:s doc.nodes) in
        let t = compute c in
        let d = Ctx.dom c in
        ( Array.to_list (Array.map (fun s -> (Dom.name d s.el, s.heading)) t.list),
          fun name ->
            let rec find i = if Dom.name d i = name then t.of_el.(i) else find (i + 1) in
            find 0 )
    | _ -> failwith "parse"
  in
  let l1, in1 =
    run
      "<nav><section>n</section></nav><main><section><h2>A</h2><section><p>inner</p></section></section><footer><i>f</i></footer><section><h1>B</h1></section></main>"
  in
  let l2, in2 = run "<main><p>intro</p><h1>One</h1><p>x</p><h2>Two</h2><em>y</em></main>" in
  l1 = [ ("section", "A"); ("section", "B") ]
  && in1 "p" = 0
  && in1 "i" = -1
  && l2 = [ ("h1", "One"); ("h2", "Two") ]
  && in2 "p" = 0
  && in2 "em" = 1
