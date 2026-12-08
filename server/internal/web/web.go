package web

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"strings"
)

type ctxKey int

const (
	userKey ctxKey = iota
	adminKey
)

func WithUser(ctx context.Context, id string, admin bool) context.Context {
	return context.WithValue(context.WithValue(ctx, userKey, id), adminKey, admin)
}

func UserID(r *http.Request) string {
	v, _ := r.Context().Value(userKey).(string)
	return v
}

func IsAdmin(r *http.Request) bool {
	v, _ := r.Context().Value(adminKey).(bool)
	return v
}

func JSON(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(body)
}

func Error(w http.ResponseWriter, status int, msg string) {
	JSON(w, status, map[string]string{"error": msg})
}

func Decode(r *http.Request, v any) bool {
	return json.NewDecoder(r.Body).Decode(v) == nil
}

func B64(s string) ([]byte, bool) {
	b, err := base64.StdEncoding.DecodeString(s)
	return b, err == nil
}

func Bearer(r *http.Request) string {
	h := r.Header.Get("Authorization")
	if after, ok := strings.CutPrefix(h, "Bearer "); ok {
		return after
	}
	return ""
}

func ClientIP(r *http.Request) string {
	if f := r.Header.Get("X-Forwarded-For"); f != "" {
		return strings.TrimSpace(strings.Split(f, ",")[0])
	}
	return r.RemoteAddr
}
