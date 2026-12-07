package dailyquiz

import (
	"net/http"

	"github.com/gin-gonic/gin"

	dailyquizdto "github.com/khalieftechcraftinnovation-dev/rumbasha-backend/internal/dto/quiz/dailyquiz"
	"github.com/khalieftechcraftinnovation-dev/rumbasha-backend/internal/middleware"
	"github.com/khalieftechcraftinnovation-dev/rumbasha-backend/internal/response"
)

// History menangani GET /api/v1/student/daily-quizzes: riwayat Daily Quiz siswa (materi, level,
// waktu, nilai, point), terbaru dulu.
// @Summary Get daily quiz history
// @Description riwayat Daily Quiz siswa
// @Tags Daily Quiz
// @Produce json
// @Security BearerAuth
// @Param query query dailyquizdto.HistoryQuery false "Filters and pagination"
// @Success 200 {object} response.Body
// @Failure 401 {object} response.Body
// @Failure 403 {object} response.Body
// @Failure 422 {object} response.Body
// @Failure 500 {object} response.Body
// @Router /student/daily-quizzes [get]
func (h *DailyQuizHandler) History(c *gin.Context) {
	var q dailyquizdto.HistoryQuery
	if err := c.ShouldBindQuery(&q); err != nil {
		response.ValidationError(c, err)
		return
	}
	items, f, total, err := h.service.History(c.Request.Context(), middleware.GetUserID(c), q)
	if err != nil {
		h.handleError(c, err)
		return
	}
	response.SuccessWithMeta(c, "Riwayat Daily Quiz", dailyquizdto.ToHistoryResponses(items),
		response.Meta{Page: f.Page, PerPage: f.PerPage, Total: total})
}

// HistoryStats menangani GET /api/v1/student/daily-quizzes/stats: rata-rata nilai & jumlah quiz,
// point, dan peringkat (bulan ini + sepanjang waktu).
// @Summary Get daily quiz history statistics
// @Description statistik (bulan ini + semua waktu)
// @Tags Daily Quiz
// @Produce json
// @Security BearerAuth
// @Param query query dailyquizdto.HistoryStatsQuery false "Filters and pagination"
// @Success 200 {object} response.Body
// @Failure 401 {object} response.Body
// @Failure 403 {object} response.Body
// @Failure 422 {object} response.Body
// @Failure 500 {object} response.Body
// @Router /student/daily-quizzes/stats [get]
func (h *DailyQuizHandler) HistoryStats(c *gin.Context) {
	var q dailyquizdto.HistoryStatsQuery
	if err := c.ShouldBindQuery(&q); err != nil {
		response.ValidationError(c, err)
		return
	}
	stats, err := h.service.HistoryStats(c.Request.Context(), middleware.GetUserID(c), q)
	if err != nil {
		h.handleError(c, err)
		return
	}
	response.Success(c, http.StatusOK, "Statistik Daily Quiz", dailyquizdto.ToHistoryStatsResponse(stats))
}
