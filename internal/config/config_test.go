package config

import "testing"

func TestLoadDefaultsStorageDirToLocalFolder(t *testing.T) {
	t.Setenv("STORAGE_DIR", "")

	if got := Load().StorageDir; got != "./storage" {
		t.Fatalf("StorageDir = %q, want %q", got, "./storage")
	}
}
