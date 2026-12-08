package auth

import (
	"encoding/base64"
	"encoding/json"
	"net/http"
	"strconv"
	"sync"
	"time"

	"smcp/server/internal/crypto"
	"smcp/server/internal/ratelimit"
	"smcp/server/internal/store"
	"smcp/server/internal/web"
)

type session struct {
	userID  string
	isAdmin bool
	expires time.Time
}

type Auth struct {
	s        *store.Store
	rl       *ratelimit.Limiter
	admin    string
	mu       sync.RWMutex
	sessions map[string]session
}

func New(s *store.Store, rl *ratelimit.Limiter, adminPhone string) *Auth {
	a := &Auth{s: s, rl: rl, admin: adminPhone, sessions: map[string]session{}}
	go a.gc()
	return a
}

type signupReq struct {
	Phone        string `json:"phone"`
	InviteCode   string `json:"invite_code"`
	DisplayName  string `json:"display_name"`
	IdentityPub  string `json:"identity_pub"`
	SigningPub   string `json:"signing_pub"`
	RecoveryBlob string `json:"recovery_blob"`
	DeviceID     string `json:"device_id"`
}

func (a *Auth) Signup(w http.ResponseWriter, r *http.Request) {
	if !a.rl.Allow("signup:"+web.ClientIP(r), 10, time.Hour) {
		web.Error(w, 429, "rate limited")
		return
	}
	var req signupReq
	if !web.Decode(r, &req) {
		web.Error(w, 400, "bad request")
		return
	}
	idp, ok1 := web.B64(req.IdentityPub)
	sgp, ok2 := web.B64(req.SigningPub)
	rec, ok3 := web.B64(req.RecoveryBlob)
	if !ok1 || !ok2 || !ok3 || req.Phone == "" || req.DeviceID == "" {
		web.Error(w, 400, "bad fields")
		return
	}
	ctx := r.Context()
	bootstrap := false
	if req.Phone == a.admin {
		var n int
		a.s.Pool.QueryRow(ctx, `select count(*) from users where is_admin`).Scan(&n)
		bootstrap = n == 0
	}
	var code string
	if !bootstrap {
		var exp time.Time
		var used *time.Time
		if err := a.s.Pool.QueryRow(ctx,
			`select code, expires_at, used_at from invites where code=$1 and phone=$2`,
			req.InviteCode, req.Phone).Scan(&code, &exp, &used); err != nil || used != nil || time.Now().After(exp) {
			web.Error(w, 403, "invalid invite")
			return
		}
	}
	var id string
	if err := a.s.Pool.QueryRow(ctx,
		`insert into users(phone, display_name, identity_pub, signing_pub, recovery_blob, is_admin, device_id)
		 values($1,$2,$3,$4,$5,$6,$7) returning id::text`,
		req.Phone, req.DisplayName, idp, sgp, rec, req.Phone == a.admin, req.DeviceID).Scan(&id); err != nil {
		web.Error(w, 409, "already registered (this phone or device is in use)")
		return
	}
	if !bootstrap {
		a.s.Pool.Exec(ctx, `update invites set used_at=now() where code=$1`, code)
	}
	web.JSON(w, 201, map[string]string{"user_id": id})
}

type loginStartReq struct {
	Phone string `json:"phone"`
}

func (a *Auth) LoginStart(w http.ResponseWriter, r *http.Request) {
	if !a.rl.Allow("login:"+web.ClientIP(r), 20, time.Hour) {
		web.Error(w, 429, "rate limited")
		return
	}
	var req loginStartReq
	if !web.Decode(r, &req) {
		web.Error(w, 400, "bad request")
		return
	}
	ctx := r.Context()
	var uid string
	if err := a.s.Pool.QueryRow(ctx, `select id::text from users where phone=$1 and status='active'`, req.Phone).Scan(&uid); err != nil {
		web.Error(w, 404, "no user")
		return
	}
	nonce := crypto.Nonce(32)
	var cid string
	if err := a.s.Pool.QueryRow(ctx,
		`insert into login_challenges(user_id, nonce, expires_at) values($1::uuid,$2,$3) returning id::text`,
		uid, nonce, time.Now().Add(2*time.Minute)).Scan(&cid); err != nil {
		web.Error(w, 500, "server error")
		return
	}
	web.JSON(w, 200, map[string]string{"challenge_id": cid, "nonce": base64.StdEncoding.EncodeToString(nonce)})
}

type loginVerifyReq struct {
	ChallengeID string `json:"challenge_id"`
	Signature   string `json:"signature"`
	DeviceID    string `json:"device_id"`
}

func (a *Auth) LoginVerify(w http.ResponseWriter, r *http.Request) {
	var req loginVerifyReq
	if !web.Decode(r, &req) {
		web.Error(w, 400, "bad request")
		return
	}
	sig, ok := web.B64(req.Signature)
	if !ok {
		web.Error(w, 400, "bad signature")
		return
	}
	ctx := r.Context()
	var uid string
	var nonce []byte
	var exp time.Time
	if err := a.s.Pool.QueryRow(ctx,
		`select user_id::text, nonce, expires_at from login_challenges where id=$1::uuid`, req.ChallengeID).Scan(&uid, &nonce, &exp); err != nil {
		web.Error(w, 404, "no challenge")
		return
	}
	a.s.Pool.Exec(ctx, `delete from login_challenges where id=$1::uuid`, req.ChallengeID)
	if time.Now().After(exp) {
		web.Error(w, 403, "expired")
		return
	}
	var pub []byte
	var isAdmin bool
	if err := a.s.Pool.QueryRow(ctx, `select signing_pub, is_admin from users where id=$1::uuid`, uid).Scan(&pub, &isAdmin); err != nil {
		web.Error(w, 404, "no user")
		return
	}
	if !crypto.Verify(pub, nonce, sig) {
		web.Error(w, 401, "bad signature")
		return
	}
	if req.DeviceID == "" {
		web.Error(w, 400, "device_id required")
		return
	}
	if _, err := a.s.Pool.Exec(ctx, `update users set device_id=$1, last_seen=now() where id=$2::uuid`, req.DeviceID, uid); err != nil {
		web.Error(w, 409, "this device is registered to another account")
		return
	}
	token := crypto.Token()
	a.mu.Lock()
	a.sessions[token] = session{uid, isAdmin, time.Now().Add(30 * 24 * time.Hour)}
	a.mu.Unlock()
	web.JSON(w, 200, map[string]any{"token": token, "user_id": uid, "is_admin": isAdmin})
}

type recoveryReq struct {
	Phone string `json:"phone"`
}

func (a *Auth) Recovery(w http.ResponseWriter, r *http.Request) {
	if !a.rl.Allow("recovery:"+web.ClientIP(r), 10, time.Hour) {
		web.Error(w, 429, "rate limited")
		return
	}
	var req recoveryReq
	if !web.Decode(r, &req) {
		web.Error(w, 400, "bad request")
		return
	}
	var blob []byte
	if err := a.s.Pool.QueryRow(r.Context(), `select recovery_blob from users where phone=$1 and status='active'`, req.Phone).Scan(&blob); err != nil {
		web.Error(w, 404, "no user")
		return
	}
	web.JSON(w, 200, map[string][]byte{"recovery_blob": blob})
}

type adminAddReq struct {
	Phone       string `json:"phone"`
	DisplayName string `json:"display_name"`
	TS          int64  `json:"ts"`
	Sig         string `json:"sig"`
}

func (a *Auth) AddUser(w http.ResponseWriter, r *http.Request) {
	var req adminAddReq
	if !web.Decode(r, &req) {
		web.Error(w, 400, "bad request")
		return
	}
	sig, ok := web.B64(req.Sig)
	if !ok || abs(time.Now().Unix()-req.TS) > 120 {
		web.Error(w, 403, "stale or bad signature")
		return
	}
	ctx := r.Context()
	me := web.UserID(r)
	var pub []byte
	if err := a.s.Pool.QueryRow(ctx, `select signing_pub from users where id=$1::uuid`, me).Scan(&pub); err != nil {
		web.Error(w, 500, "server error")
		return
	}
	msg := []byte(req.Phone + "|" + req.DisplayName + "|" + strconv.FormatInt(req.TS, 10))
	if !crypto.Verify(pub, msg, sig) {
		web.Error(w, 403, "bad admin signature")
		return
	}
	code := crypto.InviteCode()
	if _, err := a.s.Pool.Exec(ctx,
		`insert into invites(code, phone, created_by, expires_at) values($1,$2,$3::uuid,$4)`,
		code, req.Phone, me, time.Now().Add(24*time.Hour)); err != nil {
		web.Error(w, 409, "invite exists for phone")
		return
	}
	detail, _ := json.Marshal(map[string]string{"phone": req.Phone})
	a.s.Pool.Exec(ctx, `insert into audit_log(actor, action, detail) values($1::uuid,'add_user',$2::jsonb)`, me, string(detail))
	web.JSON(w, 201, map[string]string{"invite_code": code})
}

func (a *Auth) Middleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		s, ok := a.resolve(web.Bearer(r))
		if !ok {
			web.Error(w, 401, "unauthorized")
			return
		}
		next.ServeHTTP(w, r.WithContext(web.WithUser(r.Context(), s.userID, s.isAdmin)))
	})
}

func (a *Auth) AdminOnly(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if !web.IsAdmin(r) {
			web.Error(w, 403, "admin only")
			return
		}
		next(w, r)
	}
}

func (a *Auth) ResolveToken(tok string) (string, bool, bool) {
	s, ok := a.resolve(tok)
	return s.userID, s.isAdmin, ok
}

func (a *Auth) resolve(token string) (session, bool) {
	a.mu.RLock()
	s, ok := a.sessions[token]
	a.mu.RUnlock()
	if !ok || time.Now().After(s.expires) {
		return session{}, false
	}
	return s, true
}

func (a *Auth) gc() {
	for range time.Tick(time.Hour) {
		a.mu.Lock()
		for k, v := range a.sessions {
			if time.Now().After(v.expires) {
				delete(a.sessions, k)
			}
		}
		a.mu.Unlock()
	}
}

func abs(n int64) int64 {
	if n < 0 {
		return -n
	}
	return n
}
