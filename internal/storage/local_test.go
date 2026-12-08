package storage

import (
	"os"
	"path/filepath"
	"testing"
)

func TestEnsureDirCreatesStorageRoot(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "uploads", "storage")
	store := NewLocal(dir, "http://localhost:8080")

	if err := store.EnsureDir(); err != nil {
		t.Fatalf("EnsureDir() error = %v", err)
	}
	info, err := os.Stat(dir)
	if err != nil {
		t.Fatalf("storage directory was not created: %v", err)
	}
	if !info.IsDir() {
		t.Fatalf("storage path %q is not a directory", dir)
	}
}

func TestEnsureDirRejectsFilePath(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "not-a-directory")
	if err := os.WriteFile(dir, []byte("file"), 0o600); err != nil {
		t.Fatal(err)
	}

	store := NewLocal(dir, "http://localhost:8080")
	if err := store.EnsureDir(); err == nil {
		t.Fatal("EnsureDir() error = nil, want a file path error")
	}
}
