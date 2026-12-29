(* Tests for sml-text-layout: exact integer measurement and greedy word-wrap
   vectors against the vendored font5x7 BDF (monospace: cell advance 6, height
   7), plus Unicode-aware grapheme width (CJK = 2 cells, combining = 0). *)

structure Tests =
struct
  open Harness
  structure TL = TextLayout

  fun readFile path =
    let val ins = TextIO.openIn path val s = TextIO.inputAll ins
    in TextIO.closeIn ins; s end

  val font = Font.parseBdf (readFile "data/font5x7.bdf")

  (* render a layout's glyphs to a compact "ch@x,y(w)" list for golden asserts *)
  fun glyphStr ({ ch, x, y, w } : TL.glyphpos) =
    ch ^ "@" ^ Int.toString x ^ "," ^ Int.toString y ^ "(" ^ Int.toString w ^ ")"
  fun lineStr ({ y, width, glyphs } : TL.line) =
    "y=" ^ Int.toString y ^ " w=" ^ Int.toString width ^ " [" ^
    String.concatWith " " (map glyphStr glyphs) ^ "]"
  fun layoutStr ({ width, height, lines } : TL.layout) =
    "W=" ^ Int.toString width ^ " H=" ^ Int.toString height ^ "\n" ^
    String.concatWith "\n" (map lineStr lines)

  fun wrap mw s = TL.wrap { font = font, maxWidth = mw, lineHeight = NONE } s

  (* UTF-8 fixtures *)
  val cjk  = "\228\184\173"      (* U+4E2D 中 (wide, 2 cells) *)
  val comb = "a\204\129"         (* a + U+0301 combining acute (1 cluster) *)

  fun runAll () =
    let
      (* ---- cell / grapheme width ---- *)
      val () = section "width"
      val () = checkInt "cellWidth = 6" (6, TL.cellWidth font)
      val () = checkInt "grapheme A width" (6, TL.graphemeWidth font "A")
      val () = checkInt "grapheme CJK width" (12, TL.graphemeWidth font cjk)
      val () = checkInt "grapheme combining width" (6, TL.graphemeWidth font comb)
      fun cellsOf cps = TL.graphemeWidth font (Unicode.encodeUtf8 cps) div 6
      val () = checkInt "ZWJ family is 2 cells"
                 (2, cellsOf [0x1F468, 0x200D, 0x1F469, 0x200D, 0x1F467])
      val () = checkInt "skin-tone emoji is 2 cells" (2, cellsOf [0x1F44D, 0x1F3FB])
      val () = checkInt "conjoining Hangul syllable is 2 cells"
                 (2, cellsOf [0x1100, 0x1161, 0x11A8])
      val () = checkInt "heart is 1 cell" (1, cellsOf [0x2764])
      val () = checkInt "heart + U+FE0F is 2 cells" (2, cellsOf [0x2764, 0xFE0F])
      val () = checkInt "keycap is 2 cells" (2, cellsOf [0x31, 0xFE0F, 0x20E3])
      val () = checkInt "letter + U+FE0F stays 1 cell" (1, cellsOf [0x61, 0xFE0F])
      val () = checkInt "U+FE0F alone is 0 cells" (0, cellsOf [0xFE0F])
      val () = checkInt "flag is 2 cells" (2, cellsOf [0x1F1E6, 0x1F1E7])
      val () = checkInt "single regional indicator is 1 cell" (1, cellsOf [0x1F1E6])
      val () = checkInt "two clusters are summed" (2, cellsOf [0x41, 0x42])
      val () = checkInt "ESC is 0 cells" (0, cellsOf [0x1B])
      val () = checkInt "U+0085 is 0 cells" (0, cellsOf [0x85])
      val () = checkInt "U+00A0 is 1 cell" (1, cellsOf [0xA0])
      val () = checkInt "tab is still 1 cell" (1, cellsOf [0x09])

      (* ---- measure ---- *)
      val () = section "measure"
      val () = checkEq "empty measures (0,0)" ((0, 0), TL.measure font "")
      val () = checkEq "HELLO measures (30,7)" ((30, 7), TL.measure font "HELLO")
      val () = checkEq "AB CD measures (30,7)" ((30, 7), TL.measure font "AB CD")
      val () = checkEq "two lines measures (18,14)" ((18, 14), TL.measure font "AB\nCDE")
      val () = checkEq "cjk measures (12,7)" ((12, 7), TL.measure font cjk)
      val () = checkEq "CRLF is one line break" ((12, 14), TL.measure font "AB\r\nCD")
      val () = checkEq "final CRLF" ((12, 14), TL.measure font "AB\r\n")
      val () = checkEq "lone CR takes no cell and no line" ((24, 7), TL.measure font "AB\rCD")

      (* ---- invalid UTF-8: one U+FFFD per bad byte ---- *)
      val () = section "invalid UTF-8"
      fun measured s = TL.measure font s handle Unicode.Malformed _ => (~1, ~1)
      val () = checkEq "stray continuation byte" ((6, 7), measured "\128")
      val () = checkInt "graphemeWidth agrees" (6, TL.graphemeWidth font "\128")
      val () = checkEq "bad bytes between letters" ((24, 7), measured "A\128\129B")
      val () = checkEq "truncated sequence at the end" ((12, 7), measured "\228\184")
      val () = checkEq "truncated sequence before a letter" ((18, 7), measured "A\228B")
      val () = checkEq "invalid lead byte after valid CJK" ((18, 7), measured (cjk ^ "\255"))
      val () = checkEq "encoded surrogate is three bad bytes" ((18, 7), measured "\237\160\128")
      val () = checkString "wrap emits U+FFFD"
                 ("W=12 H=7\ny=0 w=12 [A@0,0(6) \239\191\189@6,0(6)]",
                  layoutStr (wrap 100 "A\128") handle Unicode.Malformed _ => "raised")

      (* ---- wrap: empty ---- *)
      val () = section "wrap empty"
      val () = checkInt "empty -> zero lines" (0, length (#lines (wrap 100 "")))
      val () = checkString "empty layout"
                 ("W=0 H=0\n", layoutStr (wrap 100 ""))

      (* ---- wrap: single line under width ---- *)
      val () = section "wrap single line"
      val () = checkString "HELLO one line, width = sum of advances"
                 ("W=30 H=7\ny=0 w=30 [H@0,0(6) E@6,0(6) L@12,0(6) L@18,0(6) O@24,0(6)]",
                  layoutStr (wrap 100 "HELLO"))

      (* ---- wrap: split at the expected space ---- *)
      val () = section "wrap at space"
      (* "AB CD EF": "AB CD" (w=30) fits in 30; " EF" overflows -> new line *)
      val () = checkString "AB CD EF wraps after CD"
                 ("W=30 H=14\n" ^
                  "y=0 w=30 [A@0,0(6) B@6,0(6) " ^ " @12,0(6) C@18,0(6) D@24,0(6)]\n" ^
                  "y=7 w=12 [E@0,7(6) F@6,7(6)]",
                  layoutStr (wrap 30 "AB CD EF"))

      (* ---- wrap: force-break an over-long word ---- *)
      val () = section "wrap force-break"
      (* "ABCDEF" in maxWidth 20: ABC (18) | DEF (18) *)
      val () = checkString "long word force-broken"
                 ("W=18 H=14\n" ^
                  "y=0 w=18 [A@0,0(6) B@6,0(6) C@12,0(6)]\n" ^
                  "y=7 w=18 [D@0,7(6) E@6,7(6) F@12,7(6)]",
                  layoutStr (wrap 20 "ABCDEF"))

      (* ---- wrap: hard newline forces a break and resets x ---- *)
      val () = section "wrap newline"
      val () = checkString "newline forces new line"
                 ("W=12 H=14\n" ^
                  "y=0 w=12 [A@0,0(6) B@6,0(6)]\n" ^
                  "y=7 w=12 [C@0,7(6) D@6,7(6)]",
                  layoutStr (wrap 100 "AB\nCD"))

      (* ---- wrap: blank line preserved ---- *)
      val () = section "wrap blank line"
      val () = checkInt "AB\\n\\nCD -> 3 lines" (3, length (#lines (wrap 100 "AB\n\nCD")))

      (* ---- wrap: leading space dropped on continuation ---- *)
      val () = section "wrap leading space"
      (* CJK then CJK: each 12 wide, maxWidth 12 -> two lines *)
      val () = checkString "two wide chars wrap"
                 ("W=12 H=14\n" ^
                  "y=0 w=12 [" ^ cjk ^ "@0,0(12)]\n" ^
                  "y=7 w=12 [" ^ cjk ^ "@0,7(12)]",
                  layoutStr (wrap 12 (cjk ^ cjk)))

      (* ---- wrap: CRLF ---- *)
      val () = section "wrap CRLF"
      val () = checkString "CRLF wraps like LF"
                 (layoutStr (wrap 100 "AB\nCD"), layoutStr (wrap 100 "AB\r\nCD"))
      val () = checkInt "blank CRLF line kept" (3, length (#lines (wrap 100 "AB\r\n\r\nCD")))

      (* ---- wrap: spaces at the ends of a paragraph ---- *)
      val () = section "wrap indentation and trailing spaces"
      (* each line's text, then its width *)
      fun texts mw s =
        String.concatWith "|"
          (map (fn ({ width, glyphs, ... } : TL.line) =>
                  String.concat (map #ch glyphs) ^ "=" ^ Int.toString width)
               (#lines (wrap mw s)))
      val () = checkString "indentation kept" ("  AB=24", texts 100 "  AB")
      val () = checkString "indented glyph positions"
                 ("W=12 H=7\ny=0 w=12 [" ^ " @0,0(6) A@6,0(6)]", layoutStr (wrap 100 " A"))
      val () = checkString "indentation of a later paragraph" ("A=6|  B=18", texts 100 "A\n  B")
      val () = checkString "only spaces" ("   =18", texts 100 "   ")
      val () = checkString "trailing spaces kept" ("AB  =24", texts 100 "AB  ")
      val () = checkString "trailing spaces that do not fit are dropped" ("AB =18", texts 18 "AB   ")
      val () = checkString "indentation wider than the line" ("  =12|AB=12", texts 12 "    AB")
      val () = checkString "indentation in a line narrower than a cell" ("A=6", texts 3 " A")
      val () = checkString "spaces at a wrap boundary still dropped" ("AB=12|CD=12", texts 12 "AB   CD")
      val () = checkEq "wrap and measure agree" (TL.measure font " A B ",
                 (fn l => (#width l, #height l)) (wrap 100 " A B "))

      (* ---- custom line height ---- *)
      val () = section "line height"
      val lay = TL.wrap { font = font, maxWidth = 100, lineHeight = SOME 10 } "AB\nCD"
      val () = checkInt "custom lineHeight applied to height" (20, #height lay)
      val () = checkInt "second line y = 10"
                 (10, #y (hd (tl (#lines lay))))
    in () end

  fun run () = (reset (); runAll (); Harness.run ())
end
