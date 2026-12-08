package media

import (
	"context"
	"encoding/hex"
	"io"
	"net/http"

	"smcp/server/internal/chat"
	"smcp/server/internal/crypto"
	"smcp/server/internal/storage"
	"smcp/server/internal/store"
	"smcp/server/internal/web"
)

type Media struct {
	s    *store.Store
	h    chat.Pusher
	blob *storage.Client
}

func New(s *store.Store, h chat.Pusher, blob *storage.Client) *Media { return &Media{s, h, blob} }

func (m *Media) UploadBlob(w http.ResponseWriter, r *http.Request) {
	if !m.blob.Enabled() {
		web.Error(w, 503, "storage not configured")
		return
	}
	me := web.UserID(r)
	if !m.member(r.Context(), r.URL.Query().Get("conversation_id"), me) {
		web.Error(w, 403, "not a member")
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, 30<<20)
	data, err := io.ReadAll(r.Body)
	if err != nil {
		web.Error(w, 400, "too large")
		return
	}
	path := me + "/" + hex.EncodeToString(crypto.Nonce(16))
	if err := m.blob.Upload(r.Context(), path, "application/octet-stream", data); err != nil {
		web.Error(w, 502, "storage error")
		return
	}
	web.JSON(w, 201, map[string]string{"storage_path": path})
}

func (m *Media) DownloadBlob(w http.ResponseWriter, r *http.Request) {
	var path string
	var inline []byte
	if m.s.Pool.QueryRow(r.Context(),
		`select rr.storage_path, rr.inline_blob from media_envelopes e join media_relay rr on rr.id=e.media_id where rr.id=$1::uuid and e.recipient=$2::uuid`,
		r.URL.Query().Get("id"), web.UserID(r)).Scan(&path, &inline) != nil {
		web.Error(w, 403, "forbidden")
		return
	}
	w.Header().Set("Content-Type", "application/octet-stream")
	if inline != nil {
		w.Write(inline)
		return
	}
	data, err := m.blob.Download(r.Context(), path)
	if err != nil {
		web.Error(w, 502, "storage error")
		return
	}
	w.Write(data)
}

func (m *Media) member(ctx context.Context, conv, user string) bool {
	var x int
	return m.s.Pool.QueryRow(ctx,
		`select 1 from conversation_members where conversation_id=$1::uuid and user_id=$2::uuid`,
		conv, user).Scan(&x) == nil
}

type envelope struct {
	Recipient  string `json:"recipient"`
	WrappedKey string `json:"wrapped_key"`
}

type createReq struct {
	ConversationID string     `json:"conversation_id"`
	StoragePath    string     `json:"storage_path"`
	Inline         string     `json:"inline"`
	Nonce          string     `json:"nonce"`
	SizeBytes      int64      `json:"size_bytes"`
	Envelopes      []envelope `json:"envelopes"`
}

func (m *Media) Create(w http.ResponseWriter, r *http.Request) {
	var req createReq
	if !web.Decode(r, &req) {
		web.Error(w, 400, "bad request")
		return
	}
	me := web.UserID(r)
	ctx := r.Context()
	if !m.member(ctx, req.ConversationID, me) {
		web.Error(w, 403, "not a member")
		return
	}
	nc, ok := web.B64(req.Nonce)
	if !ok || (req.StoragePath == "" && req.Inline == "") {
		web.Error(w, 400, "bad body")
		return
	}
	var inline []byte
	if req.Inline != "" {
		b, ok := web.B64(req.Inline)
		if !ok {
			web.Error(w, 400, "bad inline")
			return
		}
		inline = b
	}
	tx, err := m.s.Pool.Begin(ctx)
	if err != nil {
		web.Error(w, 500, "server error")
		return
	}
	defer tx.Rollback(ctx)
	var id string
	if err := tx.QueryRow(ctx,
		`insert into media_relay(sender, conversation_id, storage_path, nonce, size_bytes, inline_blob) values($1::uuid,$2::uuid,$3,$4,$5,$6) returning id::text`,
		me, req.ConversationID, req.StoragePath, nc, req.SizeBytes, inline).Scan(&id); err != nil {
		web.Error(w, 500, "server error")
		return
	}
	for _, e := range req.Envelopes {
		wk, ok := web.B64(e.WrappedKey)
		if !ok {
			web.Error(w, 400, "bad envelope")
			return
		}
		if _, err := tx.Exec(ctx,
			`insert into media_envelopes(media_id, recipient, wrapped_key) values($1::uuid,$2::uuid,$3)`,
			id, e.Recipient, wk); err != nil {
			web.Error(w, 400, "bad recipient")
			return
		}
	}
	if err := tx.Commit(ctx); err != nil {
		web.Error(w, 500, "server error")
		return
	}
	for _, e := range req.Envelopes {
		m.h.Send(e.Recipient, map[string]string{"type": "media", "conversation_id": req.ConversationID, "media_id": id})
	}
	web.JSON(w, 201, map[string]string{"media_id": id})
}

type pendingItem struct {
	ID             string `json:"id"`
	ConversationID string `json:"conversation_id"`
	Sender         string `json:"sender"`
	StoragePath    string `json:"storage_path"`
	Nonce          []byte `json:"nonce"`
	WrappedKey     []byte `json:"wrapped_key"`
	SizeBytes      int64  `json:"size_bytes"`
}

func (m *Media) Pending(w http.ResponseWriter, r *http.Request) {
	rows, err := m.s.Pool.Query(r.Context(), `
		select r.id::text, r.conversation_id::text, r.sender::text, coalesce(r.storage_path,''), r.nonce, e.wrapped_key, r.size_bytes
		from media_envelopes e join media_relay r on r.id=e.media_id
		where e.recipient=$1::uuid and e.fetched_at is null
		order by r.created_at`, web.UserID(r))
	if err != nil {
		web.Error(w, 500, "server error")
		return
	}
	defer rows.Close()
	out := []pendingItem{}
	for rows.Next() {
		var it pendingItem
		if err := rows.Scan(&it.ID, &it.ConversationID, &it.Sender, &it.StoragePath, &it.Nonce, &it.WrappedKey, &it.SizeBytes); err != nil {
			web.Error(w, 500, "server error")
			return
		}
		out = append(out, it)
	}
	web.JSON(w, 200, out)
}

type fetchedReq struct {
	MediaID string `json:"media_id"`
}

func (m *Media) Fetched(w http.ResponseWriter, r *http.Request) {
	var req fetchedReq
	if !web.Decode(r, &req) {
		web.Error(w, 400, "bad request")
		return
	}
	ctx := r.Context()
	var path string
	m.s.Pool.QueryRow(ctx, `select coalesce(storage_path,'') from media_relay where id=$1::uuid`, req.MediaID).Scan(&path)
	m.s.Pool.Exec(ctx, `update media_envelopes set fetched_at=now() where media_id=$1::uuid and recipient=$2::uuid`, req.MediaID, web.UserID(r))
	var remaining int
	m.s.Pool.QueryRow(ctx, `select count(*) from media_envelopes where media_id=$1::uuid and fetched_at is null`, req.MediaID).Scan(&remaining)
	if remaining == 0 {
		if path != "" && m.blob.Enabled() {
			m.blob.Delete(ctx, path)
		}
		m.s.Pool.Exec(ctx, `delete from media_relay where id=$1::uuid`, req.MediaID)
	}
	web.JSON(w, 200, map[string]bool{"ok": true})
}
