package user

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
)

// UserImportTemplate membaca workbook yang sama dengan template_user.xlsx di dokumentasi.
func UserImportTemplate() ([]byte, error) {
	dir, err := os.Getwd()
	if err != nil {
		return nil, fmt.Errorf("menentukan direktori template upload user: %w", err)
	}
	startDir := dir
	for {
		path := filepath.Join(dir, "docs", "Template Upload", "template_user.xlsx")
		data, err := os.ReadFile(path)
		if err == nil {
			return data, nil
		}
		if !errors.Is(err, os.ErrNotExist) {
			return nil, fmt.Errorf("membaca template upload user %q: %w", path, err)
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			break
		}
		dir = parent
	}
	return nil, fmt.Errorf("template upload user tidak ditemukan dari direktori %q", startDir)
}
