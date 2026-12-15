(* Excel pairs the text of each note with a VML shape, both in worksheet order. *)
open Xlsx_xml

let comments cs =
  let x = Buffer.create 1024 in
  Buffer.add_string x decl;
  Buffer.add_string x
    (Printf.sprintf {|<comments xmlns="%s"><authors><author>lfm</author></authors><commentList>|}
       ns_main);
  List.iter
    (fun (c, r, note) ->
      Buffer.add_string x
        (Printf.sprintf {|<comment ref="%s" authorId="0"><text>%s</text></comment>|}
           (Ast.cell_name c r) (t_element note)))
    cs;
  Buffer.add_string x "</commentList></comments>";
  Buffer.contents x

let drawing n cs =
  let v = Buffer.create 1024 in
  Buffer.add_string v
    (Printf.sprintf
       {|<xml xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office" xmlns:x="urn:schemas-microsoft-com:office:excel"><o:shapelayout v:ext="edit"><o:idmap v:ext="edit" data="%d"/></o:shapelayout><v:shapetype id="_x0000_t202" coordsize="21600,21600" o:spt="202" path="m,l,21600r21600,l21600,xe"><v:stroke joinstyle="miter"/><v:path gradientshapeok="t" o:connecttype="rect"/></v:shapetype>|}
       n);
  List.iteri
    (fun k (c, r, _) ->
      Buffer.add_string v
        (Printf.sprintf
           {|<v:shape id="_x0000_s%d" type="#_x0000_t202" style="position:absolute;margin-left:80pt;margin-top:2pt;width:160pt;height:60pt;z-index:%d;visibility:hidden" fillcolor="#ffffe1" o:insetmode="auto"><v:fill color2="#ffffe1"/><v:shadow on="t" color="black" obscured="t"/><v:path o:connecttype="none"/><v:textbox style="mso-direction-alt:auto"><div style="text-align:left"></div></v:textbox><x:ClientData ObjectType="Note"><x:MoveWithCells/><x:SizeWithCells/><x:Anchor>%d, 15, %d, 2, %d, 15, %d, 16</x:Anchor><x:AutoFill>False</x:AutoFill><x:Row>%d</x:Row><x:Column>%d</x:Column></x:ClientData></v:shape>|}
           ((n * 1024) + k + 1)
           (k + 1) c (r - 1) (c + 2) (r + 3) (r - 1) (c - 1)))
    cs;
  Buffer.add_string v "</xml>";
  Buffer.contents v
