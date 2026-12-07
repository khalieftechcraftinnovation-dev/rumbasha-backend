package router

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"regexp"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"

	"github.com/khalieftechcraftinnovation-dev/rumbasha-backend/internal/apilog"
)

func TestSwaggerDocumentsEveryAPIEndpoint(t *testing.T) {
	previousMode := gin.Mode()
	gin.SetMode(gin.TestMode)
	t.Cleanup(func() { gin.SetMode(previousMode) })

	apiLog, err := apilog.NewWriter(t.TempDir(), 1)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(apiLog.Close)

	engine := New(Handlers{}, "test-secret", apiLog, t.TempDir())

	specResponse := httptest.NewRecorder()
	engine.ServeHTTP(specResponse, httptest.NewRequest(http.MethodGet, "/swagger/doc.json", nil))
	if specResponse.Code != http.StatusOK {
		t.Fatalf("Swagger spec returned status %d, want %d", specResponse.Code, http.StatusOK)
	}

	var spec struct {
		Paths map[string]map[string]json.RawMessage `json:"paths"`
	}
	if err := json.Unmarshal(specResponse.Body.Bytes(), &spec); err != nil {
		t.Fatalf("decode Swagger spec: %v", err)
	}

	uiResponse := httptest.NewRecorder()
	engine.ServeHTTP(uiResponse, httptest.NewRequest(http.MethodGet, "/swagger/index.html", nil))
	if uiResponse.Code != http.StatusOK {
		t.Fatalf("Swagger UI returned status %d, want %d", uiResponse.Code, http.StatusOK)
	}

	pathParam := regexp.MustCompile(`:([^/]+)`)
	for _, route := range engine.Routes() {
		if !strings.HasPrefix(route.Path, "/api/v1/") {
			continue
		}
		path := strings.TrimPrefix(route.Path, "/api/v1")
		path = pathParam.ReplaceAllString(path, `{$1}`)
		if _, ok := spec.Paths[path][strings.ToLower(route.Method)]; !ok {
			t.Errorf("Swagger spec is missing %s %s", route.Method, route.Path)
		}
	}
}
