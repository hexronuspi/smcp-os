package main

import (
	"context"
	"fmt"
	"log"

	"smcp/server/internal/config"
	"smcp/server/internal/store"
)

func main() {
	cfg := config.Load()
	st, err := store.New(context.Background(), cfg.DatabaseURL)
	if err != nil {
		log.Fatalf("db: %v", err)
	}
	defer st.Close()
	ctx := context.Background()
	rows, err := st.Pool.Query(ctx, `
		select coalesce(u.display_name,''), u.phone, u.is_admin, u.last_seen,
			(select count(*) from telemetry t where t.user_id=u.id),
			(select max(captured_at) from telemetry t where t.user_id=u.id)
		from users u order by u.created_at`)
	if err != nil {
		log.Fatalf("query: %v", err)
	}
	defer rows.Close()
	fmt.Printf("%-16s %-14s %-6s %-22s %-8s %-26s\n", "NAME", "PHONE", "ADMIN", "LAST_SEEN", "TELEM", "LATEST_TELEM")
	for rows.Next() {
		var name, phone string
		var admin bool
		var lastSeen, latest any
		var telem int64
		if err := rows.Scan(&name, &phone, &admin, &lastSeen, &telem, &latest); err != nil {
			log.Fatalf("scan: %v", err)
		}
		fmt.Printf("%-16s %-14s %-6v %-22v %-8d %-26v\n", name, phone, admin, lastSeen, telem, latest)
	}
}
