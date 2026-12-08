package telemetry

import (
	"net/http"
	"strconv"
	"time"

	"github.com/jackc/pgx/v5"
	"smcp/server/internal/crypto"
	"smcp/server/internal/store"
	"smcp/server/internal/web"
)

type Telemetry struct {
	s *store.Store
}

func New(s *store.Store) *Telemetry { return &Telemetry{s} }

type item struct {
	EncBlob    string    `json:"enc_blob"`
	Nonce      string    `json:"nonce"`
	CapturedAt time.Time `json:"captured_at"`
}

type ingestReq struct {
	Items []item `json:"items"`
}

const maxRows = 1000

func (t *Telemetry) Ingest(w http.ResponseWriter, r *http.Request) {
	r.Body = http.MaxBytesReader(w, r.Body, 4<<20)
	var req ingestReq
	if !web.Decode(r, &req) || len(req.Items) == 0 || len(req.Items) > maxRows {
		web.Error(w, 400, "bad request")
		return
	}
	var me string
	if err := t.s.Pool.QueryRow(r.Context(),
		`select user_id::text from telemetry_tokens where token=$1 and not revoked`,
		r.Header.Get("x-telemetry-token")).Scan(&me); err != nil {
		web.Error(w, 401, "bad telemetry token")
		return
	}
	blobs, nonces, ats := make([][]byte, 0, len(req.Items)), make([][]byte, 0, len(req.Items)), make([]time.Time, 0, len(req.Items))
	for _, it := range req.Items {
		blob, ok1 := web.B64(it.EncBlob)
		nc, ok2 := web.B64(it.Nonce)
		if ok1 && ok2 && len(blob) >= 32 {
			blobs, nonces, ats = append(blobs, blob), append(nonces, nc), append(ats, it.CapturedAt)
		}
	}
	if len(blobs) == 0 {
		web.Error(w, 400, "no valid items")
		return
	}
	tag, err := t.s.Pool.Exec(r.Context(), `insert into telemetry(user_id, enc_blob, nonce, captured_at)
		select $1::uuid, b, n, a from unnest($2::bytea[], $3::bytea[], $4::timestamptz[]) as x(b, n, a)
		on conflict (user_id, substring(enc_blob from 1 for 32)) do nothing`, me, blobs, nonces, ats)
	if err != nil {
		web.Error(w, 500, "server error")
		return
	}
	web.JSON(w, 201, map[string]int64{"stored": tag.RowsAffected(), "received": int64(len(blobs))})
}

func (t *Telemetry) MintToken(w http.ResponseWriter, r *http.Request) {
	me := web.UserID(r)
	tok := crypto.Token()
	ctx := r.Context()
	t.s.Pool.Exec(ctx, `update telemetry_tokens set revoked=true where user_id=$1::uuid`, me)
	if _, err := t.s.Pool.Exec(ctx, `insert into telemetry_tokens(token, user_id) values($1,$2::uuid)`, tok, me); err != nil {
		web.Error(w, 500, "server error")
		return
	}
	web.JSON(w, 201, map[string]string{"token": tok})
}

func (t *Telemetry) RevokeToken(w http.ResponseWriter, r *http.Request) {
	t.s.Pool.Exec(r.Context(), `update telemetry_tokens set revoked=true where user_id=$1::uuid`, web.UserID(r))
	web.JSON(w, 200, map[string]bool{"ok": true})
}

type telRow struct {
	ID         int64     `json:"id"`
	EncBlob    []byte    `json:"enc_blob"`
	CapturedAt time.Time `json:"captured_at"`
}

func (t *Telemetry) AdminRead(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	uid := q.Get("user_id")
	limit, _ := strconv.Atoi(q.Get("limit"))
	if limit <= 0 || limit > maxRows {
		limit = maxRows
	}
	var rows pgx.Rows
	var err error
	if a := q.Get("after_id"); a != "" {
		after, _ := strconv.ParseInt(a, 10, 64)
		rows, err = t.s.Pool.Query(r.Context(),
			`select id, enc_blob, captured_at from telemetry where user_id=$1::uuid and id > $2 order by id limit $3`,
			uid, after, limit)
	} else {
		var since time.Time
		before := time.Now().Add(time.Hour)
		if s, e := time.Parse(time.RFC3339Nano, q.Get("since")); e == nil {
			since = s
		}
		if b, e := time.Parse(time.RFC3339Nano, q.Get("before")); e == nil {
			before = b
		}
		rows, err = t.s.Pool.Query(r.Context(),
			`select id, enc_blob, captured_at from telemetry where user_id=$1::uuid and captured_at > $2 and captured_at < $3 order by captured_at desc limit $4`,
			uid, since, before, limit)
	}
	if err != nil {
		web.Error(w, 500, "server error")
		return
	}
	defer rows.Close()
	out := []telRow{}
	for rows.Next() {
		var x telRow
		if rows.Scan(&x.ID, &x.EncBlob, &x.CapturedAt) == nil {
			out = append(out, x)
		}
	}
	web.JSON(w, 200, out)
}
