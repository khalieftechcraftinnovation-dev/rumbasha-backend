// Package login (handler) menangani endpoint /auth (login, refresh, logout, me).
// Tugas handler: baca request â†’ panggil service â†’ kirim response.
// Aturan bisnis TIDAK boleh ditulis di sini, tempatnya di service.
//
// Di package lain, import dengan alias loginhandler:
//
//	loginhandler "github.com/khalieftechcraftinnovation-dev/rumbasha-backend/internal/handler/auth/login"
package login

import (
	"errors"
	"log"
	"net/http"

	"github.com/gin-gonic/gin"

	logindto "github.com/khalieftechcraftinnovation-dev/rumbasha-backend/internal/dto/auth/login"
	"github.com/khalieftechcraftinnovation-dev/rumbasha-backend/internal/middleware"
	loginmodel "github.com/khalieftechcraftinnovation-dev/rumbasha-backend/internal/model/auth/login"
	"github.com/khalieftechcraftinnovation-dev/rumbasha-backend/internal/response"
	loginservice "github.com/khalieftechcraftinnovation-dev/rumbasha-backend/internal/service/auth/login"
	subscriptionservice "github.com/khalieftechcraftinnovation-dev/rumbasha-backend/internal/service/billing/subscription"
)

// LoginHandler menangani semua endpoint /auth.
type LoginHandler struct {
	loginService        *loginservice.LoginService
	subscriptionService *subscriptionservice.SubscriptionService
}

// NewLoginHandler membuat LoginHandler. Dipanggil sekali di main.go.
func NewLoginHandler(loginService *loginservice.LoginService, subscriptionService *subscriptionservice.SubscriptionService) *LoginHandler {
	return &LoginHandler{loginService: loginService, subscriptionService: subscriptionService}
}

// Login menangani POST /api/v1/auth/login.
//
// @Summary Login
// @Description Menukar username dan password dengan access token serta refresh token.
// @Tags Authentication
// @Accept json
// @Produce json
// @Param request body logindto.LoginRequest true "Kredensial login"
// @Success 200 {object} response.Body
// @Failure 401 {object} response.Body
// @Failure 403 {object} response.Body
// @Failure 422 {object} response.Body
// @Failure 500 {object} response.Body
// @Router /auth/login [post]
//
// Catatan Go: (h *LoginHandler) di depan nama fungsi artinya Login adalah
// method milik LoginHandler, mirip $this di PHP.
func (h *LoginHandler) Login(c *gin.Context) {
	var req logindto.LoginRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		response.ValidationError(c, err)
		return
	}

	session, err := h.loginService.Login(c.Request.Context(), req.Username, req.Password, c.Request.UserAgent(), req.RememberMe)
	if err != nil {
		h.handleError(c, err)
		return
	}

	response.Success(c, http.StatusOK, "Login berhasil", toSessionResponse(session))
}

// Refresh menangani POST /api/v1/auth/refresh: menukar refresh token dengan token baru.
//
// @Summary Perbarui sesi
// @Description Menukar refresh token sekali pakai dengan pasangan token baru.
// @Tags Authentication
// @Accept json
// @Produce json
// @Param request body logindto.RefreshTokenRequest true "Refresh token"
// @Success 200 {object} response.Body
// @Failure 401 {object} response.Body
// @Failure 403 {object} response.Body
// @Failure 422 {object} response.Body
// @Failure 500 {object} response.Body
// @Router /auth/refresh [post]
func (h *LoginHandler) Refresh(c *gin.Context) {
	var req logindto.RefreshTokenRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		response.ValidationError(c, err)
		return
	}

	session, err := h.loginService.Refresh(c.Request.Context(), req.RefreshToken, c.Request.UserAgent())
	if err != nil {
		h.handleError(c, err)
		return
	}

	response.Success(c, http.StatusOK, "Sesi berhasil diperbarui", toSessionResponse(session))
}

// Logout menangani POST /api/v1/auth/logout.
//
// @Summary Logout
// @Description Mencabut refresh token agar sesi tidak dapat digunakan kembali.
// @Tags Authentication
// @Accept json
// @Produce json
// @Param request body logindto.RefreshTokenRequest true "Refresh token"
// @Success 200 {object} response.Body
// @Failure 401 {object} response.Body
// @Failure 422 {object} response.Body
// @Failure 500 {object} response.Body
// @Router /auth/logout [post]
func (h *LoginHandler) Logout(c *gin.Context) {
	var req logindto.RefreshTokenRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		response.ValidationError(c, err)
		return
	}

	if err := h.loginService.Logout(c.Request.Context(), req.RefreshToken); err != nil {
		h.handleError(c, err)
		return
	}

	response.Success(c, http.StatusOK, "Logout berhasil", nil)
}

// Me menangani GET /api/v1/auth/me: data user yang sedang login.
// Untuk siswa, ikut dikirim paket yang aktif HARI INI dan fitur yang terbuka.
//
// @Summary Ambil profil sesi
// @Description Mengambil data user dari access token; siswa juga mendapat paket dan fitur aktif hari ini.
// @Tags Authentication
// @Produce json
// @Security BearerAuth
// @Success 200 {object} response.Body
// @Failure 401 {object} response.Body
// @Failure 500 {object} response.Body
// @Router /auth/me [get]
func (h *LoginHandler) Me(c *gin.Context) {
	ctx := c.Request.Context()

	// GetUserID diisi oleh middleware.RequireAuth dari access token.
	user, err := h.loginService.GetUser(ctx, middleware.GetUserID(c))
	if err != nil {
		h.handleError(c, err)
		return
	}

	result := logindto.MeResponse{User: logindto.ToUserResponse(user)}

	if user.Role == loginmodel.RoleStudent {
		access, err := h.subscriptionService.GetTodayAccess(ctx, user.ID)
		if err != nil {
			h.handleError(c, err)
			return
		}
		result.Access = &logindto.AccessResponse{
			Subscription: logindto.ToSubscriptionResponse(access.Subscription),
			Features:     access.Features,
		}
	}

	response.Success(c, http.StatusOK, "Data user berhasil diambil", result)
}

// ChangePassword menangani POST /api/v1/auth/change-password: ubah kata sandi sendiri (semua role).
// Semua sesi lama dicabut; respons berisi sesi baru untuk perangkat ini (simpan token barunya).
//
// @Summary Ubah kata sandi
// @Description Mengubah kata sandi user yang sedang login, mencabut sesi lama, lalu menerbitkan sesi baru.
// @Tags Authentication
// @Accept json
// @Produce json
// @Security BearerAuth
// @Param request body logindto.ChangePasswordRequest true "Kata sandi saat ini dan kata sandi baru"
// @Success 200 {object} response.Body
// @Failure 401 {object} response.Body
// @Failure 403 {object} response.Body
// @Failure 422 {object} response.Body
// @Failure 500 {object} response.Body
// @Router /auth/change-password [post]
func (h *LoginHandler) ChangePassword(c *gin.Context) {
	var req logindto.ChangePasswordRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		response.ValidationError(c, err)
		return
	}
	session, err := h.loginService.ChangePassword(c.Request.Context(), middleware.GetUserID(c),
		req.CurrentPassword, req.NewPassword, c.Request.UserAgent(), req.RememberMe)
	if err != nil {
		h.handleError(c, err)
		return
	}
	response.Success(c, http.StatusOK, "Kata sandi berhasil diubah", toSessionResponse(session))
}

// handleError mengubah error dari service menjadi response HTTP yang sesuai.
//
// Catatan Go: Go tidak punya try/catch. Error dikembalikan sebagai nilai biasa,
// lalu dicek dengan errors.Is untuk tahu jenis error-nya.
func (h *LoginHandler) handleError(c *gin.Context, err error) {
	_ = c.Error(err) // dicatat di log API (field "process")

	switch {
	case errors.Is(err, loginmodel.ErrInvalidCredentials):
		response.Error(c, http.StatusUnauthorized, "Username atau kata sandi salah")
	case errors.Is(err, loginmodel.ErrAccountEnded):
		response.Error(c, http.StatusForbidden, "Masa aktif akun Anda sudah berakhir. Silakan hubungi admin")
	case errors.Is(err, loginmodel.ErrUserInactive):
		response.Error(c, http.StatusForbidden, "Akun Anda tidak aktif. Silakan hubungi admin")
	case errors.Is(err, loginmodel.ErrWrongPassword):
		response.ErrorWithFields(c, http.StatusUnprocessableEntity, "Validasi gagal", []response.FieldError{{Field: "current_password", Message: "kata sandi lama salah"}})
	case errors.Is(err, loginmodel.ErrSamePassword):
		response.ErrorWithFields(c, http.StatusUnprocessableEntity, "Validasi gagal", []response.FieldError{{Field: "new_password", Message: "harus berbeda dengan kata sandi lama"}})
	case errors.Is(err, loginmodel.ErrSessionExpired), errors.Is(err, loginmodel.ErrUserNotFound):
		response.Error(c, http.StatusUnauthorized, "Sesi sudah berakhir. Silakan login kembali")
	default:
		log.Printf("error tidak terduga di %s %s: %v", c.Request.Method, c.Request.URL.Path, err)
		response.Error(c, http.StatusInternalServerError, "Terjadi kesalahan pada server")
	}
}

// toSessionResponse mengubah loginservice.Session menjadi bentuk JSON.
func toSessionResponse(session loginservice.Session) logindto.SessionResponse {
	return logindto.ToSessionResponse(
		session.AccessToken,
		session.AccessTokenExpiresAt,
		session.RefreshToken,
		session.RefreshTokenExpiresAt,
		session.RememberMe,
		session.User,
	)
}
