package chat

import (
	"context"
	"net/http"
	"time"

	"smcp/server/internal/storage"
	"smcp/server/internal/store"
	"smcp/server/internal/web"
)

type Pusher interface {
	Send(uid string, v any)
}

type Chat struct {
	s    *store.Store
	h    Pusher
	blob *storage.Client
}

func New(s *store.Store, h Pusher, blob *storage.Client) *Chat { return &Chat{s, h, blob} }

func (c *Chat) member(ctx context.Context, conv, user string) bool {
	var x int
	return c.s.Pool.QueryRow(ctx,
		`select 1 from conversation_members where conversation_id=$1::uuid and user_id=$2::uuid`,
		conv, user).Scan(&x) == nil
}

type createReq struct {
	Type    string   `json:"type"`
	Members []string `json:"members"`
}

func (c *Chat) Create(w http.ResponseWriter, r *http.Request) {
	var req createReq
	if !web.Decode(r, &req) {
		web.Error(w, 400, "bad request")
		return
	}
	me := web.UserID(r)
	ctx := r.Context()
	kind := req.Type
	if kind == "" {
		kind = "group"
	}
	if kind != "direct" && kind != "group" && kind != "capture" || len(req.Members) == 0 || (kind != "group" && len(req.Members) != 1) {
		web.Error(w, 400, "bad type")
		return
	}
	if kind != "group" {
		var existing string
		if err := c.s.Pool.QueryRow(ctx,
			`select m1.conversation_id::text from conversation_members m1
			 join conversation_members m2 on m2.conversation_id=m1.conversation_id
			 join conversations c on c.id=m1.conversation_id
			 where c.type=$3 and m1.user_id=$1::uuid and m2.user_id=$2::uuid
			 and (select count(*) from conversation_members cm where cm.conversation_id=m1.conversation_id)=2
			 limit 1`, me, req.Members[0], kind).Scan(&existing); err == nil {
			web.JSON(w, 200, map[string]string{"conversation_id": existing})
			return
		}
	}
	for _, m := range req.Members {
		var adm bool
		c.s.Pool.QueryRow(ctx, `select is_admin from users where id=$1::uuid`, m).Scan(&adm)
		if kind == "capture" && !adm || kind != "capture" && !c.s.Connected(ctx, me, m) {
			web.Error(w, 403, "not connected")
			return
		}
	}
	tx, err := c.s.Pool.Begin(ctx)
	if err != nil {
		web.Error(w, 500, "server error")
		return
	}
	defer tx.Rollback(ctx)
	var cid string
	if err := tx.QueryRow(ctx, `insert into conversations(type, created_by) values($1,$2::uuid) returning id::text`, kind, me).Scan(&cid); err != nil {
		web.Error(w, 500, "server error")
		return
	}
	for _, m := range append(req.Members, me) {
		if _, err := tx.Exec(ctx,
			`insert into conversation_members(conversation_id, user_id) values($1::uuid,$2::uuid) on conflict do nothing`,
			cid, m); err != nil {
			web.Error(w, 400, "bad member")
			return
		}
	}
	if err := tx.Commit(ctx); err != nil {
		web.Error(w, 500, "server error")
		return
	}
	web.JSON(w, 201, map[string]string{"conversation_id": cid})
}

type envelope struct {
	Recipient  string `json:"recipient"`
	WrappedKey string `json:"wrapped_key"`
}

type sendReq struct {
	ConversationID string     `json:"conversation_id"`
	Ciphertext     string     `json:"ciphertext"`
	Nonce          string     `json:"nonce"`
	Envelopes      []envelope `json:"envelopes"`
}

func (c *Chat) Send(w http.ResponseWriter, r *http.Request) {
	var req sendReq
	if !web.Decode(r, &req) {
		web.Error(w, 400, "bad request")
		return
	}
	me := web.UserID(r)
	ctx := r.Context()
	if !c.member(ctx, req.ConversationID, me) {
		web.Error(w, 403, "not a member")
		return
	}
	ct, ok1 := web.B64(req.Ciphertext)
	nc, ok2 := web.B64(req.Nonce)
	if !ok1 || !ok2 {
		web.Error(w, 400, "bad body")
		return
	}
	tx, err := c.s.Pool.Begin(ctx)
	if err != nil {
		web.Error(w, 500, "server error")
		return
	}
	defer tx.Rollback(ctx)
	var mid string
	var created time.Time
	if err := tx.QueryRow(ctx,
		`insert into messages(conversation_id, sender, ciphertext, nonce) values($1::uuid,$2::uuid,$3,$4) returning id::text, created_at`,
		req.ConversationID, me, ct, nc).Scan(&mid, &created); err != nil {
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
			`insert into message_envelopes(message_id, recipient, wrapped_key) values($1::uuid,$2::uuid,$3)`,
			mid, e.Recipient, wk); err != nil {
			web.Error(w, 400, "bad recipient")
			return
		}
	}
	if err := tx.Commit(ctx); err != nil {
		web.Error(w, 500, "server error")
		return
	}
	at := created.UTC().Format(time.RFC3339Nano)
	for _, e := range req.Envelopes {
		c.h.Send(e.Recipient, map[string]any{
			"type": "message", "conversation_id": req.ConversationID, "id": mid,
			"sender": me, "ciphertext": req.Ciphertext, "nonce": req.Nonce,
			"wrapped_key": e.WrappedKey, "created_at": at,
		})
	}
	web.JSON(w, 201, map[string]string{"message_id": mid})
}

type pendingMsg struct {
	ID             string    `json:"id"`
	ConversationID string    `json:"conversation_id"`
	Sender         string    `json:"sender"`
	Ciphertext     []byte    `json:"ciphertext"`
	Nonce          []byte    `json:"nonce"`
	WrappedKey     []byte    `json:"wrapped_key"`
	CreatedAt      time.Time `json:"created_at"`
}

func (c *Chat) Pending(w http.ResponseWriter, r *http.Request) {
	me := web.UserID(r)
	ctx := r.Context()
	rows, err := c.s.Pool.Query(ctx, `
		select m.id::text, m.conversation_id::text, m.sender::text, m.ciphertext, m.nonce, e.wrapped_key, m.created_at
		from message_envelopes e join messages m on m.id=e.message_id
		where e.recipient=$1::uuid and e.delivered_at is null
		order by m.created_at`, me)
	if err != nil {
		web.Error(w, 500, "server error")
		return
	}
	defer rows.Close()
	out := []pendingMsg{}
	ids := []string{}
	for rows.Next() {
		var m pendingMsg
		if err := rows.Scan(&m.ID, &m.ConversationID, &m.Sender, &m.Ciphertext, &m.Nonce, &m.WrappedKey, &m.CreatedAt); err != nil {
			web.Error(w, 500, "server error")
			return
		}
		out = append(out, m)
		ids = append(ids, m.ID)
	}
	if len(ids) > 0 {
		c.s.Pool.Exec(ctx, `update message_envelopes set delivered_at=now() where recipient=$1::uuid and message_id = any($2::uuid[])`, me, ids)
	}
	web.JSON(w, 200, out)
}

type readReq struct {
	MessageIDs []string `json:"message_ids"`
}

func (c *Chat) Read(w http.ResponseWriter, r *http.Request) {
	var req readReq
	if !web.Decode(r, &req) || len(req.MessageIDs) == 0 {
		web.Error(w, 400, "bad request")
		return
	}
	me := web.UserID(r)
	c.s.Pool.Exec(r.Context(), `update message_envelopes set read_at=now() where recipient=$1::uuid and message_id = any($2::uuid[])`, me, req.MessageIDs)
	web.JSON(w, 200, map[string]bool{"ok": true})
}

type convReq struct {
	ConversationID string `json:"conversation_id"`
}

func (c *Chat) Delete(w http.ResponseWriter, r *http.Request) {
	var req convReq
	if !web.Decode(r, &req) {
		web.Error(w, 400, "bad request")
		return
	}
	me := web.UserID(r)
	ctx := r.Context()
	var kind, owner string
	if err := c.s.Pool.QueryRow(ctx, `select type, coalesce(created_by::text,'') from conversations where id=$1::uuid`,
		req.ConversationID).Scan(&kind, &owner); err != nil || !c.member(ctx, req.ConversationID, me) {
		web.Error(w, 404, "not found")
		return
	}
	if kind == "capture" || kind == "group" && owner != me {
		web.Error(w, 403, "only the group creator can delete")
		return
	}
	var members, paths []string
	rows, _ := c.s.Pool.Query(ctx, `select user_id::text from conversation_members where conversation_id=$1::uuid`, req.ConversationID)
	for rows.Next() {
		var u string
		rows.Scan(&u)
		members = append(members, u)
	}
	rows.Close()
	rows, _ = c.s.Pool.Query(ctx, `select storage_path from media_relay where conversation_id=$1::uuid and storage_path is not null`, req.ConversationID)
	for rows.Next() {
		var p string
		rows.Scan(&p)
		paths = append(paths, p)
	}
	rows.Close()
	tx, err := c.s.Pool.Begin(ctx)
	if err != nil {
		web.Error(w, 500, "server error")
		return
	}
	defer tx.Rollback(ctx)
	tx.Exec(ctx, `insert into conversation_tombstones(user_id, conversation_id)
		select user_id, conversation_id from conversation_members where conversation_id=$1::uuid and user_id<>$2::uuid
		on conflict do nothing`, req.ConversationID, me)
	if kind == "direct" {
		tx.Exec(ctx, `delete from contact_requests where requester = any($1::uuid[]) and target = any($1::uuid[])`, members)
	}
	if _, err := tx.Exec(ctx, `delete from conversations where id=$1::uuid`, req.ConversationID); err != nil {
		web.Error(w, 500, "server error")
		return
	}
	if err := tx.Commit(ctx); err != nil {
		web.Error(w, 500, "server error")
		return
	}
	for _, u := range members {
		if u != me {
			c.h.Send(u, map[string]string{"type": "conv_deleted", "conversation_id": req.ConversationID})
		}
	}
	if c.blob.Enabled() {
		go func() {
			bg := context.Background()
			for _, p := range paths {
				c.blob.Delete(bg, p)
			}
		}()
	}
	web.JSON(w, 200, map[string]bool{"ok": true})
}

type ackReq struct {
	Ack []string `json:"ack"`
}

func (c *Chat) Tombstones(w http.ResponseWriter, r *http.Request) {
	var req ackReq
	web.Decode(r, &req)
	me := web.UserID(r)
	ctx := r.Context()
	if len(req.Ack) > 0 {
		c.s.Pool.Exec(ctx, `delete from conversation_tombstones where user_id=$1::uuid and conversation_id = any($2::uuid[])`, me, req.Ack)
	}
	rows, err := c.s.Pool.Query(ctx, `select conversation_id::text from conversation_tombstones where user_id=$1::uuid`, me)
	if err != nil {
		web.Error(w, 500, "server error")
		return
	}
	defer rows.Close()
	out := []string{}
	for rows.Next() {
		var id string
		rows.Scan(&id)
		out = append(out, id)
	}
	web.JSON(w, 200, out)
}
