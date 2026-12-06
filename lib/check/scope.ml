type t = { dom : Dom.t; mutable stack : int array; mutable n : int }

let create dom = { dom; stack = Array.make 16 0; n = 0 }

let nearest s i =
  while s.n > 0 && Dom.last s.dom s.stack.(s.n - 1) < i do
    s.n <- s.n - 1
  done;
  if s.n = 0 then -1 else s.stack.(s.n - 1)

let push s i =
  ignore (nearest s i);
  if s.n = Array.length s.stack then begin
    let a = Array.make (2 * s.n) 0 in
    Array.blit s.stack 0 a 0 s.n;
    s.stack <- a
  end;
  s.stack.(s.n) <- i;
  s.n <- s.n + 1

let%test "the nearest open ancestor of a kind, as the walk goes down" =
  let el name kids =
    Lfm_html.Html.(
      Element { name; attrs = []; children = kids; self_closing = false; at = nowhere })
  in
  (* 0 a [1 b [2 a [3 c]]; 4 c]; 5 c *)
  let d = Dom.build [ el "a" [ el "b" [ el "a" [ el "c" [] ] ]; el "c" [] ]; el "c" [] ] in
  let s = create d in
  let seen = ref [] in
  for i = 0 to Dom.length d - 1 do
    seen := nearest s i :: !seen;
    if Dom.name d i = "a" then push s i
  done;
  List.rev !seen = [ -1; 0; 0; 2; 0; -1 ]
