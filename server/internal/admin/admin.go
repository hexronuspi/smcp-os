package admin

import (
	"net/http"
	"time"

	"smcp/server/internal/store"
	"smcp/server/internal/web"
)

type Presence interface {
	Online(uid string) bool
}

type Admin struct {
	s *store.Store
	p Presence
}

func New(s *store.Store, p Presence) *Admin { return &Admin{s, p} }

type userRow struct {
	ID          string     `json:"id"`
	Phone       string     `json:"phone"`
	DisplayName string     `json:"display_name"`
	Status      string     `json:"status"`
	IsAdmin     bool       `json:"is_admin"`
	Online      bool       `json:"online"`
	LastSeen    *time.Time `json:"last_seen"`
}

func (a *Admin) Pubkey(w http.ResponseWriter, r *http.Request) {
	var id string
	var idp, sgp []byte
	if err := a.s.Pool.QueryRow(r.Context(),
		`select id::text, identity_pub, signing_pub from users where is_admin order by created_at limit 1`).Scan(&id, &idp, &sgp); err != nil {
		web.Error(w, 404, "no admin")
		return
	}
	web.JSON(w, 200, map[string]any{"id": id, "identity_pub": idp, "signing_pub": sgp})
}

func (a *Admin) Presence(w http.ResponseWriter, r *http.Request) {
	id := r.URL.Query().Get("user_id")
	if id == "" {
		web.Error(w, 400, "user_id required")
		return
	}
	var last *time.Time
	if err := a.s.Pool.QueryRow(r.Context(),
		`select last_seen from users where id=$1::uuid`, id).Scan(&last); err != nil {
		web.Error(w, 404, "not found")
		return
	}
	web.JSON(w, 200, map[string]any{"online": a.p.Online(id), "last_seen": last})
}

func (a *Admin) Users(w http.ResponseWriter, r *http.Request) {
	rows, err := a.s.Pool.Query(r.Context(),
		`select id::text, phone, coalesce(display_name,''), status, is_admin, last_seen from users order by created_at`)
	if err != nil {
		web.Error(w, 500, "server error")
		return
	}
	defer rows.Close()
	out := []userRow{}
	for rows.Next() {
		var u userRow
		rows.Scan(&u.ID, &u.Phone, &u.DisplayName, &u.Status, &u.IsAdmin, &u.LastSeen)
		u.Online = a.p.Online(u.ID)
		out = append(out, u)
	}
	web.JSON(w, 200, out)
}

func (a *Admin) Audit(w http.ResponseWriter, r *http.Request) {
	rows, err := a.s.Pool.Query(r.Context(),
		`select coalesce(actor::text,''), action, coalesce(target::text,''), coalesce(detail::text,''), created_at from audit_log order by id desc limit 500`)
	if err != nil {
		web.Error(w, 500, "server error")
		return
	}
	defer rows.Close()
	out := []map[string]any{}
	for rows.Next() {
		var actor, action, target, detail string
		var ts time.Time
		rows.Scan(&actor, &action, &target, &detail, &ts)
		out = append(out, map[string]any{"actor": actor, "action": action, "target": target, "detail": detail, "created_at": ts})
	}
	web.JSON(w, 200, out)
}
