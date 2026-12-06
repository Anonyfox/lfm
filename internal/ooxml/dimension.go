package ooxml

import (
	"archive/zip"
	"bytes"
	"fmt"
	"io"
	"strconv"
	"strings"
)

// A worksheet's <dimension ref> is the range its cells use. Excel reads past
// a wrong one, but strict readers refuse a cell outside it, so every
// worksheet lfm writes declares the range of the cells it holds.

var (
	cellStart      = []byte(`<c r="`)
	dimensionStart = []byte(`<dimension ref="`)
)

// span is a cell range by column and row numbers, 1-based.
type span struct{ col0, row0, col1, row1 int }

func (s span) String() string {
	first := column(s.col0) + strconv.Itoa(s.row0)
	if s.col0 == s.col1 && s.row0 == s.row1 {
		return first
	}
	return first + ":" + column(s.col1) + strconv.Itoa(s.row1)
}

func (s span) holds(col, row int) bool {
	return col >= s.col0 && col <= s.col1 && row >= s.row0 && row <= s.row1
}

// usedRange is A1 to the last column and row any cell of the worksheet
// part reaches; A1 when it has no cell. ok is false for a reference that
// is not a cell.
func usedRange(sheet []byte) (s span, ok bool) {
	s = span{1, 1, 1, 1}
	for rest := sheet; ; {
		at := bytes.Index(rest, cellStart)
		if at < 0 {
			return s, true
		}
		rest = rest[at+len(cellStart):]
		end := bytes.IndexByte(rest, '"')
		if end < 0 {
			return s, false
		}
		col, row, valid := cell(string(rest[:end]))
		if !valid {
			return s, false
		}
		s.col1, s.row1 = max(s.col1, col), max(s.row1, row)
	}
}

// SetDimension returns the worksheet part with its <dimension ref> set to
// the range its cells use. A part without a dimension element, or with a
// cell reference that is not one, comes back unchanged.
func SetDimension(sheet []byte) []byte {
	at := bytes.Index(sheet, dimensionStart)
	if at < 0 {
		return sheet
	}
	from := at + len(dimensionStart)
	end := bytes.IndexByte(sheet[from:], '"')
	if end < 0 {
		return sheet
	}
	used, ok := usedRange(sheet[from+end:])
	if !ok {
		return sheet
	}
	ref := used.String()
	if string(sheet[from:from+end]) == ref {
		return sheet
	}
	out := make([]byte, 0, len(sheet)+len(ref))
	out = append(out, sheet[:from]...)
	out = append(out, ref...)
	return append(out, sheet[from+end:]...)
}

// CheckDimension reports a worksheet part whose <dimension ref> does not
// hold every cell it has. A part without one passes: the element is
// optional.
func CheckDimension(sheet []byte) error {
	at := bytes.Index(sheet, dimensionStart)
	if at < 0 {
		return nil
	}
	from := at + len(dimensionStart)
	end := bytes.IndexByte(sheet[from:], '"')
	if end < 0 {
		return fmt.Errorf("the dimension element is not closed")
	}
	ref := string(sheet[from : from+end])
	declared, ok := parseSpan(ref)
	if !ok {
		return fmt.Errorf("dimension %q is not a cell range", ref)
	}
	for rest := sheet[from+end:]; ; {
		at := bytes.Index(rest, cellStart)
		if at < 0 {
			return nil
		}
		rest = rest[at+len(cellStart):]
		end := bytes.IndexByte(rest, '"')
		if end < 0 {
			return fmt.Errorf("a cell reference is not closed")
		}
		name := string(rest[:end])
		col, row, valid := cell(name)
		if !valid {
			return fmt.Errorf("cell reference %q is not a cell", name)
		}
		if !declared.holds(col, row) {
			return fmt.Errorf("cell %s lies outside dimension %s", name, ref)
		}
	}
}

// CheckDimensions runs CheckDimension over every worksheet of an .xlsx.
func CheckDimensions(xlsx []byte) error {
	r, err := zip.NewReader(bytes.NewReader(xlsx), int64(len(xlsx)))
	if err != nil {
		return err
	}
	for _, f := range r.File {
		if !strings.HasPrefix(f.Name, "xl/worksheets/") || !strings.HasSuffix(f.Name, ".xml") {
			continue
		}
		rc, err := f.Open()
		if err != nil {
			return err
		}
		data, err := io.ReadAll(rc)
		rc.Close()
		if err != nil {
			return err
		}
		if err := CheckDimension(data); err != nil {
			return fmt.Errorf("%s: %w", f.Name, err)
		}
	}
	return nil
}

func parseSpan(ref string) (span, bool) {
	first, last, isRange := strings.Cut(ref, ":")
	c0, r0, ok := cell(first)
	if !ok {
		return span{}, false
	}
	if !isRange {
		return span{c0, r0, c0, r0}, true
	}
	c1, r1, ok := cell(last)
	if !ok || c1 < c0 || r1 < r0 {
		return span{}, false
	}
	return span{c0, r0, c1, r1}, true
}

// cell reads a reference such as B12 or $B$12.
func cell(ref string) (col, row int, ok bool) {
	ref = strings.ReplaceAll(ref, "$", "")
	i := 0
	for i < len(ref) && ref[i] >= 'A' && ref[i] <= 'Z' {
		col = col*26 + int(ref[i]-'A'+1)
		i++
	}
	if i == 0 || i > 3 || i == len(ref) {
		return 0, 0, false
	}
	row, err := strconv.Atoi(ref[i:])
	if err != nil || row < 1 || ref[i] == '+' || ref[i] == '-' {
		return 0, 0, false
	}
	return col, row, true
}

func column(n int) string {
	var b []byte
	for n > 0 {
		n--
		b = append([]byte{byte('A' + n%26)}, b...)
		n /= 26
	}
	return string(b)
}
