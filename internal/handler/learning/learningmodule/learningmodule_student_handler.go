package learningmodule

import (
	"net/http"
	"net/url"

	"github.com/gin-gonic/gin"

	learningmoduledto "github.com/khalieftechcraftinnovation-dev/rumbasha-backend/internal/dto/learning/learningmodule"
	"github.com/khalieftechcraftinnovation-dev/rumbasha-backend/internal/middleware"
	"github.com/khalieftechcraftinnovation-dev/rumbasha-backend/internal/response"
)

// StudentList menangani GET /api/v1/student/learning-modules: modul di jenjang siswa, yang di luar
// paketnya ikut tampil dengan locked = true.
// @Summary List student learning modules
// @Tags Learning Modules
// @Produce json
// @Security BearerAuth
// @Param query query learningmoduledto.StudentListQuery false "Filters and pagination"
// @Success 200 {object} response.Body
// @Failure 401 {object} response.Body
// @Failure 403 {object} response.Body
// @Failure 422 {object} response.Body
// @Failure 500 {object} response.Body
// @Router /student/learning-modules [get]
func (h *LearningModuleHandler) StudentList(c *gin.Context) {
	var q learningmoduledto.StudentListQuery
	if err := c.ShouldBindQuery(&q); err != nil {
		response.ValidationError(c, err)
		return
	}
	access, modules, f, total, err := h.service.StudentList(c.Request.Context(), middleware.GetUserID(c), q)
	if err != nil {
		h.handleError(c, err)
		return
	}
	items := make([]learningmoduledto.StudentModuleResponse, 0, len(modules))
	for _, m := range modules {
		items = append(items, learningmoduledto.ToStudentModuleResponse(m, h.service.StudentFileURL(m.ID)))
	}
	response.SuccessWithMeta(c, "Daftar modul",
		learningmoduledto.StudentListResponse{Access: learningmoduledto.ToStudentAccessResponse(access), Modules: items},
		response.Meta{Page: f.Page, PerPage: f.PerPage, Total: total})
}

// Open menangani POST /api/v1/student/learning-modules/:id/open: buka modul (cek jenjang & paket,
// catat riwayat buka). data = modul + file.url untuk membaca PDF.
// @Summary Open learning module
// @Tags Learning Modules
// @Accept json
// @Produce json
// @Security BearerAuth
// @Param id path string true "Path identifier"
// @Success 200 {object} response.Body
// @Failure 401 {object} response.Body
// @Failure 403 {object} response.Body
// @Failure 404 {object} response.Body
// @Failure 500 {object} response.Body
// @Router /student/learning-modules/{id}/open [post]
func (h *LearningModuleHandler) Open(c *gin.Context) {
	module, err := h.service.Open(c.Request.Context(), middleware.GetUserID(c), c.Param("id"))
	if err != nil {
		h.handleError(c, err)
		return
	}
	response.Success(c, http.StatusOK, "Modul dibuka", learningmoduledto.ToStudentModuleResponse(module, h.service.StudentFileURL(module.ID)))
}

// StudentFile menangani GET /api/v1/student/learning-modules/:id/file: kirim PDF (akses dicek).
// @Summary Download learning module PDF as student
// @Tags Learning Modules
// @Produce application/pdf
// @Security BearerAuth
// @Param id path string true "Path identifier"
// @Success 200 {file} file
// @Failure 401 {object} response.Body
// @Failure 403 {object} response.Body
// @Failure 404 {object} response.Body
// @Failure 500 {object} response.Body
// @Router /student/learning-modules/{id}/file [get]
func (h *LearningModuleHandler) StudentFile(c *gin.Context) {
	filePath, fileName, err := h.service.StudentFilePath(c.Request.Context(), middleware.GetUserID(c), c.Param("id"))
	if err != nil {
		h.handleError(c, err)
		return
	}
	sendPDF(c, filePath, fileName)
}

// sendPDF mengirim file PDF untuk ditampilkan langsung di browser.
func sendPDF(c *gin.Context, filePath, fileName string) {
	c.Header("Content-Disposition", "inline; filename*=UTF-8''"+url.PathEscape(fileName))
	c.Header("Cache-Control", "private, max-age=0")
	c.Header("X-Content-Type-Options", "nosniff")
	c.Header("Content-Type", "application/pdf")
	c.File(filePath)
}
