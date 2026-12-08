package router

import (
	"bytes"
	"net/http"
	"strings"
	"testing"

	"github.com/xuri/excelize/v2"
	"golang.org/x/crypto/bcrypt"

	loginmodel "github.com/khalieftechcraftinnovation-dev/rumbasha-backend/internal/model/auth/login"
)

func TestUsers_UploadExcelAndDownloadTemplate(t *testing.T) {
	r, db := setupRouter(t)
	_, superAdmin := staffUser(t, db, loginmodel.RoleSuperAdmin, "super.utama", "Super Utama")
	newBranch(t, db, "Surabaya Timur")

	templateRes := sendRequest(r, http.MethodGet, "/api/v1/users/import/template", "", superAdmin)
	if templateRes.Code != http.StatusOK ||
		!strings.Contains(templateRes.Header().Get("Content-Type"), "spreadsheetml.sheet") {
		t.Fatalf("download template: status %d, headers %v", templateRes.Code, templateRes.Header())
	}
	f, err := excelize.OpenReader(bytes.NewReader(templateRes.Body.Bytes()))
	if err != nil {
		t.Fatalf("template bukan workbook valid: %v", err)
	}
	defer f.Close()
	rows, err := f.GetRows("Template")
	if err != nil || len(rows) == 0 {
		t.Fatalf("sheet Template tidak ada: rows=%v err=%v", rows, err)
	}
	headers := make(map[string]int, len(rows[0]))
	for i, header := range rows[0] {
		headers[header] = i + 1
	}
	for _, header := range []string{"role", "username", "name", "password", "phone", "branch_name", "education_level_name", "grade_name", "join_date", "end_date"} {
		if headers[header] == 0 {
			t.Fatalf("header %q tidak ada di template: %v", header, rows[0])
		}
	}

	for row, values := range []map[string]string{
		{
			"role": "student", "username": "siswa.andi", "name": "Andi Wijaya", "phone": "81234567890",
			"branch_name": "Surabaya Timur", "education_level_name": "SD", "grade_name": "Kelas 5",
			"join_date": "2026-01-15", "end_date": "2027-01-15",
		},
		{"role": "tutor", "username": "tutor.budi", "name": "Budi", "phone": "81234567891", "branch_name": "Surabaya Timur"},
		{"role": "admin", "username": "admin.sari", "name": "Sari Dewi", "phone": "81234567892", "branch_name": "Surabaya Timur"},
	} {
		for header, value := range values {
			cell, err := excelize.CoordinatesToCellName(headers[header], row+2)
			if err != nil {
				t.Fatal(err)
			}
			if err := f.SetCellStr("Template", cell, value); err != nil {
				t.Fatal(err)
			}
		}
	}
	data, err := f.WriteToBuffer()
	if err != nil {
		t.Fatal(err)
	}
	res := sendUserExcelTo(r, "/api/v1/users/import", "users.xlsx", data.Bytes(), superAdmin)
	if res.Code != http.StatusCreated {
		t.Fatalf("upload: status %d, body: %s", res.Code, res.Body)
	}

	for username, password := range map[string]string{
		"siswa.andi": "andiwijaya",
		"tutor.budi": "budi",
		"admin.sari": "saridewi",
	} {
		var hash string
		if err := db.Raw(`SELECT password_hash FROM users WHERE username = ?`, username).Scan(&hash).Error; err != nil {
			t.Fatal(err)
		}
		if err := bcrypt.CompareHashAndPassword([]byte(hash), []byte(password)); err != nil {
			t.Errorf("%s password tidak sesuai default: %v", username, err)
		}
	}
	var students int
	db.Raw(`SELECT COUNT(*) FROM students s JOIN users u ON u.id = s.user_id WHERE u.username = 'siswa.andi'`).Scan(&students)
	if students != 1 {
		t.Errorf("data siswa tersimpan %d, seharusnya 1", students)
	}
}

func TestUsers_UploadExcelRequiresStudentEndDate(t *testing.T) {
	r, db := setupRouter(t)
	_, superAdmin := staffUser(t, db, loginmodel.RoleSuperAdmin, "super.utama", "Super Utama")
	newBranch(t, db, "Surabaya Timur")
	templateRes := sendRequest(r, http.MethodGet, "/api/v1/users/import/template", "", superAdmin)
	if templateRes.Code != http.StatusOK {
		t.Fatalf("download template: status %d", templateRes.Code)
	}
	f, err := excelize.OpenReader(bytes.NewReader(templateRes.Body.Bytes()))
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	rows, err := f.GetRows("Template")
	if err != nil {
		t.Fatal(err)
	}
	headers := make(map[string]int, len(rows[0]))
	for i, header := range rows[0] {
		headers[header] = i + 1
	}
	for header, value := range map[string]string{
		"role": "student", "username": "siswa.tes", "name": "Siswa Tes", "phone": "81234567890",
		"branch_name": "Surabaya Timur", "education_level_name": "SD", "grade_name": "Kelas 5", "join_date": "2026-01-15", "end_date": "",
	} {
		cell, err := excelize.CoordinatesToCellName(headers[header], 2)
		if err != nil {
			t.Fatal(err)
		}
		if err := f.SetCellStr("Template", cell, value); err != nil {
			t.Fatal(err)
		}
	}
	data, err := f.WriteToBuffer()
	if err != nil {
		t.Fatal(err)
	}
	res := sendUserExcelTo(r, "/api/v1/users/import", "users.xlsx", data.Bytes(), superAdmin)
	if res.Code != http.StatusUnprocessableEntity || !strings.Contains(res.Body.String(), "wajib diisi untuk siswa") {
		t.Fatalf("end_date siswa kosong: status %d, body %s", res.Code, res.Body)
	}
	var count int
	db.Raw(`SELECT COUNT(*) FROM users WHERE username = 'siswa.tes'`).Scan(&count)
	if count != 0 {
		t.Errorf("baris tidak valid tersimpan: %d user", count)
	}
}
