package api

import (
	"net/http"

	"smcp/server/internal/admin"
	"smcp/server/internal/auth"
	"smcp/server/internal/chat"
	"smcp/server/internal/config"
	"smcp/server/internal/contacts"
	"smcp/server/internal/emergency"
	"smcp/server/internal/hub"
	"smcp/server/internal/media"
	"smcp/server/internal/ratelimit"
	"smcp/server/internal/storage"
	"smcp/server/internal/store"
	"smcp/server/internal/telemetry"
	"smcp/server/internal/web"
)

func Router(cfg config.Config, st *store.Store, rl *ratelimit.Limiter, a *auth.Auth, h *hub.Hub) http.Handler {
	blob := storage.New(cfg.SupabaseURL, cfg.SupabaseKey, cfg.StorageBucket)
	ct := contacts.New(st, rl, h)
	ch := chat.New(st, h, blob)
	md := media.New(st, h, blob)
	tl := telemetry.New(st)
	em := emergency.New(st, h)
	ad := admin.New(st, h)

	authed := http.NewServeMux()
	authed.HandleFunc("POST /admin/users", a.AdminOnly(a.AddUser))
	authed.HandleFunc("GET /admin/users", a.AdminOnly(ad.Users))
	authed.HandleFunc("GET /admin/audit", a.AdminOnly(ad.Audit))
	authed.HandleFunc("GET /admin/telemetry", a.AdminOnly(tl.AdminRead))
	authed.HandleFunc("GET /admin/pubkey", ad.Pubkey)
	authed.HandleFunc("GET /presence", ad.Presence)
	authed.HandleFunc("POST /contacts/lookup", ct.Lookup)
	authed.HandleFunc("POST /contacts/request", ct.Request)
	authed.HandleFunc("POST /contacts/accept", ct.Accept)
	authed.HandleFunc("GET /contacts/requests", ct.Pending)
	authed.HandleFunc("POST /contacts/reject", ct.Reject)
	authed.HandleFunc("GET /contacts/accepted", ct.Accepted)
	authed.HandleFunc("POST /conversations/delete", ch.Delete)
	authed.HandleFunc("POST /conversations/tombstones", ch.Tombstones)
	authed.HandleFunc("POST /conversations", ch.Create)
	authed.HandleFunc("POST /messages", ch.Send)
	authed.HandleFunc("GET /messages/pending", ch.Pending)
	authed.HandleFunc("POST /messages/read", ch.Read)
	authed.HandleFunc("POST /media/blob", md.UploadBlob)
	authed.HandleFunc("GET /media/blob", md.DownloadBlob)
	authed.HandleFunc("POST /media", md.Create)
	authed.HandleFunc("GET /media/pending", md.Pending)
	authed.HandleFunc("POST /media/fetched", md.Fetched)
	authed.HandleFunc("POST /telemetry/token", tl.MintToken)
	authed.HandleFunc("POST /telemetry/revoke", tl.RevokeToken)
	authed.HandleFunc("GET /emergency/pending", em.Pending)
	authed.HandleFunc("GET /admin/safety", a.AdminOnly(em.GetSafety))
	authed.HandleFunc("POST /admin/safety", a.AdminOnly(em.SetSafety))

	mux := http.NewServeMux()
	mux.HandleFunc("GET /health", func(w http.ResponseWriter, _ *http.Request) { web.JSON(w, 200, map[string]string{"status": "ok"}) })
	mux.HandleFunc("POST /signup", a.Signup)
	mux.HandleFunc("POST /login/start", a.LoginStart)
	mux.HandleFunc("POST /login/verify", a.LoginVerify)
	mux.HandleFunc("POST /recovery", a.Recovery)
	mux.HandleFunc("POST /telemetry", tl.Ingest)
	mux.HandleFunc("POST /emergency", em.Raise)
	mux.HandleFunc("GET /guard", em.Guard)
	mux.HandleFunc("GET /ws", h.Serve)
	mux.Handle("/", a.Middleware(authed))

	return cors(apiKey(cfg.APIKey, mux))
}

func apiKey(key string, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/health" || r.URL.Path == "/ws" || r.Method == http.MethodOptions {
			next.ServeHTTP(w, r)
			return
		}
		if r.Header.Get("x-api-key") != key {
			web.Error(w, 401, "unauthorized")
			return
		}
		next.ServeHTTP(w, r)
	})
}

func cors(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hd := w.Header()
		hd.Set("Access-Control-Allow-Origin", "*")
		hd.Set("Access-Control-Allow-Methods", "GET,POST,DELETE,OPTIONS")
		hd.Set("Access-Control-Allow-Headers", "content-type,authorization,x-api-key")
		if r.Method == http.MethodOptions {
			w.WriteHeader(204)
			return
		}
		next.ServeHTTP(w, r)
	})
}
