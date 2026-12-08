package user

import (
	"bytes"
	"strings"
	"testing"

	"github.com/xuri/excelize/v2"
)

func TestUserImportTemplateContainsRequiredFieldsAndInstructions(t *testing.T) {
	data, err := UserImportTemplate()
	if err != nil {
		t.Fatal(err)
	}
	f, err := excelize.OpenReader(bytes.NewReader(data))
	if err != nil {
		t.Fatalf("template bukan workbook valid: %v", err)
	}
	defer f.Close()

	rows, err := f.GetRows("Template")
	if err != nil || len(rows) == 0 {
		t.Fatalf("sheet Template tidak ada: rows=%v err=%v", rows, err)
	}
	headers := make(map[string]bool, len(rows[0]))
	for _, header := range rows[0] {
		headers[header] = true
	}
	for _, header := range []string{"role", "username", "name", "password", "phone", "branch_name", "education_level_name", "grade_name", "join_date", "end_date"} {
		if !headers[header] {
			t.Errorf("header %q tidak ada: %v", header, rows[0])
		}
	}

	instructions, err := f.GetRows("Petunjuk")
	if err != nil {
		t.Fatal(err)
	}
	var instructionText strings.Builder
	for _, row := range instructions {
		instructionText.WriteString(strings.Join(row, "\n"))
	}
	joined := instructionText.String()
	for _, text := range []string{"student", "tutor", "admin", "end_date", "huruf kecil tanpa spasi", "phone"} {
		if !strings.Contains(joined, text) {
			t.Errorf("instruksi tidak menyebut %q", text)
		}
	}

}

func TestDefaultImportPasswordNormalizesRealName(t *testing.T) {
	if got, want := defaultImportPassword("  Budi\t Wijaya  "), "budiwijaya"; got != want {
		t.Errorf("defaultImportPassword() = %q, want %q", got, want)
	}
}
