package ooxml

import (
	"strings"
	"testing"
)

func TestOrderPutsChildrenInSchemaOrder(t *testing.T) {
	for in, want := range map[string]string{
		// pPr: spacing before ind, jc after both.
		`<w:p><w:pPr><w:jc w:val="center"/><w:ind w:left="1"/><w:spacing w:after="2"/></w:pPr></w:p>`: `<w:p><w:pPr><w:spacing w:after="2"/><w:ind w:left="1"/><w:jc w:val="center"/></w:pPr></w:p>`,
		// tblPr and its borders.
		`<w:tblPr><w:tblLayout w:type="fixed"/><w:tblBorders><w:bottom/><w:top/><w:left/></w:tblBorders><w:tblW w:w="1"/></w:tblPr>`: `<w:tblPr><w:tblW w:w="1"/><w:tblBorders><w:top/><w:left/><w:bottom/></w:tblBorders><w:tblLayout w:type="fixed"/></w:tblPr>`,
		// A doughnut series takes no invertIfNegative, prefixed or not.
		`<doughnutChart><ser><idx val="0"></idx><invertIfNegative val="0"></invertIfNegative><val></val></ser></doughnutChart>`: `<doughnutChart><ser><idx val="0"></idx><val></val></ser></doughnutChart>`,
		// SpreadsheetML fonts as Excel writes them; unknown parents stay as they are.
		`<font><color rgb="1"/><b/><sz val="10"/></font><other><z/><a/></other>`: `<font><b/><sz val="10"/><color rgb="1"/></font><other><z/><a/></other>`,
	} {
		if got := string(Order([]byte(in))); got != want {
			t.Errorf("Order(%s)\n got %s\nwant %s", in, got, want)
		}
	}
	broken := []byte(`<a><b></a>`)
	if got := Order(broken); string(got) != string(broken) {
		t.Error("a part that is not well-formed must come back unchanged")
	}
}

func sheet(dimension, cells string) []byte {
	return []byte(`<worksheet><dimension ref="` + dimension + `"></dimension><sheetData><row r="1">` + cells + `</row></sheetData></worksheet>`)
}

func TestCheckDimensionReportsACellOutsideIt(t *testing.T) {
	// The smallest case: excelize's A1 over a sheet whose cell is B1.
	if err := CheckDimension(sheet("A1", `<c r="B1"><v>1</v></c>`)); err == nil || !strings.Contains(err.Error(), "B1") {
		t.Fatalf("a cell outside the dimension passed: %v", err)
	}
	for _, quiet := range [][]byte{
		sheet("A1:B1", `<c r="A1"><v>1</v></c><c r="B1"><v>2</v></c>`),
		sheet("A1:C3", `<c r="B1"><v>1</v></c>`), // a range wider than its cells is valid
		sheet("A1", ``),
		[]byte(`<worksheet><sheetData><row r="1"><c r="Z9"/></row></sheetData></worksheet>`), // no dimension at all
	} {
		if err := CheckDimension(quiet); err != nil {
			t.Errorf("%s: %v", quiet, err)
		}
	}
	if err := CheckDimension(sheet("1A", ``)); err == nil {
		t.Error("a dimension that is no range passed")
	}
}

func TestSetDimensionIsTheUsedRange(t *testing.T) {
	for _, c := range []struct{ in, want []byte }{
		{sheet("A1", `<c r="C2"><v>1</v></c><c r="AB1"><v>1</v></c><c r="B40"/>`), sheet("A1:AB40", `<c r="C2"><v>1</v></c><c r="AB1"><v>1</v></c><c r="B40"/>`)},
		{sheet("A1:Z9", ``), sheet("A1", ``)},
		{sheet("A1", `<c r="A1"/>`), sheet("A1", `<c r="A1"/>`)},
	} {
		got := SetDimension(c.in)
		if string(got) != string(c.want) {
			t.Errorf("SetDimension(%s)\n got %s\nwant %s", c.in, got, c.want)
		}
		if err := CheckDimension(got); err != nil {
			t.Error(err)
		}
	}
}
