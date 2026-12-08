package hub

import (
	"context"
	"encoding/json"
	"net/http"
	"sync"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
	"smcp/server/internal/store"
	"smcp/server/internal/web"
)

type Resolver func(token string) (string, bool, bool)

type Hub struct {
	s       *store.Store
	resolve Resolver
	mu      sync.RWMutex
	conns   map[string]map[*websocket.Conn]bool
}

func New(s *store.Store, r Resolver) *Hub {
	return &Hub{s: s, resolve: r, conns: map[string]map[*websocket.Conn]bool{}}
}

func (h *Hub) add(uid string, c *websocket.Conn) {
	h.mu.Lock()
	if h.conns[uid] == nil {
		h.conns[uid] = map[*websocket.Conn]bool{}
	}
	h.conns[uid][c] = true
	h.mu.Unlock()
}

func (h *Hub) remove(uid string, c *websocket.Conn) {
	h.mu.Lock()
	delete(h.conns[uid], c)
	if len(h.conns[uid]) == 0 {
		delete(h.conns, uid)
	}
	h.mu.Unlock()
}

func (h *Hub) Online(uid string) bool {
	h.mu.RLock()
	defer h.mu.RUnlock()
	return len(h.conns[uid]) > 0
}

func (h *Hub) Send(uid string, v any) {
	h.mu.RLock()
	cs := make([]*websocket.Conn, 0, len(h.conns[uid]))
	for c := range h.conns[uid] {
		cs = append(cs, c)
	}
	h.mu.RUnlock()
	for _, c := range cs {
		wsjson.Write(context.Background(), c, v)
	}
}

type inFrame struct {
	Type           string          `json:"type"`
	To             string          `json:"to"`
	ConversationID string          `json:"conversation_id"`
	Data           json.RawMessage `json:"data"`
}

type outFrame struct {
	Type           string          `json:"type"`
	From           string          `json:"from"`
	ConversationID string          `json:"conversation_id,omitempty"`
	Data           json.RawMessage `json:"data,omitempty"`
}

func (h *Hub) Serve(w http.ResponseWriter, r *http.Request) {
	uid, _, ok := h.resolve(r.URL.Query().Get("token"))
	if !ok {
		web.Error(w, 401, "unauthorized")
		return
	}
	c, err := websocket.Accept(w, r, nil)
	if err != nil {
		return
	}
	first := !h.Online(uid)
	h.add(uid, c)
	h.touch(r.Context(), uid)
	if first {
		h.presence(r.Context(), uid, true)
	}
	defer func() {
		h.remove(uid, c)
		h.touch(context.Background(), uid)
		if !h.Online(uid) {
			h.presence(context.Background(), uid, false)
		}
		c.Close(websocket.StatusNormalClosure, "")
	}()
	for {
		var f inFrame
		if err := wsjson.Read(r.Context(), c, &f); err != nil {
			return
		}
		switch f.Type {
		case "delivered":
			if f.ConversationID != "" {
				h.s.Pool.Exec(context.Background(),
					`update message_envelopes e set delivered_at=now() from messages m
					 where m.id=e.message_id and e.recipient=$1::uuid and m.conversation_id=$2::uuid and e.delivered_at is null`,
					uid, f.ConversationID)
			}
			fallthrough
		case "typing", "signal", "read", "capture":
			if f.To != "" {
				h.Send(f.To, outFrame{Type: f.Type, From: uid, ConversationID: f.ConversationID, Data: f.Data})
			}
		}
	}
}

func (h *Hub) touch(ctx context.Context, uid string) {
	h.s.Pool.Exec(ctx, `update users set last_seen=now() where id=$1::uuid`, uid)
}

func (h *Hub) presence(ctx context.Context, uid string, online bool) {
	rows, err := h.s.Pool.Query(ctx,
		`select distinct m2.user_id::text from conversation_members m1
		 join conversation_members m2 on m2.conversation_id=m1.conversation_id
		 where m1.user_id=$1::uuid and m2.user_id<>$1::uuid`, uid)
	if err != nil {
		return
	}
	peers := []string{}
	for rows.Next() {
		var p string
		if rows.Scan(&p) == nil {
			peers = append(peers, p)
		}
	}
	rows.Close()
	frame := map[string]any{"type": "presence", "user_id": uid, "online": online, "last_seen": time.Now().UTC().Format(time.RFC3339Nano)}
	for _, p := range peers {
		h.Send(p, frame)
	}
}
