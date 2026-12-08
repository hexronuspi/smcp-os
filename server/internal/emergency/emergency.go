package emergency

import (
	"context"
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
	"github.com/jackc/pgx/v5"
	"smcp/server/internal/store"
	"smcp/server/internal/web"
)

type Pusher interface {
	Send(uid string, v any)
}

type Thresholds struct {
	FallG   float64 `json:"fall_g"`
	FallMs  float64 `json:"fall_ms"`
	ImpactG float64 `json:"impact_g"`
	ShockG  float64 `json:"shock_g"`
	SpinRad float64 `json:"spin_rad"`
	SilentS float64 `json:"silent_s"`
	SpeedKm float64 `json:"speed_kmh"`
}

var defaults = Thresholds{FallG: 0.35, FallMs: 200, ImpactG: 3, ShockG: 6, SpinRad: 0, SilentS: 30, SpeedKm: 0}

func clamp(v, lo, hi float64) float64 { return max(lo, min(hi, v)) }

func (t Thresholds) valid() Thresholds {
	if t.SilentS > 0 {
		t.SilentS = clamp(t.SilentS, 20, 600)
	}
	return Thresholds{clamp(t.FallG, 0.05, 0.9), clamp(t.FallMs, 50, 1000), clamp(t.ImpactG, 1.5, 16),
		clamp(t.ShockG, 0, 16), clamp(t.SpinRad, 0, 40), max(t.SilentS, 0), clamp(t.SpeedKm, 0, 250)}
}

type guard struct {
	conn       *websocket.Conn
	fall, dead *time.Timer
}

type Emergency struct {
	s  *store.Store
	h  Pusher
	mu sync.Mutex
	th Thresholds
	g  map[string]*guard
}

func New(s *store.Store, h Pusher) *Emergency {
	e := &Emergency{s: s, h: h, th: defaults, g: map[string]*guard{}}
	var raw []byte
	if s.Pool.QueryRow(context.Background(), `select cfg from safety_settings where id=1`).Scan(&raw) == nil {
		json.Unmarshal(raw, &e.th)
		e.th = e.th.valid()
	}
	e.restore()
	return e
}

const silentReason = "Device went silent unexpectedly"

func (e *Emergency) restore() {
	rows, err := e.s.Pool.Query(context.Background(), `select user_id::text, name, due_at from guard_state`)
	if err != nil {
		log.Printf("guard restore: %v", err)
		return
	}
	defer rows.Close()
	for rows.Next() {
		var u, name string
		var due *time.Time
		if rows.Scan(&u, &name, &due) != nil {
			continue
		}
		d := time.Duration(e.th.SilentS)*time.Second + 30*time.Second
		if due != nil {
			d = time.Until(*due)
		} else if e.th.SilentS == 0 {
			continue
		}
		e.g[u] = &guard{dead: e.deadman(u, name, d)}
	}
}

func (e *Emergency) save(me, name string, due *time.Time) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if _, err := e.s.Pool.Exec(ctx, `insert into guard_state(user_id, name, due_at) values($1::uuid,$2,$3)
		on conflict (user_id) do update set name=excluded.name, due_at=excluded.due_at`, me, name, due); err != nil {
		log.Printf("guard save: %v", err)
	}
}

func (e *Emergency) forget(me string) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	e.s.Pool.Exec(ctx, `delete from guard_state where user_id=$1::uuid`, me)
}

func (e *Emergency) deadman(me, name string, d time.Duration) *time.Timer {
	return time.AfterFunc(d, func() {
		e.forget(me)
		if _, _, err := e.raise(me, name, silentReason, time.Time{}); err != nil {
			log.Printf("emergency raise: %v", err)
		}
	})
}

func pingEvery(silent float64) time.Duration {
	if silent <= 0 {
		return time.Minute
	}
	return time.Duration(clamp(silent/2, 10, 60)) * time.Second
}

func ping(ctx context.Context, c *websocket.Conn, every time.Duration, last *atomic.Int64) {
	t := time.NewTicker(every)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
		pctx, cancel := context.WithTimeout(ctx, 10*time.Second)
		err := c.Ping(pctx)
		cancel()
		if err != nil {
			c.Close(websocket.StatusPolicyViolation, "ping timeout")
			return
		}
		last.Store(time.Now().UnixNano())
	}
}

func (e *Emergency) cfg() Thresholds {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.th
}

func (e *Emergency) guardUser(ctx context.Context, tok string) (string, string, bool) {
	var me, name string
	err := e.s.Pool.QueryRow(ctx, `select t.user_id::text, coalesce(u.display_name, u.phone) from telemetry_tokens t
		join users u on u.id=t.user_id where t.token=$1 and not t.revoked`, tok).Scan(&me, &name)
	return me, name, err == nil
}

func (e *Emergency) raise(me, name, reason string, at time.Time) (string, int, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	reason = strings.TrimSpace(reason)
	if reason == "" {
		reason = "Emergency"
	}
	if len(reason) > 160 {
		reason = reason[:160]
	}
	if at.IsZero() {
		at = time.Now()
	}
	var id string
	if err := e.s.Pool.QueryRow(ctx, `insert into emergency_events(user_id, reason, created_at) values($1::uuid,$2,$3)
		on conflict (user_id, reason, created_at) do nothing returning id::text`, me, reason, at).Scan(&id); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return "", 0, nil
		}
		return "", 0, err
	}
	rows, err := e.s.Pool.Query(ctx, `select distinct id::text from users where status='active' and id<>$1::uuid and (
			is_admin or id in (
				select case when requester=$1::uuid then target else requester end from contact_requests
				where status='accepted' and (requester=$1::uuid or target=$1::uuid)))`, me)
	if err != nil {
		return "", 0, err
	}
	recips := []string{}
	for rows.Next() {
		var u string
		if rows.Scan(&u) == nil {
			recips = append(recips, u)
		}
	}
	rows.Close()
	frame := map[string]any{"type": "emergency", "id": id, "from": me, "name": name, "reason": reason,
		"at": at.UTC().Format(time.RFC3339Nano)}
	for _, u := range recips {
		e.h.Send(u, frame)
	}
	_, err = e.s.Pool.Exec(ctx, `insert into emergency_delivery(event_id, recipient) select $1::uuid, unnest($2::uuid[]) on conflict do nothing`, id, recips)
	return id, len(recips), err
}

func (e *Emergency) Raise(w http.ResponseWriter, r *http.Request) {
	me, name, ok := e.guardUser(r.Context(), r.Header.Get("x-telemetry-token"))
	if !ok {
		web.Error(w, 401, "bad telemetry token")
		return
	}
	var req struct {
		Reason string `json:"reason"`
		At     string `json:"at"`
	}
	r.Body = http.MaxBytesReader(w, r.Body, 4096)
	web.Decode(r, &req)
	at, _ := time.Parse(time.RFC3339Nano, req.At)
	id, n, err := e.raise(me, name, req.Reason, at)
	if err != nil {
		web.Error(w, 500, "server error")
		return
	}
	web.JSON(w, 201, map[string]any{"id": id, "recipients": n})
}

func (e *Emergency) later(me, name, reason string, d time.Duration) *time.Timer {
	return time.AfterFunc(d, func() {
		if _, _, err := e.raise(me, name, reason, time.Time{}); err != nil {
			log.Printf("emergency raise: %v", err)
		}
	})
}

func stop(t **time.Timer) bool {
	ok := *t != nil && (*t).Stop()
	*t = nil
	return ok
}

func (e *Emergency) Guard(w http.ResponseWriter, r *http.Request) {
	me, name, ok := e.guardUser(r.Context(), r.Header.Get("x-telemetry-token"))
	if !ok {
		web.Error(w, 401, "bad telemetry token")
		return
	}
	c, err := websocket.Accept(w, r, nil)
	if err != nil {
		return
	}
	c.SetReadLimit(4096)
	e.mu.Lock()
	g := e.g[me]
	if g == nil {
		g = &guard{}
		e.g[me] = g
	}
	stop(&g.dead)
	if g.conn != nil {
		g.conn.Close(websocket.StatusGoingAway, "replaced")
	}
	g.conn = c
	th := e.th
	e.mu.Unlock()
	e.save(me, name, nil)
	ctx := r.Context()
	wsjson.Write(ctx, c, map[string]any{"t": "cfg", "cfg": th})
	var last atomic.Int64
	last.Store(time.Now().UnixNano())
	go ping(ctx, c, pingEvery(th.SilentS), &last)

	bye := false
	for !bye {
		var f struct {
			T      string `json:"t"`
			Reason string `json:"reason"`
		}
		if wsjson.Read(ctx, c, &f) != nil {
			break
		}
		last.Store(time.Now().UnixNano())
		e.mu.Lock()
		switch f.T {
		case "fall":
			stop(&g.fall)
			g.fall = e.later(me, name, "Fall detected — device stopped responding", 4*time.Second)
		case "cancel":
			stop(&g.fall)
		case "alert":
			stop(&g.fall)
			e.later(me, name, f.Reason, 0)
		case "bye":
			bye = true
		}
		e.mu.Unlock()
	}

	e.mu.Lock()
	if g.conn != c {
		e.mu.Unlock()
		return
	}
	g.conn = nil
	c.Close(websocket.StatusNormalClosure, "")
	var due *time.Time
	switch {
	case bye:
		stop(&g.fall)
		delete(e.g, me)
	case stop(&g.fall):
		e.later(me, name, "Fall detected — device went offline", 0)
	case e.th.SilentS > 0:
		t := time.Unix(0, last.Load()).Add(time.Duration(e.th.SilentS) * time.Second)
		due = &t
		g.dead = e.deadman(me, name, time.Until(t))
	}
	e.mu.Unlock()
	if due != nil {
		e.save(me, name, due)
	} else {
		e.forget(me)
	}
}

func (e *Emergency) GetSafety(w http.ResponseWriter, _ *http.Request) { web.JSON(w, 200, e.cfg()) }

func (e *Emergency) SetSafety(w http.ResponseWriter, r *http.Request) {
	t := e.cfg()
	if !web.Decode(r, &t) {
		web.Error(w, 400, "bad request")
		return
	}
	t = t.valid()
	raw, _ := json.Marshal(t)
	if _, err := e.s.Pool.Exec(r.Context(), `update safety_settings set cfg=$1::jsonb, updated_at=now() where id=1`, string(raw)); err != nil {
		web.Error(w, 500, "server error")
		return
	}
	e.s.Pool.Exec(r.Context(), `insert into audit_log(actor, action, detail) values($1::uuid,'safety_settings',$2::jsonb)`, web.UserID(r), string(raw))
	e.mu.Lock()
	e.th = t
	conns := make([]*websocket.Conn, 0, len(e.g))
	for _, g := range e.g {
		if g.conn != nil {
			conns = append(conns, g.conn)
		}
	}
	e.mu.Unlock()
	for _, c := range conns {
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		wsjson.Write(ctx, c, map[string]any{"t": "cfg", "cfg": t})
		cancel()
	}
	web.JSON(w, 200, t)
}

type pendingItem struct {
	ID     string    `json:"id"`
	From   string    `json:"from"`
	Name   string    `json:"name"`
	Reason string    `json:"reason"`
	At     time.Time `json:"at"`
}

func (e *Emergency) Pending(w http.ResponseWriter, r *http.Request) {
	me := web.UserID(r)
	ctx := r.Context()
	rows, err := e.s.Pool.Query(ctx, `
		select ev.id::text, ev.user_id::text, coalesce(u.display_name, u.phone), ev.reason, ev.created_at
		from emergency_delivery d join emergency_events ev on ev.id=d.event_id join users u on u.id=ev.user_id
		where d.recipient=$1::uuid and d.delivered_at is null order by ev.created_at`, me)
	if err != nil {
		web.Error(w, 500, "server error")
		return
	}
	defer rows.Close()
	out := []pendingItem{}
	ids := []string{}
	for rows.Next() {
		var p pendingItem
		if rows.Scan(&p.ID, &p.From, &p.Name, &p.Reason, &p.At) == nil {
			out = append(out, p)
			ids = append(ids, p.ID)
		}
	}
	if len(ids) > 0 {
		e.s.Pool.Exec(ctx, `update emergency_delivery set delivered_at=now() where recipient=$1::uuid and event_id = any($2::uuid[])`, me, ids)
	}
	web.JSON(w, 200, out)
}
