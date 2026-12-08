package contacts

import (
	"net/http"
	"time"

	"smcp/server/internal/ratelimit"
	"smcp/server/internal/store"
	"smcp/server/internal/web"
)

type Pusher interface {
	Send(uid string, v any)
}

type Contacts struct {
	s  *store.Store
	rl *ratelimit.Limiter
	h  Pusher
}

func New(s *store.Store, rl *ratelimit.Limiter, h Pusher) *Contacts { return &Contacts{s, rl, h} }

type lookupReq struct {
	Phone string `json:"phone"`
}

func (c *Contacts) Lookup(w http.ResponseWriter, r *http.Request) {
	me := web.UserID(r)
	if !c.rl.Allow("lookup:"+me, 5, time.Hour) {
		c.s.Pool.Exec(r.Context(), `insert into audit_log(actor, action) values($1::uuid,'lookup_rate_limited')`, me)
		web.Error(w, 429, "too many lookups")
		return
	}
	var req lookupReq
	if !web.Decode(r, &req) {
		web.Error(w, 400, "bad request")
		return
	}
	var id, name string
	var idp, sgp []byte
	err := c.s.Pool.QueryRow(r.Context(),
		`select id::text, coalesce(display_name,''), identity_pub, signing_pub from users where phone=$1 and status='active'`,
		req.Phone).Scan(&id, &name, &idp, &sgp)
	if err != nil {
		web.Error(w, 404, "not found")
		return
	}
	web.JSON(w, 200, map[string]any{"id": id, "display_name": name, "identity_pub": idp, "signing_pub": sgp})
}

type requestReq struct {
	TargetID   string `json:"target_id"`
	Ciphertext string `json:"ciphertext"`
	Nonce      string `json:"nonce"`
	WrappedKey string `json:"wrapped_key"`
}

func (c *Contacts) Request(w http.ResponseWriter, r *http.Request) {
	var req requestReq
	if !web.Decode(r, &req) {
		web.Error(w, 400, "bad request")
		return
	}
	me := web.UserID(r)
	ctx := r.Context()
	if req.TargetID == me {
		web.Error(w, 400, "cannot add self")
		return
	}
	ct, ok1 := web.B64(req.Ciphertext)
	nc, ok2 := web.B64(req.Nonce)
	wk, ok3 := web.B64(req.WrappedKey)
	if !ok1 || !ok2 || !ok3 || len(ct) == 0 || len(ct) > 8192 {
		web.Error(w, 400, "bad intro")
		return
	}
	var accepted bool
	c.s.Pool.QueryRow(ctx, `select exists(select 1 from contact_requests where status='accepted'
		and ((requester=$1::uuid and target=$2::uuid) or (requester=$2::uuid and target=$1::uuid)))`, me, req.TargetID).Scan(&accepted)
	if accepted {
		web.Error(w, 409, "already connected")
		return
	}
	var n int
	c.s.Pool.QueryRow(ctx, `select count(*) from request_log where requester=$1::uuid and target=$2::uuid and at > now() - interval '1 day'`,
		me, req.TargetID).Scan(&n)
	if n >= 3 {
		web.Error(w, 429, "daily request limit")
		return
	}
	var id string
	if err := c.s.Pool.QueryRow(ctx,
		`insert into contact_requests(requester, target, intro, intro_nonce, intro_key) values($1::uuid,$2::uuid,$3,$4,$5)
		 on conflict (requester, target) do update set status='pending', intro=$3, intro_nonce=$4, intro_key=$5, updated_at=now()
		 returning id::text`, me, req.TargetID, ct, nc, wk).Scan(&id); err != nil {
		web.Error(w, 400, "bad target")
		return
	}
	c.s.Pool.Exec(ctx, `insert into request_log(requester, target) values($1::uuid,$2::uuid)`, me, req.TargetID)
	c.h.Send(req.TargetID, map[string]string{"type": "request"})
	web.JSON(w, 201, map[string]string{"request_id": id})
}

type idReq struct {
	RequestID string `json:"request_id"`
}

func (c *Contacts) Accept(w http.ResponseWriter, r *http.Request) {
	var req idReq
	if !web.Decode(r, &req) {
		web.Error(w, 400, "bad request")
		return
	}
	me := web.UserID(r)
	ctx := r.Context()
	var requester string
	if err := c.s.Pool.QueryRow(ctx,
		`select requester::text from contact_requests where id=$1::uuid and target=$2::uuid and status='pending'`,
		req.RequestID, me).Scan(&requester); err != nil {
		web.Error(w, 404, "no request")
		return
	}
	tx, err := c.s.Pool.Begin(ctx)
	if err != nil {
		web.Error(w, 500, "server error")
		return
	}
	defer tx.Rollback(ctx)
	var cid string
	if err := tx.QueryRow(ctx, `insert into conversations(type, created_by) values('direct',$1::uuid) returning id::text`, me).Scan(&cid); err != nil {
		web.Error(w, 500, "server error")
		return
	}
	if _, err := tx.Exec(ctx,
		`insert into conversation_members(conversation_id, user_id) values($1::uuid,$2::uuid),($1::uuid,$3::uuid)`,
		cid, me, requester); err != nil {
		web.Error(w, 500, "server error")
		return
	}
	if _, err := tx.Exec(ctx, `update contact_requests set status='accepted', conversation_id=$2::uuid, updated_at=now() where id=$1::uuid`,
		req.RequestID, cid); err != nil {
		web.Error(w, 500, "server error")
		return
	}
	if err := tx.Commit(ctx); err != nil {
		web.Error(w, 500, "server error")
		return
	}
	c.h.Send(requester, map[string]string{"type": "accepted", "conversation_id": cid})
	web.JSON(w, 200, map[string]string{"conversation_id": cid})
}

func (c *Contacts) Reject(w http.ResponseWriter, r *http.Request) {
	var req idReq
	if !web.Decode(r, &req) {
		web.Error(w, 400, "bad request")
		return
	}
	c.s.Pool.Exec(r.Context(), `update contact_requests set status='rejected', intro=null, intro_nonce=null, intro_key=null
		where id=$1::uuid and target=$2::uuid and status='pending'`, req.RequestID, web.UserID(r))
	web.JSON(w, 200, map[string]bool{"ok": true})
}

type person struct {
	RequestID      string    `json:"request_id"`
	UserID         string    `json:"user_id"`
	DisplayName    string    `json:"display_name"`
	Phone          string    `json:"phone"`
	IdentityPub    []byte    `json:"identity_pub"`
	SigningPub     []byte    `json:"signing_pub"`
	Intro          []byte    `json:"intro,omitempty"`
	IntroNonce     []byte    `json:"intro_nonce,omitempty"`
	IntroKey       []byte    `json:"intro_key,omitempty"`
	ConversationID string    `json:"conversation_id,omitempty"`
	At             time.Time `json:"at"`
}

func (c *Contacts) list(w http.ResponseWriter, r *http.Request, q string) {
	rows, err := c.s.Pool.Query(r.Context(), q, web.UserID(r))
	if err != nil {
		web.Error(w, 500, "server error")
		return
	}
	defer rows.Close()
	out := []person{}
	for rows.Next() {
		var p person
		if rows.Scan(&p.RequestID, &p.UserID, &p.DisplayName, &p.Phone, &p.IdentityPub, &p.SigningPub,
			&p.Intro, &p.IntroNonce, &p.IntroKey, &p.ConversationID, &p.At) == nil {
			out = append(out, p)
		}
	}
	web.JSON(w, 200, out)
}

func (c *Contacts) Pending(w http.ResponseWriter, r *http.Request) {
	c.list(w, r, `select r.id::text, u.id::text, coalesce(u.display_name,''), u.phone, u.identity_pub, u.signing_pub,
		r.intro, r.intro_nonce, r.intro_key, '', r.updated_at
		from contact_requests r join users u on u.id=r.requester
		where r.target=$1::uuid and r.status='pending' order by r.updated_at desc`)
}

func (c *Contacts) Accepted(w http.ResponseWriter, r *http.Request) {
	c.list(w, r, `select r.id::text, u.id::text, coalesce(u.display_name,''), u.phone, u.identity_pub, u.signing_pub,
		null::bytea, null::bytea, null::bytea, r.conversation_id::text, r.updated_at
		from contact_requests r join users u on u.id=r.target
		where r.requester=$1::uuid and r.status='accepted' and r.conversation_id is not null`)
}
